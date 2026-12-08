import AppKit

/// A small, native permission guide. It opens the matching System Settings
/// pane and stays above it so the app icon can be dragged into the list.
@MainActor
final class PermissionSetupController: NSObject, NSWindowDelegate {
    enum Kind: Int {
        case accessibility
        case screenRecording

        var title: String {
            switch self {
            case .accessibility: "Accessibility"
            case .screenRecording: "Screen Recording"
            }
        }

        var detail: String {
            switch self {
            case .accessibility: "Returns to your app and presses Paste."
            case .screenRecording: "Captures only the region you select."
            }
        }

        /// Extra note shown under the drag instruction.
        var dragNote: String {
            switch self {
            case .accessibility: ""
            case .screenRecording: " macOS may ask you to reopen Yetda afterwards."
            }
        }

        var symbol: String {
            switch self {
            case .accessibility: "hand.point.up.left.fill"
            case .screenRecording: "rectangle.dashed"
            }
        }
    }

    private enum Mode: Equatable {
        case overview
        case drag(Kind)
    }

    private struct State: Equatable {
        let accessibility: Bool
        let screenRecording: Bool
        /// Nil when secret masking is off: there is nothing to prepare.
        var maskingReady: Bool?

        var isComplete: Bool { accessibility && screenRecording }
        func granted(_ kind: Kind) -> Bool {
            switch kind {
            case .accessibility: accessibility
            case .screenRecording: screenRecording
            }
        }
    }

    private let onClose: @MainActor () -> Void
    private lazy var panel = makePanel()
    private var mode = Mode.overview
    private var state = State(accessibility: false, screenRecording: false, maskingReady: nil)
    private var timer: Timer?
    private var completionTask: Task<Void, Never>?

    init(onClose: @escaping @MainActor () -> Void = {}) {
        self.onClose = onClose
    }

    /// Shows once on a fresh install when either permission is missing.
    /// Returns whether the guide was shown.
    @discardableResult
    func showIfNeeded() -> Bool {
        guard !Settings.permissionSetupShown, !currentState().isComplete else { return false }
        Settings.permissionSetupShown = true
        show()
        return true
    }

    func show(focusing kind: Kind? = nil) {
        completionTask?.cancel()
        completionTask = nil
        state = currentState()
        mode = .overview
        render()
        positionOverview()
        startPolling()
        panel.orderFrontRegardless()
        if let kind, !state.granted(kind) { beginGrant(kind) }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        completionTask?.cancel()
        completionTask = nil
        onClose()
    }

    // MARK: - Actions

    @objc private func allow(_ sender: NSButton) {
        guard let kind = Kind(rawValue: sender.tag) else { return }
        beginGrant(kind)
    }

    @objc private func back() {
        mode = .overview
        render()
        positionOverview()
        panel.orderFrontRegardless()
    }

    @objc private func closeGuide() { panel.close() }

