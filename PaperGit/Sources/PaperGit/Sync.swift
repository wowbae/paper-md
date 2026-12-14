import CLibgit2
import Foundation

// A link in an untrusted checkout could make the folder browser leave its root.
func validateTree(_ repo: OpaquePointer?, _ reference: String) throws {
    var object: OpaquePointer?
    defer { git_object_free(object) }
    try check(git_revparse_single(&object, repo, reference + "^{tree}"))
    let result = git_tree_walk(object, GIT_TREEWALK_PRE, { _, entry, _ in
        let mode = git_tree_entry_filemode(entry)
        return mode == GIT_FILEMODE_LINK || mode == GIT_FILEMODE_COMMIT ? -1 : 0
    }, nil)
    guard result == 0 else { throw GitFailure.unsupportedTree }
}

extension GitClient {
    public func changes() throws -> [String] {
        try withRepository { repo in
            var list: OpaquePointer?
            defer { git_status_list_free(list) }
            var options = git_status_options()
            try check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
            options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS.rawValue
            try check(git_status_list_new(&list, repo, &options))
            return try (0..<git_status_list_entrycount(list)).map { index in
                guard let entry = git_status_byindex(list, index)?.pointee,
                      entry.head_to_index == nil, let path = entry.index_to_workdir?.pointee.new_file.path,
                      let string = String(validatingCString: path) else { throw GitFailure.unsupportedIndex }
                return string
            }
        }
    }

    public func branch() throws -> String {
        try withRepository { repo in
            var head: OpaquePointer?
            defer { git_reference_free(head) }
            try check(git_repository_head(&head, repo))
            guard git_reference_is_branch(head) == 1 else { throw GitFailure.detachedHead }
            return String(cString: git_reference_shorthand(head))
        }
    }

    /// Run only with the editor closed. Never replace local changes or force-push.
    public func sync(reviewedPaths: [String], message: String, name: String, email: String,
                     credential: HTTPSCredential? = nil, expected: Checkout? = nil,
                     reviewedTip: String? = nil) throws {
        if let expected {
            guard expected.restriction == nil, discover() == expected,
                  try revision() == reviewedTip else { throw GitFailure.dirty }
        }
        guard try changes() == reviewedPaths else { throw GitFailure.dirty }
        if !reviewedPaths.isEmpty {
            try commit(paths: reviewedPaths, message: message, name: name, email: email)
        }
        try fetch(credential: credential)
        let upstream = "refs/remotes/origin/" + (try branch())
        let direction = try withRepository { repo -> Int in
            var local = git_oid(), remote = git_oid()
            try check(git_reference_name_to_id(&local, repo, "HEAD"))
            guard git_reference_name_to_id(&remote, repo, upstream) == 0 else { throw GitFailure.missingBranch }
            if git_oid_equal(&local, &remote) == 1 { return 0 }
            if git_graph_descendant_of(repo, &local, &remote) == 1 { return 1 }
            guard git_graph_descendant_of(repo, &remote, &local) == 1 else { throw GitFailure.diverged }
            guard try !hasChanges() else { throw GitFailure.dirty }
            try validateTree(repo, upstream)
            try fastForward(repo, target: &remote)
            return -1
        }
        if direction > 0 {
            try push(credential: credential)
            try fetch(credential: credential)
        }
        guard try revision() == revision(upstream), try !hasChanges() else { throw GitFailure.dirty }
    }

    private func fastForward(_ repo: OpaquePointer, target: inout git_oid) throws {
        var object, head, updated: OpaquePointer?
        defer {
            git_reference_free(updated)
            git_reference_free(head)
            git_object_free(object)
        }
        try check(git_repository_head(&head, repo))
        try check(git_object_lookup(&object, repo, &target, GIT_OBJECT_COMMIT))
        var options = git_checkout_options()
        try check(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
        options.checkout_strategy = GIT_CHECKOUT_DONT_OVERWRITE_IGNORED.rawValue
        try check(git_checkout_tree(repo, object, &options))
        try check(git_reference_set_target(&updated, head, &target, "Paper fast-forward"))
    }
}
