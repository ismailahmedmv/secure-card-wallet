import SwiftUI
import LocalAuthentication
import AuthenticationServices

struct AccountSection: View {
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(LockManager.self) private var lock
    @Environment(BackupManager.self) private var backup
    @Environment(SyncManager.self) private var sync
    @Environment(ShareCenter.self) private var shares
    @State private var confirmSignOut = false
    @State private var signingOut = false
    @State private var confirmDelete = false

    var body: some View {
        Section("Account") {
            LabeledContent { Text(account.session?.providerName ?? "") } label: {
                TileLabel(account.session?.email.isEmpty == false ? account.session!.email : "Signed in", systemImage: "person.crop.circle.fill")
            }
            // Each question belongs to its own button. On another row it doesn't open while that row is scrolled out of sight, and the button seems dead.
            Button { confirmSignOut = true } label: { HStack { TileLabel("Sign out", systemImage: "rectangle.portrait.and.arrow.right"); Spacer(); if signingOut { ProgressView() } } }
                .accessibilityIdentifier("signOut").disabled(busy)
                .signingOut(asking: $confirmSignOut, busy: $signingOut, title: "Sign out?",
                            message: "Items on this device are removed. They stay synced to your account and come back when you sign in with your recovery code.")
            Button(role: .destructive) { confirmDelete = true } label: {
                HStack { TileLabel("Delete account", systemImage: "person.crop.circle.badge.xmark"); Spacer(); if account.deleting { ProgressView() } }
            }.accessibilityIdentifier("deleteAccount").disabled(busy)
                .confirmationDialog("Delete your account and all backups permanently? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete account", role: .destructive) { Task { await deleteAccount() } }
                }
                .sheet(isPresented: Binding(get: { account.needsReauth }, set: { if !$0 { account.needsReauth = false } })) {
                    ReauthSheet { Task { await deleteAccount() } }
                }
            if let e = account.errorMessage { Text(e).font(.footnote).foregroundStyle(.orange) }
        }
    }
    private var busy: Bool { signingOut || account.deleting }

    @MainActor private func deleteAccount() async {
        await Self.delete(account: account, sync: sync, shares: shares, backup: backup) { [store, lock, sync] in store.eraseAll(); sync.leave(); lock.resetPIN(); lock.lock() }
    }
    /// Deletes the account's data and then the account itself, and wipes this device once all of that worked.
    /// Syncing, sharing and backups wait meanwhile, so that they can't put anything back.
    @MainActor static func delete(account: AccountStore, sync: SyncManager, shares: ShareCenter, backup: BackupManager, wipe: @MainActor () -> Void) async {
        guard !account.deleting else { return }
        account.deleting = true; account.errorMessage = nil; defer { account.deleting = false }
        let outcome = await sync.paused { await shares.paused { await backup.paused {
            await AccountDeletion.run(prepare: { try await account.deletionAccess() }, removeData: { access in
                await account.endAppleLink(access)   // first, because Apple's code only works for a few minutes
                try await shares.deleteAll(uid: access.uid, email: access.email, token: access.token)
                try await sync.deleteRemote(uid: access.uid, token: access.token)
                await backup.deleteAll(uid: access.uid)
            }, deleteAccount: { try await account.deleteAccount($0) }, wipe: wipe)
        } } }
        switch outcome {
        case .done: break
        case .needsReauth: account.askToConfirm()
        case .failed(let message): account.errorMessage = message
        }
    }
    /// Returns whether the items on this device are now stored in at least one of the two places, or there are none.
    /// If this device joined a synced wallet and still couldn't sync, the backup stays as it is, because it may hold items that aren't here yet.
    @MainActor static func syncAndBackUp(store: VaultStore, account: AccountStore, sync: SyncManager, backup: BackupManager) async -> Bool {
        var saved = false, items = store.items
        repeat {   // once more if something was changed while this was working
            saved = await sync.syncWhenFree(store: store, account: account); items = store.items
            if !items.isEmpty, !sync.awaitsFirstSync(account), let s = account.session, let code = account.recoveryCode,   // an empty wallet never replaces the backup here
               await backup.backupNow(items: items, uid: s.uid, code: code, interactive: false) { saved = true }
        } while store.items != items
        return saved || items.isEmpty
    }
}

