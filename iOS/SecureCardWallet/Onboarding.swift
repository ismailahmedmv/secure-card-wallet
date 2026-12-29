import SwiftUI
import AuthenticationServices

struct WelcomeView: View {
    @Environment(AccountStore.self) private var account
    @State private var showEmail = false
    @State private var nonce = AppleNonce.random()

    var body: some View {
        ZStack {
            AppBackground()
            GeometryReader { screen in ScrollView {   // scrolls when very large text needs more than one screen
            VStack(spacing: 22) {
                Spacer()
                Image("IconPreview-Midnight").resizable().scaledToFit().frame(width: 112, height: 112)
                    .clipShape(.rect(cornerRadius: 26)).shadow(color: .blue.opacity(0.45), radius: 24, y: 10)
                VStack(spacing: 8) {
                    Text("Secure Card Wallet").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("Your cards, passwords and notes —\nencrypted and backed up safely.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(spacing: 12) {
                    SignInWithAppleButton(.continue) { req in
                        nonce = AppleNonce.random()
                        req.requestedScopes = [.email]
                        req.nonce = AppleNonce.sha256(nonce)
                    } onCompletion: { result in
                        Task { await account.apple(result, rawNonce: nonce) }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 54).clipShape(.capsule)
                    .accessibilityIdentifier("appleButton")

                    Button { Task { await account.google() } } label: {
                        HStack(spacing: 10) {
                            Text("G").font(.title3.bold()).foregroundStyle(LinearGradient(colors: [.blue, .red, .yellow, .green], startPoint: .topLeading, endPoint: .bottomTrailing))
                            Text("Continue with Google").font(.headline)
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glass).accessibilityIdentifier("googleButton")

                    Button { showEmail = true } label: {
                        Label("Continue with Email", systemImage: "envelope.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glass).accessibilityIdentifier("emailButton")
                }
                if account.busy { ProgressView() }
                if let e = account.errorMessage, !showEmail {
                    Text(e).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Text("Already use the app on another device? Sign in the same way here.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text("By continuing you agree to keep your recovery code safe. We can't read your data.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity, minHeight: screen.size.height)
            }.scrollBounceBehavior(.basedOnSize) }
        }
        .sheet(isPresented: $showEmail) { EmailAuthView() }
    }
}

struct EmailAuthView: View {
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var signUp = true
    @State private var email = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var info: String?

    private var mismatch: Bool { signUp && !password2.isEmpty && password != password2 }

    /// UI tests get a plain text field: on the simulator a SecureField loses typed characters
    /// (focus moves to the password suggestions), and its contents can't be read back to check them.
    @ViewBuilder private func passwordField(_ title: String, text: Binding<String>, content: UITextContentType, id: String) -> some View {
        if LaunchArgs.uiTest {
            TextField(title, text: text).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier(id)
        } else {
            SecureField(title, text: text).textContentType(content).accessibilityIdentifier(id)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("", selection: $signUp) { Text("Create account").tag(true); Text("Sign in").tag(false) }
                    .pickerStyle(.segmented).listRowBackground(Color.clear)
                Section {
                    TextField("Email", text: $email).textContentType(LaunchArgs.uiTest ? nil : .username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("field.email")
                    passwordField("Password", text: $password, content: signUp ? .newPassword : .password, id: "field.password")
                    if signUp {
                        passwordField("Confirm password", text: $password2, content: .newPassword, id: "field.password2")
                    }
                } footer: {
                    if mismatch { Text("Passwords don't match.").foregroundStyle(.orange) }
                    else if signUp { Text("At least 8 characters with letters and numbers.") }
                }
                Section {
                    Button {
                        Task { await account.email(signUp: signUp, email: email, password: password); if account.isSignedIn { dismiss() } }
                    } label: {
                        HStack { Spacer(); if account.busy { ProgressView() } else { Text(signUp ? "Create account" : "Sign in").bold() }; Spacer() }
                    }
                    .disabled(email.isEmpty || password.isEmpty || mismatch || (signUp && password2.isEmpty) || account.busy)
                    .accessibilityIdentifier("emailSubmit")
                    if !signUp {
                        Button("Forgot password?") { Task { if await account.resetPassword(email: email) { info = "Check your inbox for a reset link." } } }
                    }
                }
                if let e = account.errorMessage { Text(e).foregroundStyle(.orange).font(.footnote).accessibilityIdentifier("authError") }
                if let info { Text(info).foregroundStyle(.green).font(.footnote) }
            }
            .scrollContentBackground(.hidden).background(AppBackground())
            .navigationTitle(signUp ? "Create account" : "Sign in").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: signUp) { account.errorMessage = nil }
        }
    }
}

// MARK: - Recovery

struct RecoveryFlowView: View {
    @Environment(AccountStore.self) private var account
    @Environment(BackupManager.self) private var backup
    @State private var phase: Phase = .checking
    @Environment(SyncManager.self) private var sync
    @State private var attempt = 0
    enum Phase { case checking, unreachable, create, restore(String, Date, Int), synced(SyncManager.Meta) }

    var body: some View {
        ZStack {
            AppBackground()
            switch phase {
            case .checking:
                VStack(spacing: 14) { ProgressView(); Text("Looking for your backup…").foregroundStyle(.secondary) }
            case .unreachable:
                VStack(spacing: 0) {
                    RetryView(symbol: "wifi.exclamationmark", title: "Couldn't reach the server",
                              message: "We need to check if your wallet is already synced before setting up this device. Check your connection and try again.") {
                        phase = .checking; attempt += 1
                    }
                    Button("Sign out") { account.signOut(); sync.leave() }.font(.footnote)   // trying again can't help if this sign-in no longer works
                }
            case .create:
                RecoveryCreateView()
            case .restore(let provider, let date, let count):
                RestoreFromBackupView(providerName: provider, date: date, count: count) { phase = .create }
            case .synced(let meta):
                RestoreFromSyncView(meta: meta) { phase = .create }
            }
        }
        .task(id: attempt) {
            guard let uid = account.session?.uid else { return }
            switch await sync.lookUpRemote(account: account) {
            case .found(let meta): phase = .synced(meta); return
            case .failed: phase = .unreachable; return   // don't offer a new code: there may be a synced wallet that uses another one
            case .none: break
            }
            if let (p, env) = await backup.findExisting(uid: uid) { phase = .restore(p.name, env.createdAt, env.itemCount) }
            else { phase = .create }
        }
    }
}

struct RecoveryCreateView: View {
    @Environment(AccountStore.self) private var account
    @State private var code = RecoveryCode.generate()
    @State private var saved = false
    @State private var verify = ""
    @State private var copied = false

    private var last4: String { String(RecoveryCode.normalize(code).suffix(4)) }
    private var verified: Bool { RecoveryCode.normalize(verify) == last4 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "key.horizontal.fill").font(.system(size: 40)).foregroundStyle(.yellow)
                Text("Save your recovery code").font(.title.bold())
                Text("Your backups are encrypted with this code. It's the only way to restore your cards on a new device — we can't reset it for you.")
                    .foregroundStyle(.secondary)
                Text(code.split(separator: "-").enumerated().map { i, group in group + (i == 2 ? "-\n" : i == 5 ? "" : "-") }.joined())   // broken between its groups
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.3)
                    .accessibilityLabel(code)
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
                    .glassEffect(.regular.tint(.yellow.opacity(0.12)), in: .rect(cornerRadius: 20))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("recoveryCode").accessibilityValue(code)
                HStack {
                    Button { UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: code]], options: [.expirationDate: Date().addingTimeInterval(120), .localOnly: true]); copied = true } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }.buttonStyle(.glass)
                    ShareLink(item: "Secure Card Wallet recovery code: \(code)") { Label("Save…", systemImage: "square.and.arrow.up") }.buttonStyle(.glass)
                }
                Text("Write it down or save it in a password manager. Don't share it with anyone.").font(.footnote).foregroundStyle(.secondary)
                Toggle("I've saved my recovery code somewhere safe", isOn: $saved).accessibilityIdentifier("savedToggle")
                if saved {
                    TextField("Type the last 4 characters to confirm", text: $verify)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .padding(14).appGlass(in: .rect(cornerRadius: 14))
                        .accessibilityIdentifier("verifyField")
                }
                Button { account.storeRecoveryCode(code, confirmed: true) } label: {
                    Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glassProminent).disabled(!(saved && verified))
                .accessibilityIdentifier("continueRecovery")
            }
            .padding(24).frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .onAppear { account.storeRecoveryCode(code, confirmed: false) }
    }
}

