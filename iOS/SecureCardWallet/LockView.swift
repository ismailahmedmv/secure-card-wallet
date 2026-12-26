import SwiftUI

struct LockView: View {
    @Environment(LockManager.self) private var lock
    @AppStorage("bio") private var bio = true
    @State private var entry = ""
    @State private var firstEntry: String?
    @State private var message = ""
    @State private var settingUp = false

    private var title: String { settingUp ? (firstEntry == nil ? "Create a PIN" : "Confirm PIN") : "Enter PIN" }
    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "lock.shield.fill").font(.system(size: 42)).foregroundStyle(.tint).symbolEffect(.bounce, value: entry.count)
                .frame(width: 96, height: 96).appGlass(in: .circle)
            Text(title).font(.title2.bold()).foregroundStyle(.primary)
            Text(message.isEmpty ? (settingUp ? "Your PIN protects your encrypted vault" : " ") : message)
                .font(.footnote).foregroundStyle(.secondary).frame(height: 18)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(i < entry.count ? Color.primary : Color.primary.opacity(0.2)).frame(width: 14, height: 14)
                }
            }
            Spacer()
            GlassEffectContainer(spacing: 20) {
                VStack(spacing: 18) {
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 24) { ForEach(row, id: \.self) { key($0) } }
                    }
                    HStack(spacing: 24) {
                        if !settingUp && bio && lock.biometryAvailable && !LaunchArgs.uiTest {
                            Button { Task { await lock.unlockWithBiometrics() } } label: {
                                Image(systemName: lock.biometrySymbol).font(.title).frame(width: 76, height: 76).contentShape(Circle())
                            }.buttonStyle(.plain).foregroundStyle(.primary)
                        } else { Color.clear.frame(width: 76, height: 76) }
                        key("0")
                        Button { if !entry.isEmpty { entry.removeLast() } } label: {
                            Image(systemName: "delete.left").font(.title2).frame(width: 76, height: 76).contentShape(Circle())
                        }.buttonStyle(.plain).foregroundStyle(.primary).keyboardShortcut(.delete, modifiers: []).accessibilityIdentifier("key.delete")
                    }
                }
            }
            Spacer(minLength: 30)
        }
        .frame(maxWidth: .infinity)
        .background(AppBackground())
        .onAppear { settingUp = !lock.hasPIN }
        .task {
            if lock.hasPIN && bio && lock.biometryAvailable && !LaunchArgs.uiTest { await lock.unlockWithBiometrics() }
        }
    }

    private func key(_ d: String) -> some View {
        Button { tap(d) } label: {
            Text(d).font(.system(size: 30, weight: .medium, design: .rounded)).frame(width: 76, height: 76).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.primary)
        .appGlass(in: .circle, interactive: true)
        .keyboardShortcut(KeyEquivalent(Character(d)), modifiers: [])   // type the PIN on a Mac or iPad keyboard
        .accessibilityIdentifier("key.\(d)")
    }

    private func tap(_ d: String) {
        if !settingUp, lock.secondsLeft() > 0 { message = Self.waitMessage(lock.secondsLeft()); entry = ""; return }
        guard entry.count < 4 else { return }
        entry += d
        if entry.count == 4 { submit() }
    }

    static func waitMessage(_ seconds: Int) -> String {
        "Too many attempts. Try again in " + (seconds < 60 ? "\(seconds) s" : "\((seconds + 59) / 60) min") + "."
    }

    private func submit() {
        if settingUp {
            if let first = firstEntry {
                if first == entry { lock.setPIN(entry); lock.isUnlocked = true }
                else { message = "PINs didn't match. Try again."; firstEntry = nil }
            } else { firstEntry = entry; message = "Enter the same PIN again" }
        } else if lock.verify(entry) {
            lock.isUnlocked = true
        } else {
            let wait = lock.secondsLeft()
            message = wait > 0 ? Self.waitMessage(wait) : lock.failedAttempts >= 3 ? "Incorrect PIN (\(lock.failedAttempts) attempts)" : "Incorrect PIN"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        entry = ""
    }
}
