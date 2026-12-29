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
}
