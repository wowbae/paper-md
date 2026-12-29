import Combine
import Foundation

/// Shared show-then-fade for the file-name badge. The overlay knob is
/// AppKit's, and it starts hiding about half a second after the page
/// stops, including momentum. The badge uses that same wait after a
/// scroll. A newly opened window still keeps the badge up for two seconds.
/// Hover holds (title corner, right edge) keep the badge up without
/// starting a second clock.
@MainActor
final class ChromeFade: ObservableObject {
    /// Seconds the badge stays after a window opens.
    static let openHideDelay: TimeInterval = 2
    /// Seconds after the last clip-origin move before the badge fades.
    /// The system overlay scroller starts its own fade at about this time.
    static let scrollHideDelay: TimeInterval = 0.5
    /// Fade length of the badge, ease-in-out, matching the system scroller.
    static let fadeDuration: TimeInterval = 0.2

    @Published private(set) var isVisible = true

    private var hideWork: DispatchWorkItem?
    private var holdCount = 0
    /// Wait used by the next hide. Open starts at two seconds; a scroll
    /// switches it to the system scroller's half second.
    private var hideDelay: TimeInterval
    private let openHideDelay: TimeInterval
    private let scrollHideDelay: TimeInterval
    /// A late open reveal must not stretch a countdown a scroll already started.
    private var didScroll = false

    /// `delay` pins both waits, for tests that do not care which reveal ran.
    init(
        delay: TimeInterval? = nil,
        openHideDelay: TimeInterval = ChromeFade.openHideDelay,
        scrollHideDelay: TimeInterval = ChromeFade.scrollHideDelay
    ) {
        let open = delay ?? openHideDelay
        let scroll = delay ?? scrollHideDelay
        self.openHideDelay = open
        self.scrollHideDelay = scroll
        self.hideDelay = open
    }

    /// Window open, or the file name changing: show at once and keep the
    /// two-second wait, unless a scroll has already shortened it.
    func revealOnOpen() {
        if !didScroll { hideDelay = openHideDelay }
        reveal()
    }

    /// Last clip-origin move, momentum included: show at once and start
    /// the half-second wait that matches the system scroller.
    func revealAfterScroll() {
        didScroll = true
        hideDelay = scrollHideDelay
        reveal()
    }

    /// Show at once. A hold keeps the badge up; otherwise the current
    /// wait starts again.
    func reveal() {
        hideWork?.cancel()
        isVisible = true
        if holdCount == 0 { scheduleHide() }
    }

    /// Pointer on the title corner or the scroller's edge: stay visible.
    func hold() {
        holdCount += 1
        reveal()
    }

    func release() {
        holdCount = max(0, holdCount - 1)
        if holdCount == 0 { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.fadeOut()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: work)
    }

    private func fadeOut() {
        guard holdCount == 0 else { return }
        isVisible = false
    }
}
