import AppKit
import Combine
import ObjectiveC

/// Overlay knob: a thin capsule in the theme's ink, no track. Overlay so
/// the page keeps the full width; AppKit's own overlay bar is thicker and
/// hides on the system timer. The file-name badge follows the last
/// clip-origin move so it starts fading with that scroller.
@MainActor
final class PaperScroller: NSScroller {
    /// Drawn width of the knob, thinner than the system overlay bar.
    static let knobWidth: CGFloat = 6
    /// Gap from the knob to the window's right edge.
    static let edgeInset: CGFloat = 3
    /// How long the knob stays after the window opens or scrolling stops.
    static let hideDelay: TimeInterval = 2
    /// Pointer this close to the right edge brings the knob back.
    static let hoverWidth: CGFloat = 16

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    /// Hit width stays wide enough to grab; the drawn knob is thinner and
    /// sits inside it. Overlay style, so this width is not reserved.
    override class func scrollerWidth(
        for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style
    ) -> CGFloat {
        knobWidth + edgeInset * 2
    }

    /// Puts the overlay scroller on `scrollView` and starts its fade.
    /// Safe to call again: AppKit rebuilds the scroller when the preferred
    /// style changes, and the library walks every scroll view it finds.
    static func apply(to scrollView: NSScrollView) {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
        // The fade below owns hiding; AppKit's autohide would fight it.
        if scrollView.autohidesScrollers { scrollView.autohidesScrollers = false }
        if !(scrollView.verticalScroller is PaperScroller) {
            let scroller = PaperScroller()
            scroller.controlSize = .small
            if let current = scrollView.verticalScroller {
                scroller.floatValue = current.floatValue
                scroller.knobProportion = current.knobProportion
            }
            scrollView.verticalScroller = scroller
        }
        if !scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = true }
        PaperScrollerFade.attach(to: scrollView)
    }

    /// `tile` and the style setter both land here; without the guard they
    /// would call each other.
    private static var isApplying = false

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // No track: the page shows through.
    }

    override func draw(_ dirtyRect: NSRect) {
        drawKnob()
    }

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 0, knob.height > 0 else { return }
        let path = NSBezierPath(
            roundedRect: knob, xRadius: knob.width / 2, yRadius: knob.width / 2
        )
        let alpha: CGFloat = isHighlighted ? 0.5 : 0.32
        MainActor.assumeIsolated {
            Appearance.ink.withAlphaComponent(alpha).setFill()
        }
        path.fill()
    }

    override func rect(for part: NSScroller.Part) -> NSRect {
        var rect = super.rect(for: part)
        guard part == .knob else { return rect }
        rect.origin.x = bounds.maxX - Self.knobWidth - Self.edgeInset
        rect.size.width = Self.knobWidth
        return rect
    }
}

/// Shows the overlay knob from the shared `ChromeFade` clock. One
/// instance per scroll view, held by association so a SwiftUI library
/// scroll view can wear it without a subclass. A document window passes
/// its clock in so the file-name badge hides with the knob; the library
/// has no badge and keeps a clock of its own.
@MainActor
final class PaperScrollerFade: NSObject {
    private weak var scrollView: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var tracking: NSTrackingArea?
    private var isHovering = false
    /// Last clip origin that counted as a scroll. A fade that only
    /// changes the scroller's alpha can post bounds changes without
    /// moving the page; those must not reveal the chrome again.
    private var lastClipOrigin: NSPoint?
    /// Library (and tests): a clock owned here. The editor uses the
    /// window's shared one.
    private let ownedChrome = ChromeFade()
    private var chromeSink: AnyCancellable?

    private static var associationKey: UInt8 = 0

    static func attach(to scrollView: NSScrollView) {
        if let existing = fade(for: scrollView) {
            existing.bindChrome()
            existing.refreshTracking()
            return
        }
        let fade = PaperScrollerFade(scrollView: scrollView)
        objc_setAssociatedObject(
            scrollView, &associationKey, fade, .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        fade.start()
    }

    static func fade(for scrollView: NSScrollView) -> PaperScrollerFade? {
        objc_getAssociatedObject(scrollView, &associationKey) as? PaperScrollerFade
    }

    private init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        super.init()
    }

