import Combine
import Foundation

/// Shared show-then-fade for the overlay scroller and the file-name
/// badge: both come up on open and while the page scrolls, and both go
/// two seconds after the last of those. Hover holds (title corner, right
/// edge) keep the chrome up without starting a second clock.
@MainActor
final class ChromeFade: ObservableObject {
    /// Seconds of stillness before the chrome fades.
    static let hideDelay: TimeInterval = 2
    /// Fade length shared by the knob and the file-name badge, so they
    /// start and finish together. Ease-in-out on both sides.
    static let fadeDuration: TimeInterval = 0.22

    @Published private(set) var isVisible = true

    private var hideWork: DispatchWorkItem?
    private var holdCount = 0
    private let delay: TimeInterval

    init(delay: TimeInterval = hideDelay) {
        self.delay = delay
    }

    /// Open, scroll, or a hover that just began: show at once. A hold
    /// keeps the chrome up; otherwise the two-second wait starts again.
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
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fadeOut() {
        guard holdCount == 0 else { return }
        isVisible = false
    }
}