    @objc private func pollPermissions() {
        let updated = currentState()
        guard updated != state else { return }
        state = updated
        if state.isComplete {
            mode = .overview
            render()
            completionTask?.cancel()
            completionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                self?.panel.close()
            }
        } else if case .drag(let kind) = mode, state.granted(kind) {
            mode = .overview
            render()
            positionOverview()
        } else {
            render()
        }
    }

    private func beginGrant(_ kind: Kind) {
        mode = .drag(kind)
        render()
        switch kind {
        case .accessibility: Permissions.openAccessibilitySettings()
        case .screenRecording:
            // No CGRequestScreenCaptureAccess here: it would stack a system
            // alert on top of the pane this guide already opened.
            Permissions.openScreenRecordingSettings()
        }
        positionDragGuide()
        panel.orderFrontRegardless()
    }

    // MARK: - Window

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 350),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Yetda Permissions"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        return panel
    }

    private func render() {
        let root = NSVisualEffectView()
        root.material = .sidebar
        root.blendingMode = .behindWindow
        root.state = .active
        root.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = root

        switch mode {
        case .overview: renderOverview(in: root)
        case .drag(let kind): renderDragGuide(kind, in: root)
        }
    }

    private func renderOverview(in root: NSView) {
        let icon = NSImageView(image: appIcon())
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 52),
            icon.heightAnchor.constraint(equalToConstant: 52),
        ])

        let title = text("Finish Setting Up Yetda", size: 20, weight: .semibold)
        let subtitle = text(
            "These permissions are used only when you capture or paste.",
            color: .secondaryLabelColor, alignment: .center
        )

        let header = NSStackView(views: [icon, title, subtitle])
        header.orientation = .vertical
        header.alignment = .centerX
        header.spacing = 7

        var rowViews = [permissionRow(.accessibility), permissionRow(.screenRecording)]
        if let ready = state.maskingReady { rowViews.append(maskingRow(ready: ready)) }
        let rows = NSStackView(views: rowViews)
        rows.orientation = .vertical
        rows.spacing = 10
        rows.distribution = .fillEqually

        let later = NSButton(title: state.isComplete ? "Done" : "Not Now", target: self, action: #selector(closeGuide))
        later.bezelStyle = .inline
        later.controlSize = .small
        later.contentTintColor = .secondaryLabelColor

        let stack = NSStackView(views: [header, rows, later])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 17
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 38),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            rows.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        setPanelSize(NSSize(width: 440, height: state.maskingReady == nil ? 350 : 432))
    }

    private func permissionRow(_ kind: Kind) -> NSView {
        let granted = state.granted(kind)
        let action: NSView
        if granted {
            let done = text("✓  Done", size: 12, weight: .medium, color: .systemGreen)
            done.setAccessibilityLabel("\(kind.title) granted")
            action = done
        } else {
            let button = NSButton(title: "Allow", target: self, action: #selector(allow(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.keyEquivalent = ""
            button.tag = kind.rawValue
            button.setAccessibilityLabel("Allow \(kind.title)")
            action = button
        }
        return row(symbol: kind.symbol, title: kind.title, detail: kind.detail, action: action)
    }

    /// Not a permission: shows that masking gets ready by itself while the
    /// person grants the two above (30 to 60 seconds on a first install
    /// with macOS 27), so a first capture rarely has to wait.
    private func maskingRow(ready: Bool) -> NSView {
        let status: NSView
        if ready {
            let done = text("✓  Ready", size: 12, weight: .medium, color: .systemGreen)
            done.setAccessibilityLabel("Secret masking ready")
            status = done
        } else {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            let label = text("Preparing", size: 12, color: .secondaryLabelColor)
            let stack = NSStackView(views: [spinner, label])
            stack.spacing = 6
            stack.setAccessibilityElement(true)
            stack.setAccessibilityLabel("Preparing secret masking")
            status = stack
        }
        return row(
            symbol: "eye.slash",
            title: "Secret Masking",
            detail: ready ? "Hides keys and passwords before you paste." : "Getting ready on this Mac. Nothing to do.",
            action: status
        )
    }

    private func row(symbol name: String, title: String, detail: String, action: NSView) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.cornerRadius = 12
        box.fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.72)
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let symbol = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
        symbol.contentTintColor = .secondaryLabelColor
        symbol.symbolConfiguration = .init(pointSize: 20, weight: .medium)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            symbol.widthAnchor.constraint(equalToConstant: 28),
            symbol.heightAnchor.constraint(equalToConstant: 28),
        ])

        let labels = NSStackView(views: [
            text(title, size: 13, weight: .semibold),
            text(detail, size: 11, color: .secondaryLabelColor),
        ])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3

        let row = NSStackView(views: [symbol, labels, NSView(), action])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        return box
    }

    private func renderDragGuide(_ kind: Kind, in root: NSView) {
        let arrow = NSImageView(
            image: NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil) ?? NSImage()
        )
        arrow.symbolConfiguration = .init(pointSize: 18, weight: .bold)
        arrow.contentTintColor = .controlAccentColor
        if #available(macOS 14.0, *) {
            arrow.addSymbolEffect(.bounce.up, options: .repeating)
        }

        let tile = AppBundleDragTile(icon: appIcon())

        let title = text(
            "Drag this card into the list above",
            size: 16, weight: .semibold, alignment: .center
        )
        let instruction = text(
            "Then turn on Yetda for \(kind.title). If dragging doesn’t work, click + in System Settings and choose Yetda from Applications.\(kind.dragNote)",
            size: 12, color: .secondaryLabelColor, alignment: .center
        )
        instruction.maximumNumberOfLines = 3
        instruction.preferredMaxLayoutWidth = 384

        let back = NSButton(title: "Back", target: self, action: #selector(back))
        back.bezelStyle = .inline
        back.controlSize = .small

        let stack = NSStackView(views: [arrow, tile, title, instruction, back])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(6, after: arrow)
        stack.setCustomSpacing(14, after: tile)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: 8),
        ])
        setPanelSize(NSSize(width: 440, height: 300))
    }

    private func setPanelSize(_ size: NSSize) {
        var frame = panel.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        panel.setFrame(frame, display: true, animate: panel.isVisible)
    }

    private func positionOverview() {
        panel.center()
    }

    private func positionDragGuide() {
        guard let screen = NSScreen.main ?? panel.screen ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        frame.origin.x = visible.midX - frame.width / 2
        frame.origin.y = visible.minY + 26
        panel.setFrame(frame, display: true, animate: panel.isVisible)
    }

    private func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(
            timeInterval: 0.5,
            target: self,
            selector: #selector(pollPermissions),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func currentState() -> State {
        State(
            accessibility: Permissions.hasAccessibility(),
            screenRecording: Permissions.hasScreenRecording,
            maskingReady: Settings.redactSecrets ? TextRecognizer.isReady : nil
        )
    }

    private func appIcon() -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        image.size = NSSize(width: 64, height: 64)
        return image
    }

    private func text(
        _ string: String,
        size: CGFloat = 13,
        weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor,
        alignment: NSTextAlignment = .natural
    ) -> NSTextField {
        let field = NSTextField(labelWithString: string)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.alignment = alignment
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        return field
    }
}

