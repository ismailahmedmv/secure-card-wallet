import SwiftUI
import GoogleSignIn

enum LaunchArgs {
    static let all = ProcessInfo.processInfo.arguments
    static var uiTest: Bool { all.contains("-uitest") }
    static func value(_ k: String) -> String? { all.firstIndex(of: k).flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil } }
}

@main
struct SecureCardWalletApp: App {
    @State private var store: VaultStore
    @State private var lock: LockManager
    @State private var account: AccountStore
    @State private var backup: BackupManager
    @State private var sync: SyncManager
    @State private var shares: ShareCenter
    @Environment(\.scenePhase) private var phase

    init() {
        CrashReporting.start()
        let ui = LaunchArgs.uiTest
        _store = State(initialValue: VaultStore(inMemory: ui, seed: ui && !LaunchArgs.all.contains("-empty")))
        _account = State(initialValue: ui ? AccountStore(mock: true, signedIn: !LaunchArgs.all.contains("-signedOut")) : AccountStore())
        var providers: [BackupProvider]? = nil
        if ui {
            if LaunchArgs.all.contains("-localBackup") {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scw-uitest-backup")
                if LaunchArgs.all.contains("-cleanBackup") { try? FileManager.default.removeItem(at: dir) }
                providers = [LocalBackupProvider(dir: dir)]
            } else { providers = [] }
        }
        _backup = State(initialValue: BackupManager(overrideProviders: providers))
        let sync = SyncManager(disabled: ui)
        _sync = State(initialValue: sync)
        _shares = State(initialValue: ShareCenter(disabled: ui))
        if !ui { GoogleAuth.configure(); Task { await RemoteSwitches.refresh(); sync.switchesRead() } }
        let l = LockManager()
        if LaunchArgs.all.contains("-resetPIN") { l.resetPIN() }
        if LaunchArgs.all.contains("-skipLock") { l.isUnlocked = true }
        _lock = State(initialValue: l)
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(store).environment(lock).environment(account).environment(backup).environment(sync).environment(shares)
                .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
        }
        .onChange(of: phase) { _, p in
            if p == .background && !LaunchArgs.all.contains("-skipLock") { lock.lock() }
        }
    }
}

struct RootView: View {
    @Environment(LockManager.self) private var lock
    @Environment(AccountStore.self) private var account
    @Environment(VaultStore.self) private var store
    @Environment(BackupManager.self) private var backup
    @Environment(SyncManager.self) private var sync
    @Environment(ShareCenter.self) private var shares
    @Environment(\.scenePhase) private var phase
    @AppStorage("hideOnSwitch") private var privacyBlur = true
    @Environment(\.colorScheme) private var systemScheme
    private var effectiveScheme: ColorScheme { ThemeSettings.shared.mode.scheme ?? systemScheme }

    var body: some View {
        ZStack {
            if store.unavailable {
                ZStack {
                    AppBackground()
                    RetryView(symbol: "lock.shield.fill", title: "Can't open your wallet",
                              message: "Nothing has been changed. Make sure your device is unlocked, then try again.") { retry() }
                }.transition(.opacity)
            }
            else if !account.isSignedIn { WelcomeView().transition(.opacity) }
            else if !account.recoveryReady { RecoveryFlowView().transition(.opacity) }
            else if lock.isUnlocked { MainTabs().transition(.opacity) } else { LockView().transition(.opacity) }
            if privacyBlur && phase == .background {
                AppBackground().overlay(Image(systemName: "lock.shield.fill").font(.system(size: 64)).foregroundStyle(.tint))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: lock.isUnlocked)
        .animation(.easeInOut(duration: 0.25), value: account.isSignedIn)
        .animation(.easeInOut(duration: 0.25), value: account.recoveryReady)
        .animation(.easeInOut(duration: 0.25), value: store.unavailable)
        .onChange(of: phase, initial: true) { retry() }
        .onChange(of: store.items) {
            backup.scheduleAutoBackup(store: store, account: account, sync: sync)
            sync.schedule(store: store, account: account)
        }
        // Sync is no longer paused: get the items now instead of at the next 5-minute check.
        .onChange(of: sync.paused) { if !sync.paused { sync.schedule(store: store, account: account, delay: 0) } }
        .task(id: "\(phase == .active)-\(account.recoveryReady)-\(account.session?.uid ?? "")") {
            // Pull changes from other devices when the app is opened, then every 5 minutes. Each sync reads every item,
            // and the free plan allows 50,000 reads a day for all users together.
            guard phase == .active, account.recoveryReady else { return }
            while !Task.isCancelled {
                await sync.syncNow(store: store, account: account)
                await shares.refresh(account: account)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .preferredColorScheme(ThemeSettings.shared.mode.scheme)
        .tint(ThemeSettings.shared.accent(effectiveScheme))
    }

    /// iOS can start the app while the device is locked. The wallet and the saved sign-in are then read again once the app is opened.
    private func retry() {
        guard store.unavailable else { return }
        store.retryLoad()
        if !store.unavailable { account.reload() }
    }
}

/// A short message with a "Try again" button.
struct RetryView: View {
    let symbol: String
    let title: String
    let message: String
    var retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.tint)
            Text(title).font(.title2.bold())
            Text(message).foregroundStyle(.secondary)
            Button { retry() } label: { Text("Try again").font(.headline).frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(.glassProminent).accessibilityIdentifier("tryAgain")
        }
        .multilineTextAlignment(.center).padding(28).frame(maxWidth: 520)
    }
}

struct MainTabs: View {
    @State private var tab = Int(LaunchArgs.value("-tab") ?? "0") ?? 0
    @Environment(LockManager.self) private var lock
    @AppStorage("bio") private var bio = true
    @AppStorage("bioAsked") private var bioAsked = false
    @State private var askBio = false
    var body: some View {
        TabView(selection: $tab) {
            Tab("Cards", systemImage: "creditcard.fill", value: 0) { CardsView() }
            Tab("Passwords", systemImage: "key.fill", value: 1) { ItemListView(kind: .password) }
            Tab("Notes", systemImage: "note.text", value: 2) { ItemListView(kind: .note) }
            Tab("Settings", systemImage: "gearshape.fill", value: 3) { SettingsView() }
        }
        // iPhone keeps the bottom tab bar. iPad and Mac get a sidebar the user can collapse into a top tab bar.
        .tabViewStyle(.sidebarAdaptable)
        .task { if !bioAsked && !LaunchArgs.uiTest && lock.biometryAvailable { askBio = true } }
        .alert("Sign in with \(lock.biometry.name)?", isPresented: $askBio) {
            Button("Enable") { bio = true; bioAsked = true }
            Button("Not now", role: .cancel) { bio = false; bioAsked = true }
        } message: { Text(lock.biometry == .touchID ? "Unlock Secure Card Wallet with your fingerprint instead of typing your PIN. You can change this in Settings." : "Unlock Secure Card Wallet with a glance instead of typing your PIN. You can change this in Settings.") }
    }
}
