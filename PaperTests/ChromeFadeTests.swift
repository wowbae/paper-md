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
}
