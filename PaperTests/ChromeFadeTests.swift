import Foundation
import Testing
@testable import Paper

/// The shared clock for the overlay knob and the file-name badge.
@MainActor
struct ChromeFadeTests {
    @Test
    func revealShowsAndHoldKeepsItUpPastTheDelay() async throws {
        let fade = ChromeFade(delay: 0.05)
        fade.reveal()
        #expect(fade.isVisible)
        fade.hold()
        try await Task.sleep(for: .milliseconds(150))
        #expect(fade.isVisible, "a hover hold outlasts the hide delay")
        fade.release()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fade.isVisible)
    }

    @Test
    func stillnessHidesAfterTheDelay() async throws {
        let fade = ChromeFade(delay: 0.05)
        fade.reveal()
        #expect(fade.isVisible)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fade.isVisible)
    }

    @Test
    func namedDelaysMatchTheSystemScrollerAndTheOpenWait() {
        #expect(ChromeFade.openHideDelay == 2)
        #expect(ChromeFade.scrollHideDelay == 0.5)
        #expect(ChromeFade.fadeDuration == 0.2)
    }

    @Test
    func openRevealOutlastsTheScrollDelay() async throws {
        let fade = ChromeFade(openHideDelay: 0.25, scrollHideDelay: 0.05)
        fade.revealOnOpen()
        try await Task.sleep(for: .milliseconds(120))
        #expect(fade.isVisible, "opening keeps the badge past the scroll wait")
        try await Task.sleep(for: .milliseconds(220))
        #expect(!fade.isVisible)
    }

    @Test
    func scrollRevealHidesAfterTheScrollDelay() async throws {
        let fade = ChromeFade(openHideDelay: 0.4, scrollHideDelay: 0.05)
        fade.revealOnOpen()
        fade.revealAfterScroll()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fade.isVisible, "a scroll uses the short wait, not the open wait")
    }

    @Test
    func aLateOpenRevealDoesNotStretchAScrollCountdown() async throws {
        let fade = ChromeFade(openHideDelay: 0.4, scrollHideDelay: 0.05)
        fade.revealAfterScroll()
        fade.revealOnOpen()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fade.isVisible)
    }
}
