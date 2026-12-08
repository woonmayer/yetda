import AppKit

/// Shown when a capture has to wait for macOS to prepare text recognition,
/// which takes 30 to 60 seconds once after installing Yetda or updating
/// macOS. Says what is happening and that the capture will paste by
/// itself, and offers to skip the paste. It never takes focus: the paste
/// goes to the app that was in front.
///
/// HIG: a standard (not HUD) panel, an unlabeled-duration spinner rather
/// than a made-up progress bar, a specific description instead of
/// "Loading", and a way to halt what the person is waiting for.
@MainActor
final class MaskingPreparationNotice {
    /// Where the notice hangs from: the menu bar item's frame on screen.
    var anchor: () -> NSRect? = { nil }

    private var panel: NSPanel?
    private var onDontPaste: (() -> Void)?
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)

    var isShown: Bool { panel?.isVisible ?? false }

    /// - Parameter pastes: whether the capture will be pasted (auto-paste)
    ///   or only copied, for the wording.
    func show(pastes: Bool, onDontPaste: @escaping () -> Void) {
        self.onDontPaste = onDontPaste
        let panel = panel ?? makePanel()
        self.panel = panel
        let verb = pastes ? "paste" : "be copied"
        detail.stringValue = "This capture will \(verb) as soon as it’s ready. Needed only once after installing Yetda or updating macOS."
        button.title = pastes ? "Don’t Paste" : "Don’t Copy"
        panel.contentView?.layoutSubtreeIfNeeded()
        if let size = panel.contentView?.fittingSize { panel.setContentSize(size) }
        position(panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 1
        }
        NSAccessibility.post(
            element: panel,
            notification: .announcementRequested,
            userInfo: [.announcement: "Preparing secret masking. \(detail.stringValue)"]
        )
    }

    func hide() {
        onDontPaste = nil
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    @objc private func dontPaste() {
        onDontPaste?()
        hide()
    }

    // MARK: - Layout

    private static let width: CGFloat = 340

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.setAccessibilityLabel("Preparing Secret Masking")

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        panel.contentView = background

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)

        let title = NSTextField(labelWithString: "Preparing Secret Masking")
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.preferredMaxLayoutWidth = Self.width - 76

        button.target = self
        button.action = #selector(dontPaste)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.setAccessibilityHelp("The capture is still masked and saved to the folder.")

        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3

        let buttonRow = NSStackView(views: [NSView(), button])
        buttonRow.orientation = .horizontal

        let column = NSStackView(views: [text, buttonRow])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8

        let row = NSStackView(views: [spinner, column])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: background.topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -12),
            buttonRow.widthAnchor.constraint(equalTo: column.widthAnchor),
            background.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        background.layoutSubtreeIfNeeded()
        panel.setContentSize(background.fittingSize)
        return panel
    }

    /// Just below the menu bar item, kept on its screen; top-right of the
    /// main screen if the item is hidden.
    private func position(_ panel: NSPanel) {
        let size = panel.frame.size
        if let item = anchor(), let screen = NSScreen.screens.first(where: { $0.frame.intersects(item) }) {
            let visible = screen.visibleFrame
            let x = min(max(item.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
            panel.setFrameOrigin(NSPoint(x: x, y: visible.maxY - size.height - 8))
        } else if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 8))
        }
    }
}
