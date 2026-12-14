import CLibgit2
import Foundation
import Testing
@testable import PaperGit

private func seed(_ directory: URL) throws {
    var repo, builder, tree: OpaquePointer?
    var author: UnsafeMutablePointer<git_signature>?
    defer {
        git_signature_free(author)
        git_tree_free(tree)
        git_treebuilder_free(builder)
        git_repository_free(repo)
    }
    try check(git_repository_init(&repo, directory.path, 1))
    try check(git_repository_set_head(repo, "refs/heads/manuscript"))
    try check(git_treebuilder_new(&builder, repo, nil))
    var id = git_oid()
    try check(git_treebuilder_write(&id, builder))
    try check(git_tree_lookup(&tree, repo, &id))
    try check(git_signature_now(&author, "Test", "test@example.org"))
    try check(git_commit_create(&id, repo, "HEAD", author, author, nil, "Seed", tree, 0, nil))
}

@Test func concurrentEdits() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "remote.git")
    let phone = root.appending(path: "phone")
    let mac = root.appending(path: "mac")
    let first = try GitClient(directory: phone)
    let other = try GitClient(directory: mac)
    try seed(origin)
    try await first.cloneFrom(origin.path)
    try await other.cloneFrom(origin.path)
    let file = "Chapter I.md"
    let note = phone.appending(path: file)
    let text = "# A draft\n\nCafé ☀️\n"
    try text.write(to: note, atomically: true, encoding: .utf8)
    #expect(try await first.hasChanges())
    try await first.commit(path: file, message: "Write", name: "Test", email: "test@example.org")
    #expect(try await !first.hasChanges())
    await #expect(throws: GitFailure.noChanges) {
        try await first.commit(path: file, message: "Duplicate", name: "Test", email: "test@example.org")
    }
    try await first.push()
    let tip = try await first.revision()
    try await other.fetch()
    #expect(try await other.revision("refs/remotes/origin/manuscript") == tip)
    #expect(try await other.revision() != tip)
    let second = mac.appending(path: file)
    try "Different".write(to: second, atomically: true, encoding: .utf8)
    try await other.commit(path: file, message: "Concurrent", name: "Test", email: "test@example.org")
    let local = try await other.revision()
    await #expect(throws: GitFailure.self) { try await other.push() }
    #expect(try await other.revision() == local)
    #expect(try String(contentsOf: second, encoding: .utf8) == "Different")
    let fresh = root.appending(path: "verify")
    let verifier = try GitClient(directory: fresh)
    try await verifier.cloneFrom(origin.path)
    #expect(try await verifier.revision() == tip)
    #expect(try Data(contentsOf: fresh.appending(path: file)) == Data(text.utf8))
}

@Test func rejectEmbeddedCredentials() async throws {
    let client = try GitClient(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    for value in ["https://user:secret@example.org/a", "http://example.org/a", "https://example.org/a?token=b"] {
        let url = try #require(URL(string: value))
        await #expect(throws: GitFailure.invalidRemote) { try await client.clone(https: url) }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PAPER_GIT_NETWORK_TESTS"] == "1"),
      arguments: ["https://github.com/octocat/Hello-World.git", "https://gitlab.com/gitlab-examples/nodejs.git"])
func publicHTTPS(_ remote: String) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let client = try GitClient(directory: root)
    try await client.clone(https: #require(URL(string: remote)))
    let revision = try await client.revision()
    #expect(revision.count == 40)
    try await client.fetch()
    #expect(try await client.revision() == revision)
    #expect(try await !client.hasChanges())
}

@Test func manualRoundTrip() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "remote.git")
    let first = try GitClient(directory: root.appending(path: "first"))
    let second = try GitClient(directory: root.appending(path: "second"))
    try seed(origin)
    try await first.cloneFrom(origin.path)
    try await second.cloneFrom(origin.path)
    let path = "Draft/One.md"
    let file = root.appending(path: "first/" + path)
    let copy = root.appending(path: "second/" + path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "Early".write(to: file, atomically: true, encoding: .utf8)
    #expect(try await first.changes() == [path])
    await #expect(throws: GitFailure.dirty) {
        try await first.sync(reviewedPaths: [], message: "", name: "", email: "")
    }
    try await first.sync(reviewedPaths: [path], message: "Write", name: "Writer", email: "w@example.org")
    try await second.sync(reviewedPaths: [], message: "", name: "", email: "")
    #expect(try String(contentsOf: copy, encoding: .utf8) == "Early")
    #expect(try await second.history().map(\.summary) == ["Write", "Seed"])
    #expect(try await second.history(limit: 1).first?.author == "Writer")
    try FileManager.default.removeItem(at: copy)
    try await second.sync(reviewedPaths: [path], message: "Delete", name: "Writer", email: "w@example.org")
    try "Late".write(to: file, atomically: true, encoding: .utf8)
    await #expect(throws: GitFailure.diverged) {
        try await first.sync(reviewedPaths: [path], message: "Edit", name: "Writer", email: "w@example.org")
    }
    #expect(try String(contentsOf: file, encoding: .utf8) == "Late")
    #expect(try await first.history(limit: 1).first?.summary == "Edit")
    #expect(try await second.history(limit: 1).first?.summary == "Delete")
}