/// A card that drags the running `.app` bundle as a file URL, which System
/// Settings can accept in its privacy lists. It looks like a draggable item
/// (dashed outline, grip, open-hand cursor) so it reads as "pick me up".
/// The + button remains the documented fallback.
@MainActor
private final class AppBundleDragTile: NSView, NSDraggingSource {
    private let icon: NSImage
    private var isHovered = false { didSet { needsDisplay = true } }
    private var isDragging = false { didSet { alphaValue = isDragging ? 0.45 : 1 } }

    init(icon: NSImage) {
        self.icon = icon
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView(image: icon)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        let name = NSTextField(labelWithString: "Yetda")
        name.font = .systemFont(ofSize: 15, weight: .semibold)
        let grip = NSImageView(
            image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil) ?? NSImage()
        )
        grip.contentTintColor = .tertiaryLabelColor
        grip.symbolConfiguration = .init(pointSize: 14, weight: .semibold)

        let row = NSStackView(views: [iconView, name, NSView(), grip])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 220),
            heightAnchor.constraint(equalToConstant: 60),
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        toolTip = "Drag Yetda into the list in System Settings"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Yetda. Drag into the permissions list in System Settings.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        let accent = NSColor.controlAccentColor
        (isHovered ? accent.withAlphaComponent(0.16) : NSColor.controlBackgroundColor.withAlphaComponent(0.85)).setFill()
        path.fill()
        path.lineWidth = 1.5
        path.setLineDash([5, 4], count: 2, phase: 0)
        accent.withAlphaComponent(isHovered ? 1 : 0.7).setStroke()
        path.stroke()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The panel is movable by its background. Claim every click inside the
    // card (including on the icon and label) so a drag here starts a file
    // drag instead of moving the panel.
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        let appURL = Bundle.main.bundleURL
        guard !isDragging, appURL.pathExtension == "app" else { return }
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        // The whole card lifts off and follows the pointer, keeping the grab
        // offset, so it reads as picking up the card itself.
        item.setDraggingFrame(bounds, contents: snapshot())
        isDragging = true
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// The card as it looks now, highlighted, for the drag image.
    private func snapshot() -> NSImage {
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return icon }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
    }
}
