import CLibgit2
import Foundation

/// Scope a credential to one canonical HTTPS clone URL. Never store it in Git config.
public struct HTTPSCredential: Sendable {
    let repository: URL
    let username: String
    let token: String

    public init(repository: URL, username: String, token: String) throws {
        try validateRemote(repository)
        guard !username.isEmpty, !token.isEmpty, !username.contains(":"),
              !username.utf8.contains(0), !token.utf8.contains(0) else { throw GitFailure.invalidRemote }
        self.repository = repository
        self.username = username
        self.token = token
    }
}

func validateRemote(_ url: URL) throws {
    guard url.scheme == "https", let host = url.host, !host.isEmpty, url.user == nil,
          url.password == nil, url.query == nil, url.fragment == nil, url.baseURL == nil,
          !url.path.isEmpty else { throw GitFailure.invalidRemote }
}

// One challenge per synchronous libgit2 operation. Reject retries after a wrong token.
final class Challenge {
    let credential: HTTPSCredential
    var attempted = false
    init(_ credential: HTTPSCredential) { self.credential = credential }

    func answer(_ url: String, allowed: UInt32) -> Bool {
        guard !attempted, allowed & GIT_CREDENTIAL_USERPASS_PLAINTEXT.rawValue != 0,
              url == credential.repository.absoluteString else { return false }
        attempted = true
        return true
    }
}

func withAuthentication<T>(_ credential: HTTPSCredential?,
                           _ operation: (git_remote_callbacks) throws -> T) throws -> T {
    var callbacks = git_remote_callbacks()
    try check(git_remote_init_callbacks(&callbacks, UInt32(GIT_REMOTE_CALLBACKS_VERSION)))
    guard let credential else { return try operation(callbacks) }
    let challenge = Challenge(credential)
    callbacks.payload = Unmanaged.passUnretained(challenge).toOpaque()
    callbacks.credentials = { output, url, _, allowed, context in
        guard let context, let url else { return GIT_EAUTH.rawValue }
        let request = Unmanaged<Challenge>.fromOpaque(context).takeUnretainedValue()
        guard request.answer(String(cString: url), allowed: allowed) else { return GIT_EAUTH.rawValue }
        return git_credential_userpass_plaintext_new(output, request.credential.username, request.credential.token)
    }
    return try withExtendedLifetime(challenge) { try operation(callbacks) }
}
