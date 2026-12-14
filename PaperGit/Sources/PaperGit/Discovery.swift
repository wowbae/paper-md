import CLibgit2
import Foundation

/// Metadata only. Never perform network operations while opening a folder.
public struct Checkout: Sendable, Equatable {
    public let directory: URL
    public let branch: String
    public let remote: URL?
    public let displayRemote: String?
    public let restriction: String?
    public let hasHistory: Bool

    public var title: String {
        guard let displayRemote, let name = displayRemote.split(separator: "/").last else {
            return directory.lastPathComponent
        }
        return name.hasSuffix(".git") ? String(name.dropLast(4)) : String(name)
    }
}

extension GitClient {
    /// Let libgit2 walk up to the nearest readable worktree, including .git files.
    /// The caller keeps its original folder as the visible library root.
    public func discover() -> Checkout? {
        let selected = directory.standardizedFileURL.resolvingSymlinksInPath()
        guard !selected.pathComponents.contains(".git") else { return nil }
        var repo: OpaquePointer?
        defer { git_repository_free(repo) }
        guard git_repository_open_ext(&repo, selected.path, 0, nil) == 0,
              let workdir = git_repository_workdir(repo) else { return nil }
        let root = URL(fileURLWithPath: String(cString: workdir), isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard selected.pathComponents.starts(with: root.pathComponents) else { return nil }
        return inspect(repo, root: root)
    }

    // Only display recognizable SSH locations. Never include URL userinfo or queries.
    private func sshLabel(_ raw: String) -> String? {
        let value: String
        if raw.hasPrefix("git@"), let colon = raw.firstIndex(of: ":") {
            value = "ssh://" + raw.dropFirst(4).prefix { $0 != ":" } + "/" + raw[raw.index(after: colon)...]
        } else {
            value = raw
        }
        guard var parts = URLComponents(string: value), parts.scheme == "ssh",
              parts.host != nil, !parts.path.isEmpty else { return nil }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return parts.string
    }

    private func inspect(_ repo: OpaquePointer?, root: URL) -> Checkout {
        var head, origin: OpaquePointer?
        var upstream = git_buf(), merge = git_buf()
        defer {
            git_reference_free(head)
            git_remote_free(origin)
            git_buf_dispose(&upstream)
            git_buf_dispose(&merge)
        }
        let hasHead = git_repository_head(&head, repo) == 0
        let attached = hasHead && git_reference_is_branch(head) == 1
        let branch = attached ? String(cString: git_reference_shorthand(head)) :
            (hasHead ? "Detached HEAD" : "No commits")
        let ref = "refs/heads/" + branch
        let tracked = attached && git_branch_upstream_remote(&upstream, repo, ref) == 0
        let remoteName = tracked ? String(cString: upstream.ptr) : "origin"
        let found = git_remote_lookup(&origin, repo, remoteName) == 0
        let raw = found ? git_remote_url(origin).map { String(cString: $0) } : nil
        let url = raw.flatMap(URL.init(string:)).flatMap { url -> URL? in
            guard (try? validateRemote(url)) != nil else { return nil }
            return url
        }
        let restriction: String?
        if !attached {
            restriction = "Sync requires a branch with at least one commit."
        } else if git_repository_state(repo) != 0 {
            restriction = "Finish the Git operation in the original checkout before syncing."
        } else if !found {
            restriction = "No remote is configured for this branch."
        } else if url == nil {
            restriction = "Sync requires an HTTPS remote without embedded credentials."
        } else if remoteName != "origin" || !tracked ||
                    git_branch_upstream_merge(&merge, repo, ref) != 0 || String(cString: merge.ptr) != ref {
            restriction = "Sync requires the same branch name on origin."
        } else if let push = git_remote_pushurl(origin), String(cString: push) != raw {
            restriction = "The push destination differs from the fetch destination."
        } else if (try? validateTree(repo, "HEAD")) == nil {
            restriction = "Sync is unavailable for linked files or submodules."
        } else {
            restriction = nil
        }
        return Checkout(directory: root, branch: branch, remote: url,
                        displayRemote: url?.absoluteString ?? raw.flatMap(sshLabel),
                        restriction: restriction, hasHistory: hasHead)
    }
}
