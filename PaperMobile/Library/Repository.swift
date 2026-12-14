import Foundation
import PaperGit
import Security

struct Repository: Identifiable, Codable, Equatable {
    let id: UUID
    let remote: URL
    let username: String
    let folder: String

    var title: String { remote.deletingPathExtension().lastPathComponent }
    var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Repositories/\(id.uuidString)", directoryHint: .isDirectory)
    }
    var root: URL { folder.isEmpty ? directory : directory.appending(path: folder, directoryHint: .isDirectory) }

    static var saved: [Self] {
        guard let data = UserDefaults.standard.data(forKey: "git.repositories") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static var active: Self? {
        saved.first { $0.id.uuidString == UserDefaults.standard.string(forKey: "git.active") }
    }

    func validateRoot() throws {
        guard !folder.hasPrefix("/"), !folder.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
              root.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with:
                directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents),
              try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        else { throw RepositoryError.folder }
    }

    func connect(token: String) async throws {
        let auth = token.isEmpty ? nil : try HTTPSCredential(repository: remote, username: username, token: token)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw RepositoryError.storage }
        let client = try GitClient(directory: directory)
        do {
            try await client.clone(https: remote, credential: auth)
            try validateRoot()
            let data = try JSONEncoder().encode(Self.saved + [self])
            if auth != nil { try saveToken(token) }
            UserDefaults.standard.set(data, forKey: "git.repositories")
        } catch {
            // Only the fresh UUID checkout owned by this failed connection.
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.humanitas.paper.git",
         kSecAttrAccount as String: id.uuidString]
    }

    func saveToken(_ token: String) throws {
        let value = [kSecValueData as String: Data(token.utf8)]
        var attributes = query.merging(value) { _, new in new }
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(attributes as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary, value as CFDictionary) == errSecSuccess else {
                throw RepositoryError.storage
            }
        } else if result != errSecSuccess { throw RepositoryError.storage }
    }

    func credential() throws -> HTTPSCredential? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        let code = SecItemCopyMatching(attributes as CFDictionary, &result)
        if code == errSecItemNotFound && username.isEmpty { return nil }
        guard code == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else { throw RepositoryError.storage }
        return try HTTPSCredential(repository: remote, username: username, token: token)
    }
}

enum RepositoryError: LocalizedError {
    case folder, storage
    var errorDescription: String? {
        switch self {
        case .folder: "Choose an existing folder inside the repository."
        case .storage: "Couldn’t access the saved connection. Check Keychain access and try again."
        }
    }
}

func repositoryMessage(_ error: Error) -> String {
    guard let failure = error as? GitFailure else { return error.localizedDescription }
    switch failure {
    case .diverged: return "The two histories have diverged. Both versions are saved. Resolve the differences before syncing again."
    case .unsupportedIndex: return "This checkout has staged or conflicted changes. Finish them in your Git client before syncing."
    case .dirty: return "Files changed during sync. Review the updated list and try again."
    case .invalidRemote: return "Enter a clean HTTPS clone URL. Put credentials in their separate fields."
    case .unsupportedTree: return "This version cannot open repositories containing symbolic links or submodules."
    case .library(_, let message): return message
    default: return "Couldn’t sync this branch. Check its history and local changes."
    }
}

/// A Files bookmark grants access to a folder. Re-discover Git on each open
/// instead of persisting the provider's temporary URL as a Paper-owned clone.
struct LibraryRepository: Identifiable, Sendable {
    let checkout: Checkout
    let folder: URL
    let connection: Repository?
    var id: URL { checkout.directory }
    var title: String { checkout.title }

    static func discover(in folder: URL, connection: Repository?) async -> Self? {
        guard let client = try? GitClient(directory: folder), let checkout = await client.discover() else {
            return nil
        }
        if let connection {
            guard connection.directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents ==
                    checkout.directory.pathComponents else { return nil }
        }
        return Self(checkout: checkout, folder: folder, connection: connection)
    }

    var restriction: String? {
        if let connection, connection.remote != checkout.remote {
            return "The configured remote has changed. Reconnect before syncing."
        }
        return checkout.restriction
    }

    func permits(_ paths: [String]) -> Bool {
        let components = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let prefix = components.dropFirst(checkout.directory.pathComponents.count)
        return paths.allSatisfy { path in
            path.split(separator: "/").map(String.init).starts(with: prefix)
        }
    }
}
