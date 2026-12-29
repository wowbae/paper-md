import AppKit
import Foundation
import Testing
@testable import Paper

/// Saving, restoring, and clamping a document window's frame by file.
struct WindowFrameStoreTests {
    let main = WindowFrameStore.Screen(
        id: "1", visible: CGRect(x: 0, y: 0, width: 1512, height: 949)
    )
    let side = WindowFrameStore.Screen(
        id: "2", visible: CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    )

    @Test
    func saveAndLoadRoundTripByStandardizedPath() {
        let defaults = TestDefaults("window-frame")
        defer { defaults.remove() }
        let url = URL(fileURLWithPath: "/tmp/notes/today.md")
        let frame = CGRect(x: 80, y: 60, width: 1100, height: 720)
        WindowFrameStore.save(frame, screenID: "1", for: url, defaults: defaults.defaults)
        let loaded = WindowFrameStore.load(
            for: URL(fileURLWithPath: "/tmp/notes/../notes/today.md"), defaults: defaults.defaults
        )
        #expect(loaded?.frame == frame)
        #expect(loaded?.screenID == "1")
        #expect(WindowFrameStore.load(for: URL(fileURLWithPath: "/tmp/other.md"), defaults: defaults.defaults) == nil)
    }

    @Test
    func appFrameRoundTripIsIndependentOfAnyFile() {
        let defaults = TestDefaults("window-frame-app")
        defer { defaults.remove() }
        let frame = CGRect(x: 120, y: 80, width: 1000, height: 700)
        WindowFrameStore.saveApp(frame, screenID: "1", defaults: defaults.defaults)
        let loaded = WindowFrameStore.loadApp(defaults: defaults.defaults)
        #expect(loaded?.frame == frame)
        #expect(loaded?.screenID == "1")
        #expect(WindowFrameStore.load(for: URL(fileURLWithPath: "/tmp/notes/today.md"), defaults: defaults.defaults) == nil)
        WindowFrameStore.save(CGRect(x: 10, y: 10, width: 800, height: 600), screenID: "2", for: URL(fileURLWithPath: "/tmp/notes/today.md"), defaults: defaults.defaults)
        #expect(WindowFrameStore.loadApp(defaults: defaults.defaults)?.frame == frame)
    }

    @Test
    func aFrameOnItsSavedScreenStaysPut() {
        let frame = CGRect(x: 80, y: 60, width: 1100, height: 720)
        let clamped = WindowFrameStore.clamped(
            frame, screens: [main, side], preferredScreenID: "1", fallback: main.visible
        )
        #expect(clamped == frame)
    }

    @Test
    func aMissingScreenClampsOntoTheFallback() {
        let frame = CGRect(x: 1600, y: 40, width: 1100, height: 720)
        let clamped = WindowFrameStore.clamped(
            frame, screens: [main], preferredScreenID: "2", fallback: main.visible
        )
        #expect(clamped.maxX <= main.visible.maxX)
        #expect(clamped.minX >= main.visible.minX)
        #expect(clamped.maxY <= main.visible.maxY)
        #expect(clamped.minY >= main.visible.minY)
        #expect(clamped.width == 1100)
        #expect(clamped.height == 720)
    }

    @Test
    func anOffScreenFrameIsPulledBackOntoAVisibleScreen() {
        let frame = CGRect(x: -400, y: 2000, width: 800, height: 500)
        let clamped = WindowFrameStore.clamped(
            frame, screens: [main], preferredScreenID: nil, fallback: main.visible
        )
        #expect(main.visible.contains(clamped) || main.visible.intersects(clamped))
        #expect(clamped.minX >= main.visible.minX)
        #expect(clamped.minY >= main.visible.minY)
        #expect(clamped.maxX <= main.visible.maxX)
        #expect(clamped.maxY <= main.visible.maxY)
    }

    @Test
    func aFrameLargerThanTheScreenShrinksToFit() {
        let frame = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        let clamped = WindowFrameStore.clamped(
            frame, screens: [main], preferredScreenID: "1", fallback: main.visible
        )
        #expect(clamped == main.visible)
    }

    @Test
    func aFrameStillOnTheSideScreenUsesThatScreenWhenTheSavedOneIsGone() {
        let frame = CGRect(x: 1600, y: 80, width: 1000, height: 700)
        let clamped = WindowFrameStore.clamped(
            frame, screens: [main, side], preferredScreenID: "gone", fallback: main.visible
        )
        #expect(clamped == frame)
    }
}