struct RestoreFromBackupView: View {
    @Environment(AccountStore.self) private var account
    @Environment(BackupManager.self) private var backup
    @Environment(VaultStore.self) private var store
    let providerName: String
    let date: Date
    let count: Int
    var startFresh: () -> Void
    @State private var code = ""
    @State private var error: String?
    @State private var confirmFresh = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "arrow.clockwise.icloud.fill").font(.system(size: 40)).foregroundStyle(.cyan)
                Text("Restore your wallet").font(.title.bold())
                Text("We found a backup in \(providerName) from \(date.formatted(date: .abbreviated, time: .shortened)) with \(count) items. Enter your recovery code to unlock it.")
                    .foregroundStyle(.secondary)
                TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $code)
                    .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(14).appGlass(in: .rect(cornerRadius: 14))
                    .accessibilityIdentifier("restoreCodeField")
                if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
                Button { Task { await restore() } } label: {
                    HStack { Spacer(); if backup.busy { ProgressView() } else { Text("Restore").font(.headline) }; Spacer() }.frame(minHeight: 44)
                }
                .buttonStyle(.glassProminent).disabled(!RecoveryCode.isValid(code) || backup.busy)
                Button("I lost my code — start fresh", role: .destructive) { confirmFresh = true }.font(.footnote)
            }
            .padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .confirmationDialog("Start with an empty wallet? Your old backup will be replaced the next time you back up.", isPresented: $confirmFresh, titleVisibility: .visible) {
            Button("Start fresh", role: .destructive) { startFresh() }
        }
    }

    @MainActor private func restore() async {
        guard let uid = account.session?.uid else { return }
        error = nil
        for p in backup.allProviders {
            do {
                _ = try await backup.restore(from: p, uid: uid, code: code, into: store)
                account.storeRecoveryCode(code, confirmed: true)
                return
            } catch BackupError.notFound { continue }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription; return }
        }
        error = BackupError.notFound.errorDescription
    }
}
