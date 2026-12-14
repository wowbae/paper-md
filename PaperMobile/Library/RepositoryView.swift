import SwiftUI
import PaperGit

struct ConnectRepositoryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var username = ""
    @State private var token = ""
    @State private var folder = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://host/owner/repo.git", text: $address)
                        .keyboardType(.URL).accessibilityLabel("Repository URL")
                    TextField("Root folder (optional)", text: $folder)
                } header: { Text("Repository") } footer: {
                    Text("Paper keeps a local copy of the default branch for offline editing. Leave the folder blank to open the entire repository.")
                }
                Section {
                    TextField("Username", text: $username)
                    SecureField("Access token", text: $token)
                } header: { Text("Private access") } footer: {
                    Text("Leave both fields blank for public access. Paper stores your token in Keychain on this device.")
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Section {
                    Button { Task { await connect() } } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() }
                            Text(busy ? "Cloning…" : "Connect").bold()
                            Spacer()
                        }
                    }
                    .disabled(address.isEmpty || username.isEmpty != token.isEmpty)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Connect Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
        }
    }

    private func connect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw GitFailure.invalidRemote
            }
            let repo = Repository(id: UUID(), remote: url, username: username, folder: folder)
            try await repo.connect(token: token)
            token = ""
            try LibraryRoot.shared.open(repo)
            dismiss()
        } catch { problem = repositoryMessage(error) }
    }
}

struct RepositorySyncView: View {
    let repository: LibraryRepository
    @Environment(\.dismiss) private var dismiss
    @AppStorage("git.authorName") private var name = ""
    @AppStorage("git.authorEmail") private var email = ""
    @State private var message = ""
    @State private var login = ""
    @State private var accessToken = ""
    private var branch: String { repository.checkout.branch }
    @State private var revisions: [GitClient.Revision] = []
    @State private var paths: [String] = []
    @State private var busy = true
    @State private var reviewedTip: String?
    @State private var ready = false
    @State private var problem: String?
    @State private var synced = false
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Branch", value: branch)
                    if let problem { Text(problem).foregroundStyle(.red) }
                    if synced { Label("Synced", systemImage: "checkmark.circle").foregroundStyle(.green) }
                    if busy { ProgressView() }
                } footer: {
                    if let remote = repository.checkout.displayRemote { Text(remote) }
                    if let restriction = repository.restriction { Text(restriction) }
                }
                if !paths.isEmpty {
                    Section("Changes in this repository") {
                        ForEach(paths, id: \.self) { Text($0).font(.callout) }
                    }
                    if ready { commitFields }
                }
                if ready { syncControls }
                history
            }
            .navigationTitle(repository.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Sync with \(repository.checkout.remote?.host ?? "remote") on \(branch)?", isPresented: $confirm, titleVisibility: .visible) {
                Button(paths.isEmpty ? "Sync and Push Pending Commits" : "Commit All Listed Changes and Sync") {
                    Task { await update(sync: true) }
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
            .task { await update(sync: false) }
        }
    }

    private var commitFields: some View {
        Section("Commit") {
            TextField("Message", text: $message)
            TextField("Author name", text: $name)
            TextField("Author email", text: $email).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    @ViewBuilder private var syncControls: some View {
        if repository.connection == nil {
            Section {
                DisclosureGroup("Private access") {
                    TextField("Username", text: $login)
                    SecureField("Access token", text: $accessToken)
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: { Text("For folders opened in Files, credentials last until you close this sheet.") }
        }
        Section {
            Button(paths.isEmpty ? "Sync Now" : "Commit & Sync") { confirm = true }
                .disabled(login.isEmpty != accessToken.isEmpty || (!paths.isEmpty && [name, email, message].contains {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }))
        } footer: {
            Text("Sync updates the entire checkout and pushes all pending commits on this branch. It pauses if the histories diverge.")
        }
    }

    private var history: some View {
        Section("Recent commits") {
            ForEach(revisions) { revision in
                VStack(alignment: .leading, spacing: 4) {
                    Text(revision.summary).lineLimit(2)
                    Text("\(revision.author) · \(revision.date.formatted(date: .abbreviated, time: .omitted)) · \(revision.id.prefix(7))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func credential() throws -> HTTPSCredential? {
        if let connection = repository.connection { return try connection.credential() }
        guard !accessToken.isEmpty, let url = repository.checkout.remote else { return nil }
        return try HTTPSCredential(repository: url, username: login, token: accessToken)
    }

    private func update(sync: Bool) async {
        busy = true
        ready = false
        problem = nil
        synced = false
        defer { busy = false }
        do {
            let client = try GitClient(directory: repository.checkout.directory)
            if sync {
                do {
                    try await client.sync(reviewedPaths: paths, message: message, name: name, email: email,
                                          credential: credential(), expected: repository.checkout, reviewedTip: reviewedTip)
                    synced = true
                    message = ""
                } catch { problem = repositoryMessage(error) }
            }
            guard repository.checkout.hasHistory else { return }
            revisions = try await client.history()
            reviewedTip = revisions.first?.id
            guard repository.restriction == nil else { return }
            paths = try await client.changes()
            guard repository.permits(paths) else {
                paths = []
                problem = "There are changes outside this folder. Open the repository root to review them before syncing."
                return
            }
            ready = true
        } catch { problem = repositoryMessage(error) }
    }
}
