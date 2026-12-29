import SwiftUI

struct LockView: View {
    @Environment(LockManager.self) private var lock
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("bio") private var bio = true
    @State private var asked = false
    @State private var entry = ""
    @State private var firstEntry: String?
    @State private var message = ""
    @State private var settingUp = false
    /// How many digits a new PIN gets.
    @State private var chosen = 4
    @State private var forgot = false
    @State private var signingOut = false

    private var title: String { settingUp ? (firstEntry == nil ? "Create a PIN" : "Confirm PIN") : "Enter PIN" }
    private var length: Int { settingUp ? chosen : lock.pinLength }
    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]

    /// `small` is for short screens, where the keys matter more than the picture.
    private func pad(small: Bool) -> some View {
        VStack(spacing: small ? 12 : 24) {
            Spacer()
            if !small && !textSize.isAccessibilitySize {   // very large text needs the room
                Image(systemName: "lock.shield.fill").font(.system(size: 42)).foregroundStyle(.tint).symbolEffect(.bounce, value: entry.count)
                    .frame(width: 96, height: 96).appGlass(in: .circle).accessibilityHidden(true)
            }
            Text(title).font(.title2.bold()).foregroundStyle(.primary)
            Text(message.isEmpty ? (settingUp ? "Your PIN protects your encrypted vault" : " ") : message)
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 18).padding(.horizontal, 24)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            HStack(spacing: 18) {
                ForEach(0..<length, id: \.self) { i in
                    Circle().fill(i < entry.count ? Color.primary : Color.primary.opacity(0.2)).frame(width: 14, height: 14)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(entry.count) of \(length) digits entered")
            if !settingUp {
                Button { forgot = true } label: { Text(signingOut ? "Backing up…" : "Forgot PIN?").font(.callout.weight(.semibold)).frame(minHeight: 44) }
                    .buttonStyle(.borderless).disabled(signingOut).accessibilityIdentifier("forgotPIN")
            }
            if settingUp && firstEntry == nil {
                Button { chosen = chosen == 4 ? 6 : 4; entry = "" } label: { Text(chosen == 4 ? "Use 6 digits instead" : "Use 4 digits instead").font(.callout.weight(.semibold)).frame(minHeight: 44) }
                    .buttonStyle(.borderless).accessibilityIdentifier("pinLength")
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
            Spacer(minLength: small ? 8 : 30)
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) { pad(small: false); pad(small: true) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.keyboard)   // someone who was typing when the app locked: the keys stay in the middle
        .background(AppBackground())
        .signingOut(asking: $forgot, busy: $signingOut, title: "Forgot your PIN?", message: """
            To choose a new PIN, sign out and sign in again. You need your recovery code to get back in. Without it, your items can't be recovered.

            Signing out removes everything from this device. We try to back it up first and ask again if that doesn't work. Anything that hasn't synced or been backed up is lost.
            """)
        .onAppear { settingUp = !lock.hasPIN }
        .task(id: lock.failedAttempts) {   // counts the wait down, also when the app was closed meanwhile
            guard lock.hasPIN, lock.secondsLeft() > 0 else { return }
            while lock.secondsLeft() > 0 {
                message = Self.waitMessage(lock.secondsLeft())
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            message = ""
        }
        // Face ID can't ask in the background. So it asks once each time the app is in front again and locked.
        .onChange(of: phase, initial: true) {
            if phase == .background { asked = false }
            guard phase == .active, !asked else { return }
            asked = true
            if lock.hasPIN && bio && lock.biometryAvailable && !LaunchArgs.uiTest { Task { await lock.unlockWithBiometrics() } }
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
        let full = length
        guard entry.count < full else { return }
        entry += d
        if entry.count == full { submit() }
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

/// The steps of changing the PIN: the current one, a new one, and the new one again. The old PIN works until the new one is saved.
struct PINChange {
    enum Step { case current, new, confirm }
    private(set) var step = Step.current
    private(set) var message = ""
    private var first = ""

    var title: String {
        switch step { case .current: "Enter your current PIN"; case .new: "Enter a new PIN"; case .confirm: "Enter the new PIN again" }
    }

    /// Takes the PIN that was typed for this step. Returns true once the new PIN has been saved.
    /// `wait` is how many seconds are left after too many wrong tries.
    mutating func enter(_ pin: String, verify: (String) -> Bool, wait: () -> Int, save: (String) -> Void) -> Bool {
        message = ""
        switch step {
        case .current:
            if verify(pin) { step = .new } else { let left = wait(); message = left > 0 ? LockView.waitMessage(left) : "Incorrect PIN" }
        case .new: first = pin; step = .confirm
        case .confirm:
            if pin == first { save(pin); return true }
            message = "PINs didn't match. Try again."; step = .new
        }
        return false
    }

    /// The digits of what was typed, at most as many as the PIN has. The lock screen has only the keys 0 to 9.
    static func digits(_ typed: String, most: Int = 4) -> String { String(typed.filter { $0.isASCII && $0.isNumber }.prefix(most)) }
}

struct ChangePINSheet: View {
    @Environment(LockManager.self) private var lock
    @Environment(\.dismiss) private var dismiss
    @State private var change = PINChange()
    @State private var entry = ""
    @State private var chosen = 4
    @FocusState private var focused: Bool
    private var length: Int { change.step == .current ? lock.pinLength : chosen }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("\(length) digits", text: $entry).keyboardType(.asciiCapableNumberPad).focused($focused).accessibilityIdentifier("changePINField")
                } header: { Text(change.title) } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if !change.message.isEmpty { Text(change.message).foregroundStyle(.orange) }
                        if change.step == .new {
                            Button(chosen == 4 ? "Use 6 digits instead" : "Use 4 digits instead") { chosen = chosen == 4 ? 6 : 4; entry = "" }.font(.footnote.weight(.semibold)).accessibilityIdentifier("pinLength")
                        }
                        if change.step == .current { Text("Forgot it? Sign out, then sign in again to set a new one.") }
                    }
                }
            }
            .navigationTitle("Change PIN").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { focused = true; chosen = lock.pinLength }
            .onChange(of: entry) {
                let full = length, pin = PINChange.digits(entry, most: full)
                guard pin.count == full else { entry = pin; return }
                entry = ""
                if change.enter(pin, verify: { lock.verify($0) }, wait: { lock.secondsLeft() }, save: { lock.setPIN($0) }) { dismiss() }
            }
        }
    }
}