@Test func credentialsAreScopedToOneRequest() throws {
    let url = try #require(URL(string: "https://example.org/team/notes.git"))
    let credential = try HTTPSCredential(repository: url, username: "reader", token: "fixture")
    let request = Challenge(credential)
    #expect(!request.answer("https://example.org/other", allowed: 1))
    #expect(!request.answer("https://other.example.org/team/notes.git", allowed: 1))
    #expect(!request.answer(url.absoluteString, allowed: 0))
    #expect(request.answer(url.absoluteString, allowed: 1))
    #expect(!request.answer(url.absoluteString, allowed: 1))
}

@Test func refusesLinkedTree() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "remote.git")
    let checkout = root.appending(path: "writer")
    let client = try GitClient(directory: checkout)
    try seed(origin)
    try await client.cloneFrom(origin.path)
    try "Notes".write(to: checkout.appending(path: "target.md"), atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(atPath: checkout.appending(path: "link.md").path,
                                             withDestinationPath: "target.md")
    try await client.commit(paths: ["link.md", "target.md"], message: "Link", name: "Test", email: "a@example.org")
    try await client.push()
    let reader = try GitClient(directory: root.appending(path: "reader"))
    await #expect(throws: GitFailure.unsupportedTree) { try await reader.cloneFrom(origin.path) }
}

@Test func discoversNearestCheckoutWithoutChangingIt() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "remote.git")
    let checkout = root.appending(path: "writer")
    let nested = checkout.appending(path: "Draft/Chapters")
    let client = try GitClient(directory: checkout)
    let plain = try GitClient(directory: root)
    #expect(await plain.discover() == nil)
    try seed(origin)
    let bare = try GitClient(directory: origin)
    #expect(await bare.discover() == nil)
    try await client.cloneFrom(origin.path)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    let picker = try GitClient(directory: nested)
    let config = checkout.appending(path: ".git/config")
    let original = try String(contentsOf: config, encoding: .utf8)
    let local = try #require(await picker.discover())
    #expect(local.title == "writer")
    #expect(local.restriction != nil)
    #expect(local.branch == "manuscript")
    let newConfig = original.replacingOccurrences(of: origin.path, with: "https://example.org/team/notes.git")
    try newConfig.write(to: config, atomically: true, encoding: .utf8)
    let detected = try #require(await picker.discover())
    #expect(detected == (await client.discover()))
    #expect(detected.title == "notes")
    #expect(detected.remote?.absoluteString == "https://example.org/team/notes.git")
    #expect(detected.restriction == nil)
    #expect(try String(contentsOf: config, encoding: .utf8) == newConfig)
    await #expect(throws: GitFailure.dirty) {
        try await client.sync(reviewedPaths: [], message: "", name: "", email: "",
                              expected: detected, reviewedTip: "stale")
    }
    let ssh = original.replacingOccurrences(of: origin.path, with: "git@example.org:team/notes.git")
    try ssh.write(to: config, atomically: true, encoding: .utf8)
    let info = try #require(await picker.discover())
    #expect(info.title == "notes")
    #expect(info.displayRemote == "ssh://example.org/team/notes.git")
    #expect(info.restriction != nil)
    let alternate = newConfig.replacingOccurrences(of: "https://", with: "https://user:fixture@")
    try alternate.write(to: config, atomically: true, encoding: .utf8)
    let hidden = try #require(await picker.discover())
    #expect(hidden.remote == nil)
    #expect(hidden.restriction != nil)
    await #expect(throws: GitFailure.dirty) {
        try await client.sync(reviewedPaths: [], message: "", name: "", email: "", expected: detected)
    }
    try await picker.cloneFrom(origin.path)
    let inner = try #require(await picker.discover())
    #expect(inner.title == "Chapters")
}

@Test func stagedChangesStayStaged() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = root.appending(path: "remote.git")
    let directory = root.appending(path: "writer")
    let client = try GitClient(directory: directory)
    try seed(origin)
    try await client.cloneFrom(origin.path)
    let before = try await client.revision()
    try "Staged".write(to: directory.appending(path: "note.md"), atomically: true, encoding: .utf8)
    do {
        var repo, index: OpaquePointer?
        defer { git_index_free(index); git_repository_free(repo) }
        try check(git_repository_open(&repo, directory.path))
        try check(git_repository_index(&index, repo))
        try check(git_index_add_bypath(index, "note.md"))
        try check(git_index_write(index))
    }
    let index = directory.appending(path: ".git/index")
    let snapshot = try Data(contentsOf: index)
    await #expect(throws: GitFailure.unsupportedIndex) {
        try await client.sync(reviewedPaths: ["note.md"], message: "Test", name: "Test", email: "t@example.org")
    }
    #expect(try await client.revision() == before)
    #expect(try Data(contentsOf: index) == snapshot)
}
