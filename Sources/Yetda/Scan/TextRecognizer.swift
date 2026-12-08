import CoreGraphics
import CoreML
import Foundation
import os
import Vision
import YetdaCore

/// One reading of an OCR'd line: its text and Vision's handle for locating
/// substrings of it in the image.
struct LineReading: @unchecked Sendable { // VNRecognizedText is immutable once produced
    let text: String
    let recognized: VNRecognizedText

    /// Where `range` of the text sits, in Vision's normalized, bottom-left
    /// coordinates. See `MaskLayout.secretRect` for why it's an estimate.
    func rect(for range: Range<String.Index>) -> CGRect? {
        var lower = range.lowerBound
        while lower > text.startIndex, !text[text.index(before: lower)].isWhitespace {
            lower = text.index(before: lower)
        }
        var upper = range.upperBound
        while upper < text.endIndex, !text[upper].isWhitespace {
            upper = text.index(after: upper)
        }
        guard let word = try? recognized.boundingBox(for: lower..<upper)?.boundingBox else { return nil }
        let line = (try? recognized.boundingBox(for: text.startIndex..<text.endIndex)?.boundingBox) ?? word
        return MaskLayout.secretRect(
            word: word, line: line,
            wordLength: text.distance(from: lower, to: upper),
            secretStart: text.distance(from: lower, to: range.lowerBound),
            secretEnd: text.distance(from: lower, to: range.upperBound)
        )
    }
}

/// A recognized line: the best reading plus runner-ups, since a secret
/// misread in the best one is often intact in another.
struct RecognizedLine: Sendable {
    let best: LineReading
    let alternatives: [LineReading]
    /// For a CJK line re-read in the person's language: how the automatic
    /// pass read the same place. That pass reads Latin keys more exactly,
    /// so secrets found in either reading are masked.
    var also: [LineReading] = []
}

/// On-device text recognition (Vision).
enum TextRecognizer {
    /// Whether recognition has run once in this launch. Until then, a
    /// capture may wait for macOS to prepare the model: a few seconds
    /// normally, 30 to 60 seconds the first time after installing Yetda or
    /// updating macOS (it compiles the model for this app and caches it).
    static var isReady: Bool { ready.withLock { $0 } }

