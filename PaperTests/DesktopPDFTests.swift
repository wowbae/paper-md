import Foundation
import Testing
@testable import Paper

/// Desktop export names: the document stem, then ` 2`, ` 3`, never a replace.
struct DesktopPDFTests {
    @Test
    func theNameIsTheDocumentStemOrUntitled() {
        #expect(DesktopPDF.stem(for: URL(fileURLWithPath: "/notes/расчетная встреча.md")) == "расчетная встреча")
        #expect(DesktopPDF.stem(for: URL(fileURLWithPath: "/tmp/a note with spaces.md")) == "a note with spaces")
        #expect(DesktopPDF.stem(for: nil) == "Untitled")
    }

    @Test
    func anExistingPDFGetsTheNextNumber() {
        let folder = URL(fileURLWithPath: "/Desktop", isDirectory: true)
        let taken: Set<String> = ["notes.pdf", "notes 2.pdf"]
        let url = DesktopPDF.availableURL(
            for: URL(fileURLWithPath: "/notes/notes.md"),
            in: folder,
            fileExists: { taken.contains($0.lastPathComponent) }
        )
        #expect(url.lastPathComponent == "notes 3.pdf")
    }

    @Test
    func aFreeNameIsUsedAsIs() {
        let folder = URL(fileURLWithPath: "/Desktop", isDirectory: true)
        let url = DesktopPDF.availableURL(
            for: nil,
            in: folder,
            fileExists: { _ in false }
        )
        #expect(url.lastPathComponent == "Untitled.pdf")
    }

    @Test
    func untitledCollisionsCountUp() {
        let folder = URL(fileURLWithPath: "/Desktop", isDirectory: true)
        let url = DesktopPDF.availableURL(
            for: nil,
            in: folder,
            fileExists: { $0.lastPathComponent == "Untitled.pdf" }
        )
        #expect(url.lastPathComponent == "Untitled 2.pdf")
    }
}