    /// `observers` is MainActor-isolated; a plain deinit cannot read it.
    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    private var chrome: ChromeFade {
        (scrollView as? PaperScrollView)?.chromeFade ?? ownedChrome
    }

    private func start() {
        guard scrollView != nil else { return }
        observe()
        bindChrome()
        refreshTracking()
        reveal()
    }

    /// Follow whichever clock the scroll view now names. SwiftUI can
    /// hand the shared one over after the first `apply`. Apply on the
    /// same turn as the badge: hopping through `DispatchQueue.main`
    /// delayed the knob by a run-loop pass.
    func bindChrome() {
        chromeSink = chrome.$isVisible
            .sink { [weak self] visible in
                MainActor.assumeIsolated { self?.applyVisibility(visible) }
            }
        applyVisibility(chrome.isVisible)
    }

    private func observe() {
        guard let scrollView else { return }
        let center = NotificationCenter.default
        scrollView.contentView.postsBoundsChangedNotifications = true
        lastClipOrigin = scrollView.contentView.bounds.origin
        // queue: nil runs on the posting turn. OperationQueue.main can
        // hold the notice until live-scroll tracking ends, which would
        // start the countdown at gesture end and leave momentum uncounted.
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clipBoundsDidChange() }
        })
        observers.append(center.addObserver(
            forName: NSView.frameDidChangeNotification, object: scrollView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTracking() }
        })
        observers.append(center.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let scrollView = self?.scrollView else { return }
                PaperScroller.apply(to: scrollView)
            }
        })
        scrollView.postsFrameChangedNotifications = true
    }

    /// Pointer near the right edge: keep the knob up so it can be dragged.
    func refreshTracking() {
        guard let scrollView else { return }
        if let tracking { scrollView.removeTrackingArea(tracking) }
        let rect = NSRect(
            x: scrollView.bounds.maxX - PaperScroller.hoverWidth,
            y: scrollView.bounds.minY,
            width: PaperScroller.hoverWidth,
            height: scrollView.bounds.height
        )
        // `inVisibleRect` would ignore `rect` and track the whole view, so
        // the strip is rebuilt when the scroll view's frame changes.
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        scrollView.addTrackingArea(area)
        tracking = area
    }

    @objc func mouseEntered(with event: NSEvent) {
        guard !isHovering else { return }
        isHovering = true
        chrome.hold()
    }

    @objc func mouseExited(with event: NSEvent) {
        guard isHovering else { return }
        isHovering = false
        chrome.release()
    }

    /// A bounds notice counts as scrolling only when the clip origin
    /// moved. Momentum keeps moving it after the gesture ends, so the
    /// half-second wait starts from the last of those moves.
    private func clipBoundsDidChange() {
        guard let origin = scrollView?.contentView.bounds.origin else { return }
        defer { lastClipOrigin = origin }
        guard let lastClipOrigin, origin != lastClipOrigin else { return }
        revealAfterScroll()
    }

    /// Window open: show the knob and start the two-second wait.
    func reveal() {
        chrome.revealOnOpen()
        applyVisibility(true)
    }

    /// Clip origin moved: show the knob and match the system scroller.
    func revealAfterScroll() {
        chrome.revealAfterScroll()
        applyVisibility(true)
    }

    private func applyVisibility(_ visible: Bool) {
        guard let scroller = scrollView?.verticalScroller else { return }
        if visible {
            scroller.alphaValue = 1
            return
        }
        // tile() rebinds the clock often; restarting the fade each time
        // would keep the knob up after the badge had gone.
        if scroller.alphaValue == 0 { return }
        // A drag of the knob holds it; AppKit marks that as highlighted.
        if scroller.isHighlighted {
            chrome.revealAfterScroll()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = ChromeFade.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scroller.animator().alphaValue = 0
        }
    }
}