    /// Prepares the OCR model in the background so the first capture
    /// doesn't wait for it.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let started = ContinuousClock.now
            defer {
                let elapsed = started.duration(to: .now)
                log.notice("text recognition warmed up in \(String(describing: elapsed), privacy: .public)")
            }
            guard let context = CGContext(
                data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let image = context.makeImage() else { return }
            _ = lines(in: image)
        }
    }

    /// The image's text lines, top to bottom, then left to right; nil if
    /// recognition failed (as opposed to finding no text).
    ///
    /// One recognition at a time because Vision can fail when two requests
    /// initialize a model concurrently. A failed round is retried once, then
    /// with fallbacks. The first setup that works is reused for this launch.
    static func lines(in image: CGImage) -> [RecognizedLine]? {
        gate.lock()
        busy.withLock { $0 = true }
        defer {
            busy.withLock { $0 = false }
            gate.unlock()
        }
        let start = preferred.withLock { $0 }
        for round in 1...2 {
            for attempt in Attempt.allCases where attempt.rawValue >= start.rawValue {
                let request = makeRequest(attempt)
                do {
                    try VNImageRequestHandler(cgImage: image).perform([request])
                } catch {
                    log.error("text recognition failed (\(attempt.name, privacy: .public), round \(round)): \(String(describing: error), privacy: .public)")
                    continue
                }
                if attempt != start {
                    preferred.withLock { $0 = attempt }
                    log.notice("text recognition worked with \(attempt.name, privacy: .public); using it from now on")
                } else if round > 1 {
                    log.notice("text recognition worked with \(attempt.name, privacy: .public) in round \(round)")
                }
                let lines = merge(request.results ?? [], cjk: readCJK(image))
                markReady()
                return lines
            }
            if round == 1 { Thread.sleep(forTimeInterval: 0.5) }
        }
        markReady() // failed for good: captures fail closed now rather than wait
        return nil
    }

    /// Whether a recognition (or the warm-up) is running, so a new capture
    /// will wait for it.
    static var isBusy: Bool { busy.withLock { $0 } }

    private static let ready = OSAllocatedUnfairLock(initialState: false)

    private static func markReady() { ready.withLock { $0 = true } }

    /// The person's CJK languages plus English, or empty (no second pass).
    private static let cjkLanguages = OCRLanguages.cjkPass(preferred: Locale.preferredLanguages)

    /// The second pass, in the person's CJK languages: only its lines with
    /// CJK text are used. Nil if not needed or it failed.
    private static func readCJK(_ image: CGImage) -> [VNRecognizedTextObservation]? {
        guard !cjkLanguages.isEmpty else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = cjkLanguages
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            log.error("CJK text recognition failed: \(String(describing: error), privacy: .public)")
            return nil
        }
        return (request.results ?? []).filter {
            OCRLanguages.containsCJK($0.topCandidates(1).first?.string ?? "")
        }
    }

    /// The automatic pass's lines, with each CJK line from the second pass
    /// taking the place of the automatic lines it covers (kept in `also`).
    private static func merge(
        _ automatic: [VNRecognizedTextObservation], cjk: [VNRecognizedTextObservation]?
    ) -> [RecognizedLine] {
        var replaced: [Int: [LineReading]] = [:] // cjk index → automatic readings
        var covered = Set<Int>()
        for (c, cjkLine) in (cjk ?? []).enumerated() {
            for (a, autoLine) in automatic.enumerated() where !covered.contains(a) && sameLine(autoLine, cjkLine) {
                covered.insert(a)
                if let reading = reading(autoLine) { replaced[c, default: []].append(reading) }
            }
        }
        let observations = automatic.enumerated().filter { !covered.contains($0.offset) }.map { ($0.element, -1) }
            + (cjk ?? []).enumerated().map { ($0.element, $0.offset) }
        return observations
            .sorted { readingOrder($0.0, $1.0) }
            .compactMap { observation, c in
                let readings = observation.topCandidates(3).map { LineReading(text: $0.string, recognized: $0) }
                guard let best = readings.first else { return nil }
                return RecognizedLine(best: best, alternatives: Array(readings.dropFirst()), also: replaced[c] ?? [])
            }
    }

    private static func reading(_ observation: VNRecognizedTextObservation) -> LineReading? {
        observation.topCandidates(1).first.map { LineReading(text: $0.string, recognized: $0) }
    }

    /// Mostly the same row, and overlapping horizontally.
    private static func sameLine(_ a: VNRecognizedTextObservation, _ b: VNRecognizedTextObservation) -> Bool {
        let x = a.boundingBox.intersection(b.boundingBox)
        guard !x.isNull, x.width > 0 else { return false }
        return x.height >= 0.5 * min(a.boundingBox.height, b.boundingBox.height)
    }

    private static let gate = NSLock()
    private static let busy = OSAllocatedUnfairLock(initialState: false)
    /// Always starts with the accurate recognizer. The fast one starts
    /// sooner but breaks keys apart ("sk-p ro j-…", `=` read as `-`), so the
    /// secret patterns miss them; it is only a fallback when the accurate
    /// one fails.
    private static let preferred = OSAllocatedUnfairLock(initialState: Attempt.standard)

    /// Recognition setups, most capable first.
    private enum Attempt: Int, CaseIterable {
        /// Latest model, wherever Vision runs it (usually the Neural Engine).
        case standard
        /// Latest model, kept off the Neural Engine.
        case cpuOnly
        /// The fast recognizer. macOS 27 has a Vision bug where the accurate
        /// model fails with E5RT error 13 (its cache can be purged or left
        /// empty) and keeps failing for the rest of the process; the fast
        /// one still works. Reads less exactly, but masks rather than blocks.
        case fast

        var name: String {
            switch self {
            case .standard: "standard"
            case .cpuOnly: "CPU only"
            case .fast: "fast recognizer"
            }
        }
    }

    private static let log = Logger(subsystem: "io.github.woonmayer.yetda", category: "ocr")

    private static func makeRequest(_ attempt: Attempt) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false // keep tokens exactly as shown
        switch attempt {
        case .standard:
            request.automaticallyDetectsLanguage = true // reads keys best and keeps CJK lines
        case .cpuOnly:
            request.automaticallyDetectsLanguage = true
            runOnCPU(request)
        case .fast:
            request.recognitionLevel = .fast
        }
        return request
    }

    private static func runOnCPU(_ request: VNRequest) {
        if #available(macOS 14, *) {
            guard let stages = try? request.supportedComputeStageDevices else { return }
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        } else {
            request.usesCPUOnly = true
        }
    }

    // Vision's origin is bottom-left, so higher rows come first. Rows are
    // 1%-of-height bands: a fixed bucket keeps the order transitive, which a
    // "within 1% of each other" test is not.
    private static func readingOrder(_ a: VNRecognizedTextObservation, _ b: VNRecognizedTextObservation) -> Bool {
        let rowA = row(a), rowB = row(b)
        return rowA != rowB ? rowA > rowB : a.boundingBox.minX < b.boundingBox.minX
    }

    private static func row(_ observation: VNRecognizedTextObservation) -> Int {
        Int((observation.boundingBox.midY * 100).rounded())
    }
}
