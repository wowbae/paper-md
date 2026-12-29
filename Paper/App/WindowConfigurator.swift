import AppKit
import SwiftUI

/// Applies Mac window behavior that SwiftUI does not expose. The host view
/// configures its window every time it is attached, so the setup is idempotent
/// and does not depend on the window existing when the view is created. The
/// first time, it also puts a new document window in its opening place.
struct WindowConfigurator: NSViewRepresentable {
    /// The document's file, so a saved frame can be restored; nil until
    /// the first save.
    var fileURL: URL? = nil

    func makeNSView(context: Context) -> HostView {
        HostView(frame: .zero)
    }

    func updateNSView(_ view: HostView, context: Context) {
        view.fileURL = fileURL
        view.configureWindow()
    }

    final class HostView: NSView {
        /// Whether this view's window has been put in its opening place.
        private var placed = false
        /// Off until the opening place has settled, so the cascade or the
        /// restored frame is not written back as the user's remembered frame.
        private var acceptingFrameSaves = false
        /// The file whose frame this window writes; nil for an untitled
        /// document, which keeps the cascade and is not remembered.
        var fileURL: URL? {
            didSet {
                if fileURL != oldValue { fileURLDidChange(from: oldValue) }
            }
        }
        private var frameObservers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureWindow()
        }

        func configureWindow() {
            guard let window else { return }
            window.applyPaperChrome(minSize: NSSize(width: 640, height: 520))
            if !placed {
                placed = true
                observeFrame(of: window)
                // SwiftUI places the window after the host view attaches;
                // waiting a turn lets Paper's cascade or restored frame win.
                DispatchQueue.main.async { [weak self, weak window] in
                    window?.placeAsNewDocumentWindow(fileURL: self?.fileURL)
                    self?.acceptingFrameSaves = true
                }
            }
        }

        /// Save As gives an untitled window a file: in per-file mode,
        /// restore that file's frame if it has one, and start writing
        /// moves under the new key. App-wide mode keeps the frame the
        /// window already has.
        private func fileURLDidChange(from previous: URL?) {
            guard placed, let window else { return }
            guard ConfigurationStore.shared.current.windowRemember == .file else { return }
            if previous == nil, let fileURL, NewWindowPlacement.isEnabled,
               !window.styleMask.contains(.fullScreen),
               (window.tabbedWindows?.count ?? 0) <= 1 {
                window.restoreSavedFrame(for: fileURL)
            }
        }

        private func observeFrame(of window: NSWindow) {
            frameObservers.forEach(NotificationCenter.default.removeObserver)
            let center = NotificationCenter.default
            let save: (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated { self?.saveFrame() }
            }
            frameObservers = [
                center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main, using: save),
                center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main, using: save),
                center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main, using: save),
                center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main, using: save),
            ]
        }

        private func saveFrame() {
            guard acceptingFrameSaves, let window else { return }
            guard !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
            let screenID = WindowFrameStore.screenID(of: window.screen)
            switch ConfigurationStore.shared.current.windowRemember {
            case .off:
                return
            case .app:
                WindowFrameStore.saveApp(window.frame, screenID: screenID)
            case .file:
                guard let fileURL else { return }
                WindowFrameStore.save(window.frame, screenID: screenID, for: fileURL)
            }
        }

        /// `frameObservers` is MainActor-isolated; a plain deinit cannot read it.
        isolated deinit {
            frameObservers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

extension NSWindow {
    static let chromeToolbarIdentifier = NSToolbar.Identifier("org.humanitas.paper.chrome")

    /// The Paper window: hidden title, transparent title bar, the content
    /// under it, and corners rounder than the system default. Idempotent.
    func applyPaperChrome(minSize: NSSize) {
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        styleMask.insert(.fullSizeContentView)
        // An empty unified toolbar is the supported way to a taller
        // title area: the traffic lights sit further in and down, as in
        // Spatial, without repositioning the buttons by hand.
        if toolbar?.identifier != Self.chromeToolbarIdentifier {
            let chrome = NSToolbar(identifier: Self.chromeToolbarIdentifier)
            chrome.allowsUserCustomization = false
            toolbar = chrome
        }
        toolbarStyle = .unified
        isMovableByWindowBackground = true
        self.minSize = minSize
        observeFullScreen()
        applyFullScreenState(styleMask.contains(.fullScreen))
    }

    /// The empty toolbar only places the traffic lights, which full screen
    /// hides. Left visible there it showed as a band above the page, drawn
    /// in the system appearance, so it is hidden in full screen and the
    /// corners square off to the screen.
    fileprivate func applyFullScreenState(_ full: Bool) {
        // Only the empty chrome toolbar hides here; a library window's
        // toolbar hides itself in full screen, where its header is drawn
        // on the page.
        if toolbar?.identifier == Self.chromeToolbarIdentifier { toolbar?.isVisible = !full }
        applyCorners(radius: full ? 0 : Appearance.windowCornerRadius)
    }

    private func observeFullScreen() {
        guard FullScreenObservers.windows.insert(ObjectIdentifier(self)).inserted else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyFullScreenState(true) }
        }
        center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyFullScreenState(false) }
        }
    }

    /// Places the window in the exact middle of its screen's visible area,
    /// shrunk to fit it if need be. `center()` sits a window somewhat
    /// above the middle by design, which reads as too high when the
    /// window nearly fills the screen.
    func centerExactly() {
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { center(); return }
        var size = frame.size
        size.width = min(size.width, visible.width)
        size.height = min(size.height, visible.height)
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        setFrame(NSRect(origin: origin, size: size), display: false)
    }

    /// The window rounds more than the system default: the content view
    /// is masked with a continuous corner and the window itself is
    /// clear, so the shadow follows the mask.
    private func applyCorners(radius: CGFloat) {
        guard let content = contentView else { return }
        backgroundColor = .clear
        isOpaque = false
        content.wantsLayer = true
        content.layer?.backgroundColor = Appearance.canvas.cgColor
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        invalidateShadow()
    }
}

/// Windows already observed for full-screen changes, so configuring a window
/// again does not add a second pair of observers.
@MainActor private enum FullScreenObservers {
    static var windows: Set<ObjectIdentifier> = []
}
