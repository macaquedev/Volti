import SwiftUI

struct DropboxFolder: Hashable {
    let account: DropboxAccount
    let path: String
    let title: String
}

enum ServicesPage: Hashable {
    case folder(DropboxFolder)
    case accountSettings(DropboxAccount)
}

@MainActor
@Observable
final class ServicesState {
    var selectedAccountID: String? = UserDefaults.standard.string(forKey: "services.lastAccount") {
        didSet { UserDefaults.standard.set(selectedAccountID, forKey: "services.lastAccount") }
    }
    var pages: [ServicesPage] = []
}

/// Full-screen split view: services sidebar card on the left, the selected account's files on the right.
struct ServicesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var state = ServicesState()
    @State private var isEditingAccounts = false
    @State private var showingCodeEntry = false
    @State private var importingFiles = false
    @State private var pendingRemoval: DropboxAccount?
    @State private var loginProvider: ContentProvider?
    @State private var loginEmail = ""
    @State private var loginPassword = ""

    private var service: DropboxService { app.dropbox }

    private var selectedAccount: DropboxAccount? {
        service.accounts.first { $0.id == state.selectedAccountID } ?? service.accounts.first
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 320)
                .frame(maxHeight: .infinity)
                .background(Color(red: 26 / 255, green: 30 / 255, blue: 32 / 255).ignoresSafeArea())
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.panel.sidebar.ignoresSafeArea())
        .sheet(isPresented: $showingCodeEntry) { DropboxCodeEntryView(service: service) }
        .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await app.importFiles(urls) }
        }
        .alert("Dropbox", isPresented: Binding(get: { service.errorMessage != nil }, set: { if !$0 { service.errorMessage = nil } })) {
            Button("OK") { service.errorMessage = nil }
        } message: {
            Text(service.errorMessage ?? "")
        }
        .confirmationDialog(
            pendingRemoval?.displayName ?? "", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            if let account = pendingRemoval {
                if service.isSignedIn(account) {
                    Button("Log Out") { Task { await service.logOut(account) } }
                }
                Button("Remove Account", role: .destructive) {
                    Task { await service.delete(account) }
                    if state.selectedAccountID == account.id { state.pages = [] }
                }
            }
        } message: {
            Text("Downloaded scores stay in your library.")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Services").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                Spacer()
                Button(isEditingAccounts ? "Done" : "Edit") { withAnimation(Motion.editToggle) { isEditingAccounts.toggle() } }
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.primaryText)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(Theme.panel.ink.opacity(0.12), in: Capsule())
                    .disabled(service.accounts.isEmpty && !isEditingAccounts)
                    .accessibilityIdentifier("menu.services.editAccounts")
            }
            .frame(height: 60)
            .offset(y: -9)
            HStack {
                PanelSectionHeader(title: "Cloud Storage", size: 17)
                Spacer()
                Menu {
                    Button("Dropbox", systemImage: "shippingbox") { Task { await service.signInWithBrowser() } }
                    Button("Dropbox with Code\u{2026}", systemImage: "number") { showingCodeEntry = true }
                } label: {
                    Image(systemName: "plus.circle").font(.system(size: 24)).foregroundStyle(Theme.panel.accent)
                        .frame(width: 44, height: 44)
                }
                .disabled(!service.isConfigured)
                .accessibilityLabel("Add Account")
                .accessibilityIdentifier("menu.services.add")
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .padding(.top, 6)
            ForEach(service.accounts) { account in accountRow(account) }
            sidebarRow(title: "Files", symbol: "folder", isSelected: false, identifier: "menu.services.files") {
                importingFiles = true
            }
            if !service.isConfigured {
                Text("Set DropboxAppKey in Info.plist to enable Dropbox.")
                    .font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                    .padding(.horizontal, 26).padding(.top, 12)
            }
            PanelSectionHeader(title: "Content Providers", size: 17)
                .padding(.leading, 16).padding(.top, 24).padding(.bottom, 6)
            ForEach(ContentProvider.all) { provider in
                sidebarRow(title: provider.name, isSelected: false, identifier: "menu.services.provider.\(provider.id)",
                           icon: { provider.icon }) {
                    loginEmail = ""
                    loginPassword = ""
                    loginProvider = provider
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .alert(loginProvider?.name ?? "", isPresented: Binding(get: { loginProvider != nil }, set: { if !$0 { loginProvider = nil } })) {
            TextField("Email Address", text: $loginEmail).textContentType(.emailAddress).keyboardType(.emailAddress)
            SecureField("Password", text: $loginPassword)
            Button("Cancel", role: .cancel) {}
            Button("Log In") {}
        } message: {
            Text("Log in to your \(loginProvider?.name ?? "") account to continue, or visit \(loginProvider?.name ?? "").com to learn more and create an account.")
        }
    }

    private func accountRow(_ account: DropboxAccount) -> some View {
        let title = service.accounts.count > 1 ? "Dropbox (\(account.displayName))" : "Dropbox"
        return HStack(spacing: 0) {
            if isEditingAccounts {
                Button { pendingRemoval = account } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.status.destructive)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(account.displayName)")
            }
            sidebarRow(
                title: title, symbol: "shippingbox", isSelected: account.id == selectedAccount?.id,
                subtitle: service.isSignedIn(account) ? nil : "Logged out \u{00B7} tap to sign in",
                identifier: "menu.services.account.\(account.displayName)"
            ) {
                select(account)
            }
        }
    }

    private func sidebarRow(
        title: String, symbol: String, isSelected: Bool, subtitle: String? = nil, identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        sidebarRow(title: title, isSelected: isSelected, subtitle: subtitle, identifier: identifier,
                   icon: { Image(systemName: symbol).font(.system(size: 22)) }, action: action)
    }

    private func sidebarRow<Icon: View>(
        title: String, isSelected: Bool, subtitle: String? = nil, identifier: String,
        @ViewBuilder icon: () -> Icon, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon().frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 17))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.panel.secondaryText)
                    }
                }
                Spacer()
            }
            .foregroundStyle(isSelected ? Theme.panel.accent : Theme.panel.primaryText)
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(isSelected ? Theme.panel.selectedRow : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ account: DropboxAccount) {
        guard service.isSignedIn(account) else {
            Task { await service.signInWithBrowser() }
            return
        }
        if state.selectedAccountID != account.id { state.pages = [] }
        state.selectedAccountID = account.id
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let account = selectedAccount, service.isSignedIn(account) {
            let root = DropboxFolder(account: account, path: "", title: "Dropbox")
            Group {
                switch state.pages.last {
                case .folder(let folder):
                    DropboxFolderPane(service: service, folder: folder, state: state)
                case .accountSettings(let account):
                    DropboxAccountSettingsView(service: service, account: account) { state.pages.removeLast() }
                case nil:
                    DropboxFolderPane(service: service, folder: root, state: state)
                }
            }
            .id(state.pages.last)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                        .accessibilityIdentifier("menu.services.close")
                }
                .padding(.horizontal, 16)
                .frame(height: 60)
                Spacer()
                VStack(spacing: 14) {
                    Image(systemName: "cloud").font(.system(size: 54, weight: .light)).foregroundStyle(Theme.panel.secondaryText)
                    Text(selectedAccount == nil ? "Add a cloud storage account with \u{2295}." : "Sign in to Dropbox to browse your files.")
                        .font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText)
                    if selectedAccount != nil {
                        PillTextButton(title: "Sign In", isProminent: true) { Task { await service.signInWithBrowser() } }
                    }
                }
                Spacer()
            }
        }
    }
}

