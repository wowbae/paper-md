import AppKit
import Testing
@testable import Paper

/// Overlay scroller: style stays overlay when AppKit tries to switch it,
/// and the content keeps the full width of the scroll view.
@MainActor
struct PaperScrollerTests {
    @Test
    func theEditorScrollerStaysOverlayAndDoesNotReserveWidth() {
        let scrollView = PaperScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let textView = PaperTextView()
        textView.string = "Hello"
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .legacy
        PaperScroller.apply(to: scrollView)
        scrollView.tile()
        #expect(scrollView.scrollerStyle == .overlay)
        #expect(scrollView.verticalScroller is PaperScroller)
        #expect(scrollView.contentView.frame.width == 800, "overlay does not take a column")
        scrollView.scrollerStyle = .legacy
        #expect(scrollView.scrollerStyle == .overlay, "a device change cannot force the wide bar")
    }

    @Test
    func appKitCannotHideTheKnobBehindChromeFade() {
        let scroller = PaperScroller()
        scroller.setChromeAlpha(1, animated: false)
        scroller.alphaValue = 0
        scroller.isHidden = true
        #expect(scroller.alphaValue == 1)
        #expect(!scroller.isHidden)
        scroller.setChromeAlpha(0, animated: false)
        #expect(scroller.alphaValue == 0)
        scroller.alphaValue = 1
        #expect(scroller.alphaValue == 0, "a system flash cannot show the knob either")
    }

    @Test
    func flashScrollersKeepsTheKnobOnTheChromeClock() {
        let scrollView = PaperScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let textView = PaperTextView()
        textView.string = String(repeating: "Line of text\n", count: 80)
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        let fade = ChromeFade(delay: 30)
        scrollView.chromeFade = fade
        PaperScroller.apply(to: scrollView)
        fade.reveal()
        scrollView.flashScrollers()
        #expect(scrollView.verticalScroller?.alphaValue == 1)
        #expect(fade.isVisible)
    }

    @Test
    func clipOriginMovementIsWhatRestartsTheHide() async throws {
        let scrollView = PaperScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let textView = PaperTextView()
        textView.string = String(repeating: "Line of text\n", count: 80)
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        let fade = ChromeFade(delay: 0.05)
        scrollView.chromeFade = fade
        PaperScroller.apply(to: scrollView)
        scrollView.layoutSubtreeIfNeeded()
        fade.reveal()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!fade.isVisible)
        #expect(scrollView.verticalScroller?.alphaValue == 0)

        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 40))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        try await Task.sleep(for: .milliseconds(30))
        #expect(fade.isVisible, "a real clip move shows the knob again")
        #expect(scrollView.verticalScroller?.alphaValue == 1)

        try await Task.sleep(for: .milliseconds(400))
        #expect(!fade.isVisible)
        // A bounds notice that does not move the page must not count.
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        try await Task.sleep(for: .milliseconds(40))
        #expect(!fade.isVisible)
        #expect(scrollView.verticalScroller?.alphaValue == 0)
    }
}
