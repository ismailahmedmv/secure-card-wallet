import SwiftUI
import LocalAuthentication

struct AccountSection: View {
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(LockManager.self) private var lock
    @Environment(BackupManager.self) private var backup
    @Environment(SyncManager.self) private var sync
    @State private var confirmSignOut = false
    @State private var confirmDelete = false

    var body: some View {
        Section("Account") {
            LabeledContent { Text(account.session?.providerName ?? "") } label: {
                TileLabel(account.session?.email.isEmpty == false ? account.session!.email : "Signed in", systemImage: "person.crop.circle.fill")
            }
            Button { confirmSignOut = true } label: { TileLabel("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                .accessibilityIdentifier("signOut")
            Button(role: .destructive) { confirmDelete = true } label: { TileLabel("Delete account", systemImage: "person.crop.circle.badge.xmark") }
            if let e = account.errorMessage { Text(e).font(.footnote).foregroundStyle(.orange) }
        }
        SignInMethodsSection()
        SyncSection()
        .confirmationDialog("Sign out? Items on this device are removed. They stay synced to your account and come back when you sign in with your recovery code.", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Back up & sign out", role: .destructive) {
                Task {
                    await sync.syncNow(store: store, account: account)
                    if let s = account.session, let code = account.recoveryCode { await backup.backupNow(items: store.items, uid: s.uid, code: code, interactive: false) }
                    wipeAndSignOut()
                }
            }
        }
        .confirmationDialog("Delete your account and all backups permanently? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) {
                Task {
                    guard let uid = account.session?.uid else { return }
                    await backup.deleteAll(uid: uid)
                    await sync.deleteRemote(account: account)
                    if await account.deleteAccount() { store.eraseAll(); lock.resetPIN(); lock.lock() }
                }
            }
        }
    }
    @MainActor private func wipeAndSignOut() { store.eraseAll(); lock.resetPIN(); account.signOut(); lock.lock() }
}

struct BackupSection: View {
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(BackupManager.self) private var backup
    @State private var showRestore = false
    @State private var showCode = false

    var body: some View {
        @Bindable var backup = backup
        Section {
            Toggle(isOn: $backup.iCloudOn) { TileLabel("iCloud Drive", systemImage: "icloud.fill") }.accessibilityIdentifier("toggle.icloud")
            Toggle(isOn: Binding(get: { backup.driveOn }, set: { on in
                if on { Task { do { _ = try await GoogleAuth.driveAccessToken(interactive: true); backup.driveOn = true } catch { backup.status = (error as? LocalizedError)?.errorDescription ?? "Couldn't connect Google Drive." } } }
                else { backup.driveOn = false }
            })) {
                VStack(alignment: .leading) {
                    TileLabel("Google Drive", systemImage: "externaldrive.fill.badge.icloud")
                    if backup.driveOn, let e = GoogleAuth.connectedEmail { Text(e).font(.caption).foregroundStyle(.secondary) }
                }
            }.accessibilityIdentifier("toggle.drive")
            Button {
                guard let s = account.session, let code = account.recoveryCode else { return }
                Task { await backup.backupNow(items: store.items, uid: s.uid, code: code) }
            } label: { HStack { TileLabel("Back up now", systemImage: "arrow.up.circle.fill"); Spacer(); if backup.busy { ProgressView() } } }
                .disabled(backup.busy).accessibilityIdentifier("backupNow")
            Button { showRestore = true } label: { TileLabel("Restore from backup", systemImage: "arrow.down.circle.fill") }.accessibilityIdentifier("restoreBackup")
            Button { Task { if await Self.authenticate() { showCode = true } } } label: { TileLabel("View recovery code", systemImage: "key.horizontal.fill") }
            if let status = backup.status { Text(status).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("backupStatus") }
        } header: { Text("Encrypted backup") } footer: {
            Text(backup.lastBackup.map { "Last backup \($0.formatted(.relative(presentation: .named))). " } ?? "" ) + Text("Backups are end-to-end encrypted with your recovery code and update automatically when you make changes.")
        }
        .sheet(isPresented: $showRestore) { RestoreSheet() }
        .alert("Recovery code", isPresented: $showCode) { Button("Done") {} } message: { Text(account.recoveryCode ?? "—") }
    }

    static func authenticate() async -> Bool {
        if LaunchArgs.uiTest { return true }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Show your recovery code")) == true
    }
}

struct RestoreSheet: View {
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(BackupManager.self) private var backup
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section(footer: Text("Restoring merges the backup with this device — the newest version of each item wins.")) {
                    ForEach(backup.allProviders, id: \.name) { p in
                        Button { Task { await restore(p) } } label: { TileLabel(p.name, systemImage: p.symbol) }
                            .accessibilityIdentifier("restore.\(p.name)")
                    }
                }
                if backup.busy { ProgressView() }
                if let message { Text(message).accessibilityIdentifier("restoreMessage") }
            }
            .navigationTitle("Restore").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("restoreDone") } }
        }
    }
    @MainActor private func restore(_ p: BackupProvider) async {
        guard let s = account.session, let code = account.recoveryCode else { return }
        do {
            let (added, updated) = try await backup.restore(from: p, uid: s.uid, code: code, into: store)
            message = "Restored \(added + updated) items (\(added) new)."
        } catch { message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}
