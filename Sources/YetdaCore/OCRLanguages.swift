import Foundation

/// Which extra OCR passes a capture needs. On macOS 27, Vision's automatic
/// language detection misreads Chinese, Japanese and Korean when they share
/// a line with Latin text, which is exactly how secrets look
/// (`비밀번호: sunshine`, `パスワード：hunter2`). Naming the language fixes
/// those lines but garbles Latin keys, so the app reads twice and keeps the
/// named-language reading only for lines with CJK text in them.
public enum OCRLanguages {
    /// Vision language codes for the CJK languages among `preferred`
    /// (`Locale.preferredLanguages`), in the person's order, followed by
    /// English; empty if they read none of them.
    public static func cjkPass(preferred: [String]) -> [String] {
        var codes: [String] = []
        for identifier in preferred {
            guard let code = visionCode(identifier), !codes.contains(code) else { continue }
            codes.append(code)
        }
        return codes.isEmpty ? [] : codes + ["en-US"]
    }

    /// Whether `text` has Hangul, kana or CJK ideographs in it.
    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: true // Hangul
            case 0x3040...0x30FF, 0x31F0...0x31FF: true // kana
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF: true // ideographs
            default: false
            }
        }
    }

    private static func visionCode(_ identifier: String) -> String? {
        let parts = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let language = parts.first?.lowercased() else { return nil }
        let traditional = parts.dropFirst().contains("Hant")
            || parts.dropFirst().contains { ["TW", "HK", "MO"].contains($0) }
        switch language {
        case "ko": return "ko-KR"
        case "ja": return "ja-JP"
        case "zh": return traditional ? "zh-Hant" : "zh-Hans"
        case "yue": return parts.dropFirst().contains("Hans") ? "yue-Hans" : "yue-Hant"
        default: return nil
        }
    }
}
