import SwiftUI

struct DropboxFolder: Hashable {
    let account: DropboxAccount
    let path: String
    let title: String
}

struct DropboxAccountSettingsRoute: Hashable {
    let account: DropboxAccount
}

/// Self-contained so it can be hosted in a popover or sheet.
struct ServicesPanel: View {
    let service: DropboxService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ServicesView(service: service)
                .servicesDestinations(service)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

struct ServicesRoute: Hashable {}

extension View {
    /// Must be applied at the root of the hosting NavigationStack, not inside a pushed view.
    func servicesDestinations(_ service: DropboxService) -> some View {
        navigationDestination(for: ServicesRoute.self) { _ in ServicesView(service: service) }
            .navigationDestination(for: DropboxAccount.self) { account in
                DropboxBrowserView(service: service, folder: DropboxFolder(account: account, path: "", title: "Dropbox"))
            }
            .navigationDestination(for: DropboxFolder.self) { DropboxBrowserView(service: service, folder: $0) }
            .navigationDestination(for: DropboxAccountSettingsRoute.self) {
                DropboxAccountSettingsView(service: service, account: $0.account)
            }
    }
}

/// Content only: push it via `ServicesRoute` in a stack that applies `servicesDestinations`.
struct ServicesView: View {
    let service: DropboxService
    @State private var showingCodeEntry = false
    @State private var pendingDelete: DropboxAccount?

    var body: some View {
        List {
            if !service.isConfigured { notConfigured }
            Section("Accounts") {
                if service.accounts.isEmpty {
                    Text("Tap + to add a Dropbox account.").foregroundStyle(.secondary)
                }
                ForEach(service.accounts) { account in accountRow(account) }
            }
        }
        .navigationTitle("Services")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                TransferStopButton(center: service.transfers)
                addMenu
            }
        }
        .safeAreaInset(edge: .bottom) { TransferBar(service: service) }
        .sheet(isPresented: $showingCodeEntry) { DropboxCodeEntryView(service: service) }
        .alert("Dropbox", isPresented: Binding(get: { service.errorMessage != nil }, set: { if !$0 { service.errorMessage = nil } })) {
            Button("OK") { service.errorMessage = nil }
        } message: {
            Text(service.errorMessage ?? "")
        }
        .confirmationDialog(
            "Delete \(pendingDelete?.displayName ?? "account")?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Account", role: .destructive) {
                if let account = pendingDelete { Task { await service.delete(account) } }
            }
        } message: {
            Text("Downloaded scores stay in your library but stop tracking Dropbox.")
        }
    }

    private var notConfigured: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dropbox app key isn't configured yet").font(.headline)
                    Text("Set the DropboxAppKey entry in Info.plist to your Dropbox app's key, then rebuild.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    private var addMenu: some View {
        Menu {
            Button("Dropbox", systemImage: "cloud") { Task { await service.signInWithBrowser() } }
            Button("Dropbox with Code", systemImage: "number") { showingCodeEntry = true }
        } label: {
            Image(systemName: "plus")
        }
        .disabled(!service.isConfigured)
    }

    @ViewBuilder
    private func accountRow(_ account: DropboxAccount) -> some View {
        let signedIn = service.isSignedIn(account)
        let row = HStack {
            Image(systemName: "cloud").foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading) {
                Text("Dropbox")
                Text(signedIn ? "\(account.displayName) · \(account.email)" : "Logged out · tap to sign in")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if case .working = service.activity[account.id] { ProgressView() }
        }
        Group {
            if signedIn {
                NavigationLink(value: account) { row }
            } else {
                Button { Task { await service.signInWithBrowser() } } label: { row }.buttonStyle(.plain)
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = account }
            if signedIn {
                Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right") { Task { await service.logOut(account) } }
                    .tint(.orange)
            }
        }
    }
}

struct DropboxCodeEntryView: View {
    let service: DropboxService
    @Environment(\.dismiss) private var dismiss
    @State private var authorizationURL: URL?
    @State private var code = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Authorize") {
                    if let authorizationURL {
                        Link("Open Dropbox in Safari", destination: authorizationURL)
                    }
                }
                Section("2. Paste the code Dropbox shows") {
                    TextField("Authorization code", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("Sign In with Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign In") {
                        working = true
                        Task {
                            if await service.signIn(withCode: code) { dismiss() }
                            working = false
                        }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || working)
                }
            }
            .onAppear { authorizationURL = service.manualAuthorizationURL() }
        }
    }
}

struct TransferStopButton: View {
    let center: TransferCenter

    var body: some View {
        if center.isActive {
            Button("Stop transfers", systemImage: "stop.circle.fill", role: .destructive) { center.cancelAll() }
                .tint(.red)
        }
    }
}

struct TransferBar: View {
    let service: DropboxService

    var body: some View {
        let running = service.transfers.runningItems
        let failures = service.transfers.items.filter { if case .failed = $0.state { true } else { false } }
        if !running.isEmpty || !failures.isEmpty || service.statusMessage != nil {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(running) { item in
                    HStack {
                        Image(systemName: item.direction == .download ? "arrow.down.circle" : "arrow.up.circle")
                        Text(item.name).lineLimit(1)
                        ProgressView(value: item.progress)
                    }
                }
                ForEach(failures) { item in
                    if case .failed(let message) = item.state {
                        Label("\(item.name): \(message)", systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.footnote)
                    }
                }
                if let message = service.statusMessage {
                    HStack {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") {
                            service.statusMessage = nil
                            service.transfers.clearFinished()
                        }
                        .font(.footnote)
                    }
                }
            }
            .padding()
            .background(.bar)
        }
    }
}
