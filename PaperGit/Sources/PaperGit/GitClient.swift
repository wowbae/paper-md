import CLibgit2
import Foundation

public enum GitFailure: Error, Equatable {
    case library(Int32, String)
    case invalidRemote, detachedHead, unsupportedIndex, noChanges, diverged, dirty, unsupportedTree, missingBranch
}

func check(_ result: Int32) throws {
    guard result < 0 else { return }
    let message = git_error_last()?.pointee.message.map { String(cString: $0) }
    throw GitFailure.library(result, message ?? "Git operation failed")
}

private final class Runtime: Sendable {
    let result = git_libgit2_init()
    deinit { git_libgit2_shutdown() }
}

/// One owner per checkout. C handles live only for the duration of a synchronous operation.
public actor GitClient {
    private static let runtime = Runtime()
    let directory: URL

    public init(directory: URL) throws {
        try check(Self.runtime.result)
        self.directory = directory
    }

    public func clone(https url: URL, credential: HTTPSCredential? = nil) throws {
        try validateRemote(url)
        try cloneFrom(url.absoluteString, credential: credential)
    }

    func cloneFrom(_ remote: String, credential: HTTPSCredential? = nil) throws {
        try withAuthentication(credential) { callbacks in
            var repo: OpaquePointer?
            defer { git_repository_free(repo) }
            var options = git_clone_options()
            try check(git_clone_options_init(&options, UInt32(GIT_CLONE_OPTIONS_VERSION)))
            options.fetch_opts.callbacks = callbacks
            options.fetch_opts.follow_redirects = GIT_REMOTE_REDIRECT_NONE
            try check(git_clone(&repo, remote, directory.path, &options))
            try validateTree(repo, "HEAD")
        }
    }

    public struct Revision: Identifiable, Sendable {
        public let id: String
        public let summary: String
        public let author: String
        public let date: Date
    }

    public func history(limit: Int = 30) throws -> [Revision] {
        try withRepository { repo in
            var walk: OpaquePointer?
            defer { git_revwalk_free(walk) }
            try check(git_revwalk_new(&walk, repo))
            try check(git_revwalk_push_head(walk))
            var entries: [Revision] = []
            while entries.count < limit {
                var id = git_oid()
                let result = git_revwalk_next(&id, walk)
                if result == GIT_ITEROVER.rawValue { break }
                try check(result)
                var commit: OpaquePointer?
                defer { git_commit_free(commit) }
                try check(git_commit_lookup(&commit, repo, &id))
                entries.append(Revision(id: String(cString: git_oid_tostr_s(&id)),
                                        summary: String(cString: git_commit_summary(commit)),
                                        author: String(cString: git_commit_author(commit).pointee.name),
                                        date: Date(timeIntervalSince1970: Double(git_commit_time(commit)))))
            }
            return entries
        }
    }

    func withRepository<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        var repo: OpaquePointer?
        defer { git_repository_free(repo) }
        try check(git_repository_open(&repo, directory.path))
        return try body(repo!)
    }

    public func revision(_ ref: String = "HEAD") throws -> String {
        try withRepository { repo in
            var oid = git_oid()
            try check(git_reference_name_to_id(&oid, repo, ref))
            return String(cString: git_oid_tostr_s(&oid))
        }
    }

    public func hasChanges() throws -> Bool {
        try withRepository { repo in
            var list: OpaquePointer?
            defer { git_status_list_free(list) }
            try check(git_status_list_new(&list, repo, nil))
            return git_status_list_entrycount(list) > 0
        }
    }


    public func commit(path: String, message: String, name: String, email: String) throws {
        try commit(paths: [path], message: message, name: name, email: email)
    }

    public func commit(paths: [String], message: String, name: String, email: String) throws {
        try withRepository { repo in
            var index, parent, oldTree, tree, head: OpaquePointer?
            var author: UnsafeMutablePointer<git_signature>?
            defer {
                git_signature_free(author)
                git_tree_free(tree)
                git_tree_free(oldTree)
                git_commit_free(parent)
                git_reference_free(head)
                git_index_free(index)
            }
            try check(git_repository_head(&head, repo))
            guard git_reference_is_branch(head) == 1 else { throw GitFailure.detachedHead }
            try check(git_commit_lookup(&parent, repo, git_reference_target(head)))
            try check(git_commit_tree(&oldTree, parent))
            try check(git_repository_index(&index, repo))
            var id = git_oid()
            try check(git_index_write_tree(&id, index))
            guard git_oid_equal(&id, git_tree_id(oldTree)) == 1 else { throw GitFailure.unsupportedIndex }
            for path in paths {
                guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
                      !path.utf8.contains(0) else { throw GitFailure.unsupportedTree }
                if FileManager.default.fileExists(atPath: directory.appending(path: path).path) {
                    try check(git_index_add_bypath(index, path))
                } else {
                    try check(git_index_remove_bypath(index, path))
                }
            }
            try check(git_index_write_tree(&id, index))
            guard git_oid_equal(&id, git_tree_id(oldTree)) == 0 else { throw GitFailure.noChanges }
            try check(git_tree_lookup(&tree, repo, &id))
            try check(git_signature_now(&author, name, email))
            try check(git_commit_create(&id, repo, "HEAD", author, author, nil, message, tree, 1, &parent))
            try check(git_index_write(index))
        }
    }

    public func fetch(credential: HTTPSCredential? = nil) throws {
        try withRepository { repo in
            var remote: OpaquePointer?
            defer { git_remote_free(remote) }
            try check(git_remote_lookup(&remote, repo, "origin"))
            try withAuthentication(credential) { callbacks in
                var options = git_fetch_options()
                try check(git_fetch_options_init(&options, UInt32(GIT_FETCH_OPTIONS_VERSION)))
                options.callbacks = callbacks
                options.follow_redirects = GIT_REMOTE_REDIRECT_NONE
                try check(git_remote_fetch(remote, nil, &options, nil))
            }
        }
    }

    public func push(credential: HTTPSCredential? = nil) throws {
        try withRepository { repo in
            var remote, head: OpaquePointer?
            defer {
                git_reference_free(head)
                git_remote_free(remote)
            }
            try check(git_remote_lookup(&remote, repo, "origin"))
            try check(git_repository_head(&head, repo))
            guard git_reference_is_branch(head) == 1 else { throw GitFailure.detachedHead }
            let ref = String(cString: git_reference_name(head))
            var options = git_push_options()
            try check(git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)))

            var spec = strdup("\(ref):\(ref)")
            defer { free(spec) }
            try withUnsafeMutablePointer(to: &spec) { pointer in
                var specs = git_strarray(strings: pointer, count: 1)
                try withAuthentication(credential) { callbacks in
                    options.callbacks = callbacks
                    options.follow_redirects = GIT_REMOTE_REDIRECT_NONE
                    options.callbacks.push_update_reference = { _, status, _ in status == nil ? 0 : -1 }
                    try check(git_remote_push(remote, &specs, &options))
                }
            }
        }
    }
}