@MainActor
struct ContentProvider: Identifiable {
    let id: String
    let name: String
    let icon: AnyView

    private static func disc(_ symbol: String, _ colour: Color) -> AnyView {
        AnyView(Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            .frame(width: 28, height: 28).background(colour, in: Circle()))
    }

    private static func glyph(_ symbol: String) -> AnyView {
        AnyView(Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.white))
    }

    static let all: [ContentProvider] = [
        ContentProvider(id: "musicnotes", name: "Musicnotes", icon: disc("music.note", Color(red: 0.1, green: 0.5, blue: 0.75))),
        ContentProvider(id: "vsm", name: "Virtual Sheet Music", icon: glyph("ear")),
        ContentProvider(id: "presto", name: "Presto Music", icon: disc("forward.fill", Color(red: 0.1, green: 0.5, blue: 0.75))),
        ContentProvider(id: "carlfischer", name: "Carl Fischer", icon: glyph("music.note.list")),
        ContentProvider(id: "presser", name: "Presser", icon: disc("globe", Color(red: 0.1, green: 0.5, blue: 0.75))),
        ContentProvider(id: "brilee", name: "BriLee", icon: AnyView(
            Text("BL").font(.system(size: 17, weight: .semibold, design: .serif).italic()).foregroundStyle(Color(red: 0.2, green: 0.55, blue: 0.85)))),
        ContentProvider(id: "noteflight", name: "Noteflight", icon: glyph("eye")),
    ]
}
