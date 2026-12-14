import Foundation
import Security
import Testing
@testable import Paper

struct RepositoryTests {
    @Test func nestedRootStaysInsideCheckout() throws {
        let id = UUID()
        let remote = try #require(URL(string: "https://example.org/notes.git"))
        func repo(_ folder: String) -> Repository {
            Repository(id: id, remote: remote, username: "", folder: folder)
        }
        let good = repo("Draft/Chapters")
        try FileManager.default.createDirectory(at: good.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: good.directory) }
        try good.validateRoot()
        try repo("").validateRoot()
        for path in [".git", "/Draft", "Draft/..", "../", "Draft/Missing"] {
            #expect(throws: (any Error).self) { try repo(path).validateRoot() }
        }
        #expect(good.title == "notes")
    }

    @Test func keychainRoundTrip() throws {
        let url = try #require(URL(string: "https://example.org/notes.git"))
        let repo = Repository(id: UUID(), remote: url, username: "test", folder: "")
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                           kSecAttrService as String: "org.humanitas.paper.git",
                           kSecAttrAccount as String: repo.id.uuidString] as CFDictionary)
        }
        try repo.saveToken("fixture-only")
        #expect(try repo.credential() != nil)
        try repo.saveToken("fixture-replacement")
        #expect(try repo.credential() != nil)
        #expect(try !String(decoding: JSONEncoder().encode(repo), as: UTF8.self).contains("fixture"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PAPER_GIT_NETWORK_TESTS"] == "1"))
    func cloneAndReopen() async throws {
        let remote = try #require(URL(string: "https://github.com/octocat/Spoon-Knife.git"))
        let repo = Repository(id: UUID(), remote: remote, username: "", folder: "")
        let defaults = UserDefaults.standard
        let previous = defaults.data(forKey: "git.repositories")
        defer {
            defaults.set(previous, forKey: "git.repositories")
            try? FileManager.default.removeItem(at: repo.directory)
        }
        try await repo.connect(token: "")
        let restored = try #require(Repository.saved.first { $0.id == repo.id })
        #expect(restored == repo)
        try restored.validateRoot()
        let connected = try #require(await LibraryRepository.discover(in: restored.root, connection: restored))
        #expect(connected.title == "Spoon-Knife")
        #expect(connected.restriction == nil)
        let chapter = restored.root.appending(path: "Draft/Chapters", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: chapter, withIntermediateDirectories: true)
        let picked = try #require(await LibraryRepository.discover(in: chapter, connection: nil))
        #expect(picked.checkout == connected.checkout)
        #expect(picked.folder == chapter)
        #expect(picked.permits(["Draft/Chapters/one.md"]))
        #expect(!picked.permits(["Draft/Chapters/one.md", "Draft/Chapters2/two.md"]))
        #expect(!picked.permits(["README.md"]))
        #expect(connected.permits(["README.md"]))
        let listing = FolderListing.load(restored.root, isDefaultRoot: false)
        #expect(listing.notes.contains { $0.url.lastPathComponent == "README.md" })
        #expect(!FolderListing.index(under: restored.root, isDefaultRoot: false).search("README").isEmpty)
    }
}
