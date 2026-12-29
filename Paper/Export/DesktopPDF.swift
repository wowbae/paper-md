import Foundation

/// Names a PDF on the Desktop after the open document, without replacing
/// a file that is already there.
enum DesktopPDF {
    /// `notes.md` becomes `notes.pdf`. A document with no file yet is
    /// `Untitled.pdf`, the same placeholder the window uses.
    static func stem(for documentURL: URL?) -> String {
        documentURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    /// The first free name in `folder`: `stem.pdf`, then `stem 2.pdf`,
    /// `stem 3.pdf`, and so on.
    static func availableURL(
        for documentURL: URL?,
        in folder: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let stem = stem(for: documentURL)
        let first = folder.appendingPathComponent(stem).appendingPathExtension("pdf")
        if !fileExists(first) { return first }
        var index = 2
        while true {
            let candidate = folder
                .appendingPathComponent("\(stem) \(index)")
                .appendingPathExtension("pdf")
            if !fileExists(candidate) { return candidate }
            index += 1
        }
    }

    /// The user's Desktop. Nil only if the system has no such folder.
    static var desktopFolder: URL? {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }
}