/// Signing out of this device, from Settings and from "Forgot PIN?" on the lock screen. It asks first, then saves what is here to sync
/// or a backup. When neither works it asks again, because signing out wipes this device.
private struct SigningOut: ViewModifier {
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(LockManager.self) private var lock
    @Environment(BackupManager.self) private var backup
    @Environment(SyncManager.self) private var sync
    @Binding var asking: Bool
    @Binding var busy: Bool
    let title: String
    let message: String
    @State private var unsaved = false

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: $asking) {
                Button("Sign out", role: .destructive) { Task { await saveAndLeave() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(message) }
            .alert("Your items aren't backed up", isPresented: $unsaved) {
                Button("Sign out anyway", role: .destructive) { leave() }
                Button("Stay signed in", role: .cancel) {}
            } message: { Text("We couldn't sync or back up just now. If you sign out, changes that are only on this device are lost.") }
    }

    /// Wipes this device only when its items were just synced or backed up. Otherwise it asks again first.
    @MainActor private func saveAndLeave() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let wasLocked = !lock.isUnlocked
        let saved = await AccountSection.syncAndBackUp(store: store, account: account, sync: sync, backup: backup)
        if wasLocked && lock.isUnlocked { return }   // remembered the PIN after all: nothing is wiped
        if saved { leave() } else { unsaved = true }
    }
    @MainActor private func leave() { store.eraseAll(); lock.resetPIN(); account.signOut(); sync.leave(); lock.lock() }
}

extension View {
    func signingOut(asking: Binding<Bool>, busy: Binding<Bool>, title: String, message: String) -> some View {
        modifier(SigningOut(asking: asking, busy: busy, title: title, message: message))
    }
}

struct BackupSection: View {
    @Environment(LockManager.self) private var lock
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
                TileLabel("Google Drive", systemImage: "externaldrive.fill.badge.icloud", detail: backup.driveOn ? GoogleAuth.connectedEmail : nil)
            }.accessibilityIdentifier("toggle.drive")
            Button {
                guard let s = account.session, let code = account.recoveryCode else { return }
                Task { await backup.backupNow(items: store.items, uid: s.uid, code: code) }
            } label: { HStack { TileLabel("Back up now", systemImage: "arrow.up.circle.fill"); Spacer(); if backup.busy { ProgressView() } } }
                .disabled(backup.busy).accessibilityIdentifier("backupNow")
            // Each opens from its own button, for the reason given at "Sign out".
            Button { showRestore = true } label: { TileLabel("Restore from backup", systemImage: "arrow.down.circle.fill") }.accessibilityIdentifier("restoreBackup")
                .sheet(isPresented: $showRestore) { RestoreSheet() }
            Button { Task { if await Self.authenticate() { showCode = true } } } label: { TileLabel("View recovery code", systemImage: "key.horizontal.fill") }.accessibilityIdentifier("viewRecoveryCode")
                .alert("Recovery code", isPresented: $showCode) { Button("Done") {} } message: { Text(account.recoveryCode ?? "—") }
                .onChange(of: lock.timesLeft) { showCode = false }
            if let status = backup.status { Text(status).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("backupStatus") }
        } header: { Text("Encrypted backup") } footer: {
            Text(backup.lastBackup.map { "Last backup \($0.formatted(.relative(presentation: .named))). " } ?? "" ) + Text("Backups are end-to-end encrypted with your recovery code and update automatically when you make changes.")
        }
        .disabled(account.deleting)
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

/// Asks the person to confirm their sign-in again before the account is deleted.
struct ReauthSheet: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    var onConfirmed: () -> Void
    @State private var password = ""
    @State private var nonce = AppleNonce.random()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if account.appleFirst && account.usesApple {
                        Text("Confirm with Apple to delete your Secure Card Wallet account. Your account hasn't been deleted yet.")
                            .font(.callout)
                    } else {
                        Text("For your security, confirm it's you to delete \(account.session?.email.isEmpty == false ? account.session!.email : "this account"). Your account hasn't been deleted yet.")
                            .font(.callout)
                    }
                }
                if account.appleFirst { apple }
                if account.providers.contains("password") || account.providers.isEmpty && account.session?.provider == "password" {
                    Section("Password") {
                        SecureField("Password", text: $password).textContentType(.password).accessibilityIdentifier("reauthPassword")
                        Button("Confirm and delete account", role: .destructive) { Task { if await account.reauthenticate(password: password) { done() } } }
                            .disabled(password.isEmpty || account.busy).accessibilityIdentifier("reauthConfirm")
                    }
                }
                if account.providers.contains("google.com") || account.session?.provider == "google.com" {
                    Section { Button { Task { if await account.reauthenticateGoogle() { done() } } } label: { TileLabel("Confirm with Google", systemImage: "g.circle.fill") } }
                }
                if !account.appleFirst { apple }
                if account.busy { ProgressView() }
                if let e = account.errorMessage { Text(e).foregroundStyle(.orange).accessibilityIdentifier("reauthError") }
            }
            .navigationTitle("Confirm it's you").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { account.errorMessage = nil; await account.refreshProviders() }
        }
    }
    @ViewBuilder private var apple: some View {
        if account.usesApple {
            Section {
                SignInWithAppleButton(.continue) { req in
                    nonce = AppleNonce.random(); req.requestedScopes = []; req.nonce = AppleNonce.sha256(nonce)
                } onCompletion: { r in Task { if await account.reauthenticate(apple: r, rawNonce: nonce) { done() } } }
                .frame(height: 44)
            }
        }
    }
    private func done() { dismiss(); onConfirmed() }
}
