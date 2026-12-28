import SwiftUI
import UniformTypeIdentifiers

struct CardsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var segment: ItemKind = LaunchArgs.value("-segment") == "discount" ? .discountCard : .bankCard
    @State private var adding: ItemKind?
    @State private var query = ""
    @State private var path: [VaultItem] = []
    @State private var selection: UUID?

    private var list: [VaultItem] {
        store.items(of: segment)
    }

    var body: some View {
        Group {
            if sizeClass == .regular {
                // iPad and Mac: cards on the left, the selected card's details on the right.
                NavigationSplitView {
                    cardList(split: true).navigationSplitViewColumnWidth(min: 340, ideal: 400, max: 480)
                } detail: {
                    NavigationStack { SplitDetail(itemID: selection, kind: segment) }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $path) {
                    cardList(split: false).navigationDestination(for: VaultItem.self) { ItemDetailView(itemID: $0.id) }
                }
            }
        }
        .onChange(of: segment) { selection = nil }
        .onChange(of: store.items) { if let s = selection, !store.items.contains(where: { $0.id == s }) { selection = nil } }
        .onAppear {
            guard LaunchArgs.all.contains("-openFirst"), let f = store.items(of: segment).first else { return }
            if sizeClass == .regular { if selection == nil { selection = f.id } } else if path.isEmpty { path = [f] }
        }
    }

    private func cardList(split: Bool) -> some View {
        ScrollView {
            if searching(query) { found(split: split) } else {
            VStack(spacing: 18) {
                Picker("Type", selection: $segment) {
                    Text("Bank cards").tag(ItemKind.bankCard)
                    Text("Discount cards").tag(ItemKind.discountCard)
                }.pickerStyle(.segmented)
                SyncPausedNote()
                if list.isEmpty {
                    ContentUnavailableView { Label("No cards yet", systemImage: segment.symbol) } description: { Text("Everything you add is encrypted on this device.") } actions: {
                        Button { adding = segment } label: { Label("Add your first card", systemImage: "plus").font(.headline).frame(minHeight: 44) }
                            .buttonStyle(.glassProminent).accessibilityIdentifier("addFirst")
                    }
                    .padding(.top, 60)
                }
                LazyVStack(spacing: 18) { ForEach(list) { item in
                    if split {
                        Button { selection = item.id } label: {
                            CardFace(item: item)
                                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.accentColor, lineWidth: selection == item.id ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                        .accessibilityIdentifier("cardRow")
                    } else {
                        NavigationLink(value: item) { CardFace(item: item) }.buttonStyle(.plain)
                    }
                } }
            }
            .padding()
            }
        }
        .background(AppBackground())
        .navigationTitle("My Cards")
        .searchable(text: $query, prompt: "Search everything")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = segment } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("addButton").accessibilityLabel("Add card")
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
        .sheet(item: $adding) { kind in ItemEditor(item: VaultItem(kind: kind, colorIndex: Int.random(in: 0..<Theme.gradients.count))) }
    }

    /// Everything that matches, whichever tab it lives in.
    @ViewBuilder private func found(split: Bool) -> some View {
        let groups = store.search(query)
        LazyVStack(alignment: .leading, spacing: 10) {
            SyncPausedNote()
            if groups.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 60) }
            ForEach(groups, id: \.kind) { group in
                Text(group.kind.title + "s").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 6).accessibilityAddTraits(.isHeader)
                ForEach(group.items) { item in
                    if split {
                        Button { selection = item.id } label: { resultRow(item) }.buttonStyle(.plain).accessibilityAddTraits(selection == item.id ? .isSelected : [])
                    } else {
                        NavigationLink(value: item) { resultRow(item) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
    }
    private func resultRow(_ item: VaultItem) -> some View {
        ItemRow(item: item).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
            .contentShape(.rect(cornerRadius: 18)).appGlass(in: .rect(cornerRadius: 18))
    }
}

/// Spaces alone don't search.
private func searching(_ query: String) -> Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

struct ItemListView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    let kind: ItemKind
    @State private var query = ""
    @State private var adding = false
    @State private var selection: UUID?
    /// Swiped away. The deletion also reaches the other devices, so it asks first, like the detail screen does.
    @State private var deleting: VaultItem?

    private var list: [VaultItem] {
        store.items(of: kind)
    }

    var body: some View {
        Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    List(selection: $selection) {
                        SyncPausedNote(inList: true)
                        if searching(query) {
                            ForEach(store.search(query), id: \.kind) { group in
                                Section(group.kind.title + "s") { ForEach(group.items) { item in ItemRow(item: item).tag(item.id).themedRow() } }
                            }
                        } else {
                            ForEach(list) { item in ItemRow(item: item).tag(item.id).themedRow() }
                                .onDelete(perform: delete)
                        }
                    }
                    .modifier(ListChrome(kind: kind, isEmpty: searching(query) ? store.search(query).isEmpty : list.isEmpty, query: $query, adding: $adding))
                    .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
                } detail: {
                    NavigationStack { SplitDetail(itemID: selection, kind: kind) }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack {
                    List {
                        SyncPausedNote(inList: true)
                        if searching(query) {
                            ForEach(store.search(query), id: \.kind) { group in
                                Section(group.kind.title + "s") { ForEach(group.items) { item in NavigationLink(value: item) { ItemRow(item: item) }.themedRow() } }
                            }
                        } else {
                            ForEach(list) { item in
                                NavigationLink(value: item) { ItemRow(item: item) }.themedRow()
                            }
                            .onDelete(perform: delete)
                        }
                    }
                    .modifier(ListChrome(kind: kind, isEmpty: searching(query) ? store.search(query).isEmpty : list.isEmpty, query: $query, adding: $adding))
                    .navigationDestination(for: VaultItem.self) { ItemDetailView(itemID: $0.id) }
                }
            }
        }
        .onChange(of: store.items) { if let s = selection, !store.items.contains(where: { $0.id == s }) { selection = nil } }
        .confirmationDialog("Delete \"\(deleting?.title ?? "")\"?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete", role: .destructive) { store.delete(item) }
        }
        .sheet(isPresented: $adding) { ItemEditor(item: VaultItem(kind: kind, colorIndex: Int.random(in: 0..<Theme.gradients.count))) }
    }

    private func delete(_ idx: IndexSet) { deleting = idx.first.map { list[$0] } }
}

/// Shared look for the password and note lists, in both the phone stack and the iPad/Mac split view.
private struct ListChrome: ViewModifier {
    let kind: ItemKind
    let isEmpty: Bool
    @Binding var query: String
    @Binding var adding: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if isEmpty && searching(query) {
                    ContentUnavailableView.search(text: query)
                } else if isEmpty {
                    ContentUnavailableView { Label(kind == .password ? "No passwords" : "No notes", systemImage: kind.symbol) } description: { Text("Everything you add is encrypted on this device.") } actions: {
                        Button { adding = true } label: { Label(kind == .password ? "Add your first password" : "Add your first note", systemImage: "plus").font(.headline).frame(minHeight: 44) }
                            .buttonStyle(.glassProminent).accessibilityIdentifier("addFirst")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(kind == .password ? "Passwords" : "Notes")
            .searchable(text: $query, prompt: "Search everything")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }.accessibilityIdentifier("addButton")
                        .keyboardShortcut("n", modifiers: .command)
                }
            }
    }
}

/// Detail column of the iPad/Mac split view: the selected item, or a hint to pick one.
struct SplitDetail: View {
    let itemID: UUID?
    let kind: ItemKind

    var body: some View {
        if let itemID {
            ItemDetailView(itemID: itemID).id(itemID)
        } else {
            ContentUnavailableView("Nothing selected", systemImage: kind.symbol,
                                   description: Text("Choose an item from the list to see its details."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppBackground())
                .accessibilityIdentifier("splitPlaceholder")
        }
    }
}

struct ItemRow: View {
    let item: VaultItem
    var body: some View {
        HStack(spacing: 14) {
            Text(String(item.title.prefix(1)).uppercased()).font(.headline).foregroundStyle(.white)
                .frame(width: 42, height: 42).background(Theme.gradient(item.colorIndex), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }.padding(.vertical, 4)
    }
    private var subtitle: String {
        switch item.kind {
        case .password: item.login.isEmpty ? item.website : item.login
        case .note: item.notes.components(separatedBy: .newlines).first ?? ""
        case .bankCard: CardLogic.ending(item.number)
        case .discountCard: item.number
        }
    }
}

struct Field: Identifiable { let label: String; let value: String; let secret: Bool; var id: String { label } }

struct ItemDetailView: View {
    @Environment(LockManager.self) private var lock
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let itemID: UUID
    @State private var flipped = false
    @State private var reveal = false
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var toast: String?
    @State private var hideToast: Task<Void, Never>?
    @State private var sharing = false
    /// Deleted on this screen: it stays visible until the screen has closed.
    @State private var closing: VaultItem?

    var body: some View {
        Group {
            if let item = store.items.first(where: { $0.id == itemID }) ?? closing {
                content(item)
            } else {
                ContentUnavailableView("Item deleted", systemImage: "trash")
            }
        }
        .onChange(of: lock.timesLeft) { reveal = false }
        .background(AppBackground())
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.subheadline.weight(.medium)).padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect().padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder private func content(_ item: VaultItem) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                if item.kind == .bankCard || item.kind == .discountCard {
                    CardFace(item: item, flipped: flipped, reveal: reveal)
                        .onTapGesture { if item.kind == .bankCard { withAnimation(Animation.cardFlip) { flipped.toggle() } } }   // only bank cards have a CVV on the back
                    if item.kind == .bankCard {   // a discount card hides nothing
                        GlassEffectContainer {
                            HStack(spacing: 12) {
                                Button { withAnimation(Animation.cardFlip) { flipped.toggle() } } label: { Label("Flip", systemImage: "arrow.left.arrow.right") }
                                    .buttonStyle(.glass)
                                Button { reveal.toggle() } label: { Label(reveal ? "Hide" : "Reveal", systemImage: reveal ? "eye.slash" : "eye") }
                                    .buttonStyle(.glass).accessibilityIdentifier("revealButton")
                            }
                        }
                    }
                    if item.kind == .discountCard && !item.number.isEmpty {
                        BarcodeView(text: item.number).frame(height: 90).padding().background(.white, in: .rect(cornerRadius: 16))
                    }
                } else {
                    IconTile(symbol: item.kind.symbol, color: TileLabel.color(for: item.kind.symbol), size: 80)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { secretButtons(item) }
                        VStack(spacing: 12) { secretButtons(item) }
                    }
                }
                let status = CardLogic.expiryStatus(item.expiry)
                if item.kind == .bankCard && (status == .soon || status == .expired) {
                    Label(status == .expired ? "This card has expired" : "This card expires soon", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                        .padding().glassEffect(.regular.tint(.orange.opacity(0.15)), in: .rect(cornerRadius: 18))
                }
                VStack(spacing: 0) {
                    ForEach(fields(item)) { f in
                        FieldRow(field: f, reveal: reveal) { copy(f.value, f.label) }
                        if f.id != fields(item).last?.id { Divider().opacity(0.3) }
                    }
                }
                .padding(.horizontal, 18)
                .appGlass(in: .rect(cornerRadius: 22))
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass).tint(.red).padding(.top, 8)
            }
            .padding()
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share").accessibilityIdentifier("shareButton") }
            ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) { ItemEditor(item: item) }
        .sheet(isPresented: $sharing) { ShareItemSheet(item: item) }
        .confirmationDialog("Delete \"\(item.title)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { closing = item; store.delete(item); dismiss() }
        }
    }

    @ViewBuilder private func secretButtons(_ item: VaultItem) -> some View {
        Button { reveal.toggle() } label: { Label(reveal ? "Hide" : "Reveal", systemImage: reveal ? "eye.slash" : "eye") }
            .buttonStyle(.glass).accessibilityIdentifier("revealButton")
        if item.kind == .password, let page = item.webAddress {
            Button { openURL(page) } label: { Label("Open website", systemImage: "safari") }.buttonStyle(.glass).accessibilityIdentifier("openWebsite")
        }
    }

    private func fields(_ i: VaultItem) -> [Field] {
        let all: [Field]
        switch i.kind {
        case .bankCard: all = [Field(label: "Card number", value: CardLogic.formatted(i.number), secret: true), Field(label: "Cardholder", value: i.holder, secret: false),
                               Field(label: "Expiry", value: i.expiry, secret: false), Field(label: "CVV/CVC", value: i.cvv, secret: true),
                               Field(label: "PIN", value: i.pin, secret: true), Field(label: "Notes", value: i.notes, secret: false)]
        case .discountCard: all = [Field(label: "Card number", value: i.number, secret: false), Field(label: "Member", value: i.holder, secret: false), Field(label: "Notes", value: i.notes, secret: false)]
        case .password: all = [Field(label: "Login", value: i.login, secret: false), Field(label: "Password", value: i.secret, secret: true),
                               Field(label: "Website", value: i.website, secret: false), Field(label: "Notes", value: i.notes, secret: false)]
        case .note: all = [Field(label: "Note", value: i.notes, secret: true)]
        }
        return all.filter { !$0.value.isEmpty }
    }

    private func copy(_ value: String, _ label: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: value]], options: [.expirationDate: Date().addingTimeInterval(60), .localOnly: true])
        withAnimation { toast = "\(label) copied · clears in 60s" }
        hideToast?.cancel()   // a second copy shows its message for the full time
        hideToast = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { withAnimation { toast = nil } } }
    }
}

struct FieldRow: View {
    let field: Field
    let reveal: Bool
    let onCopy: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(field.label).font(.caption).foregroundStyle(.secondary)
                Text(field.secret && !reveal ? String(repeating: "•", count: min(max(field.value.count, 4), 16)) : field.value)
                    .font(.body.monospaced()).textSelection(.enabled)
            }
            Spacer()
            Button(action: onCopy) { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).accessibilityLabel("Copy \(field.label)")
        }
        .padding(.vertical, 12)
    }
}

struct ItemEditor: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var item: VaultItem
    @State private var showGenerator = false
    /// Save was tapped without a name.
    @State private var nameless = false
    @FocusState private var naming: Bool
    /// UI tests get a plain text field: a SecureField loses typed characters on the simulator and can't be read back.
    @State private var showSecret = LaunchArgs.uiTest

    private var nameField: (label: String, example: String) {
        switch item.kind {
        case .bankCard: ("Card name", "Everyday Visa")
        case .discountCard: ("Card name", "Coffee Club")
        case .password: ("Service name", "GitHub")
        case .note: ("Title", "Home Wi-Fi")
        }
    }

    private var isNew: Bool { !store.items.contains { $0.id == item.id } }
    private var validation: String? {
        guard item.kind == .bankCard else { return nil }
        let n = item.normalized
        if !n.number.isEmpty && !CardLogic.luhnValid(n.number) { return "Card number looks invalid (checksum failed)" }
        if CardLogic.expiryStatus(n.expiry) == .expired { return "This card has already expired" }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if item.kind == .bankCard || item.kind == .discountCard {
                    Section {
                        CardFace(item: item.normalized, reveal: true).padding(.vertical, 6)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(0..<Theme.gradients.count, id: \.self) { i in
                                    Button { withAnimation { item.colorIndex = i } } label: {
                                        Circle().fill(Theme.gradient(i)).frame(width: 34, height: 34)
                                            .overlay(Circle().stroke(.primary, lineWidth: item.colorIndex == i ? 3 : 0))
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("\(Theme.colorNames[i]) card")
                                    .accessibilityAddTraits(item.colorIndex == i ? .isSelected : [])
                                }
                            }.padding(4)
                        }
                    }.listRowBackground(Color.clear)
                    ScanControls(item: $item)
                }
                Section("Details") {
                    TextField(nameField.label, text: $item.title, prompt: Text("\(nameField.label), such as \(nameField.example)")).focused($naming).accessibilityIdentifier("field.title")
                    if nameless && item.normalized.title.isEmpty {
                        Label("Fill in the \(nameField.label.lowercased()) to save", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("nameMissing")
                    }
                    switch item.kind {
                    case .bankCard:
                        TextField("Card number", text: $item.number, prompt: Text("1234 5678 9012 3456"))
                            .keyboardType(.numberPad).accessibilityIdentifier("field.number")
                        TextField("Cardholder", text: $item.holder).textInputAutocapitalization(.characters)
                        TextField("Expiry (MM/YY)", text: $item.expiry)
                            .keyboardType(.numberPad).accessibilityIdentifier("field.expiry")
                        TextField("CVV/CVC", text: $item.cvv).keyboardType(.numberPad)
                        TextField("PIN", text: $item.pin).keyboardType(.numberPad)
                    case .discountCard:
                        TextField("Card / barcode number", text: $item.number).textInputAutocapitalization(.characters).accessibilityIdentifier("field.number")
                        TextField("Member name", text: $item.holder)
                    case .password:
                        TextField("Login / email", text: $item.login).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
                        HStack {
                            Group {
                                if showSecret { TextField("Password", text: $item.secret).font(.body.monospaced()) }
                                else { SecureField("Password", text: $item.secret).textContentType(.password) }
                            }
                            .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("field.secret")
                            Button { showSecret.toggle() } label: { Image(systemName: showSecret ? "eye.slash" : "eye") }
                                .buttonStyle(.borderless).accessibilityIdentifier("showSecret").accessibilityLabel(showSecret ? "Hide password" : "Show password")
                            Button { showGenerator = true } label: { Image(systemName: "wand.and.stars") }
                                .buttonStyle(.borderless).accessibilityIdentifier("generateButton").accessibilityLabel("Generate password")
                        }
                        if !item.secret.isEmpty { StrengthBar(password: item.secret) }
                        TextField("Website", text: $item.website).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    case .note:
                        EmptyView()
                    }
                }
                Section(item.kind == .note ? "Note" : "Notes") {
                    TextField(item.kind == .note ? "Write something private…" : "Optional", text: $item.notes, axis: .vertical).lineLimit(3...12)
                }
                if let validation {
                    Section { Label(validation, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
                Section { Toggle("Favorite", isOn: $item.favorite) }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(isNew ? "New \(item.kind.title)" : "Edit \(item.kind.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let done = item.normalized
                        guard !done.title.isEmpty else { nameless = true; naming = true; return }
                        store.upsert(done); dismiss()
                        ExpiryReminders.shared.offerAfterSaving(done)
                    }
                        .accessibilityIdentifier("saveButton")
                }
            }
            .sheet(isPresented: $showGenerator) {
                GeneratorView { item.secret = $0 }.presentationDetents([.medium, .large])
            }
        }
    }

    static func formatExpiry(_ v: String) -> String {
        let d = String(CardLogic.digits(v).prefix(4))
        return d.count > 2 ? String(d.prefix(2)) + "/" + String(d.dropFirst(2)) : d
    }
}

struct GeneratorView: View {
    var onUse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var length = 16.0
    @State private var upper = true
    @State private var digits = true
    @State private var symbols = true
    @State private var password = PasswordGenerator.generate()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(password).font(.title3.monospaced()).textSelection(.enabled).accessibilityIdentifier("generatedPassword")
                    StrengthBar(password: password)
                }
                Section("Options") {
                    HStack { Text("Length \(Int(length))").monospacedDigit().frame(minWidth: 100, alignment: .leading).fixedSize(); Slider(value: $length, in: 8...40, step: 1) }
                    Toggle("Uppercase (A-Z)", isOn: $upper)
                    Toggle("Digits (0-9)", isOn: $digits)
                    Toggle("Symbols (!@#)", isOn: $symbols)
                }
            }
            .onChange(of: length) { regen() }
            .onChange(of: upper) { regen() }
            .onChange(of: digits) { regen() }
            .onChange(of: symbols) { regen() }
            .navigationTitle("Password Generator").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .principal) { Button { regen() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Regenerate") }
                ToolbarItem(placement: .confirmationAction) { Button("Use") { onUse(password); dismiss() }.accessibilityIdentifier("usePassword") }
            }
        }
    }
    private func regen() { password = PasswordGenerator.generate(length: Int(length), uppercase: upper, digits: digits, symbols: symbols) }
}

/// The cards behind the count in Settings.
struct ExpiringView: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                ForEach(store.expiring) { item in
                    NavigationLink { ItemDetailView(itemID: item.id) } label: { CardFace(item: item) }.buttonStyle(.plain)
                }
            }
            .padding().frame(maxWidth: 480).frame(maxWidth: .infinity)
        }
        .overlay { if store.expiring.isEmpty { ContentUnavailableView("Nothing expires soon", systemImage: "calendar", description: Text("Cards show up here two months before they expire.")) } }
        .background(AppBackground())
        .navigationTitle("Expiring cards").navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(LockManager.self) private var lock
    @AppStorage("bio") private var bio = true
    @AppStorage("hideOnSwitch") private var privacyBlur = true
    @State private var crashReports = CrashReporting.userEnabled
    @State private var confirmErase = false
    @State private var confirmPIN = false
    @State private var remindersRefused = false
    @Environment(AccountStore.self) private var account
    private var reminders: ExpiryReminders { ExpiryReminders.shared }

    private func expiringRow(_ count: Int) -> some View {
        LabeledContent { Text("\(count)").foregroundStyle(count > 0 ? .orange : .secondary) } label: { TileLabel("Expiring / expired cards", systemImage: "calendar.badge.exclamationmark") }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        IconTile(symbol: "lock.shield.fill", color: Color(hex: 0x0A64FF), size: 58)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Secure Card Wallet").font(.headline)
                            Text("\(store.items.count) items · encrypted on this device").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Security") {
                    if lock.biometryAvailable {
                        Toggle(isOn: $bio) { TileLabel("Sign in with \(lock.biometry.name)", systemImage: lock.biometrySymbol) }
                    }
                    Toggle(isOn: $privacyBlur) { TileLabel("Hide in App Switcher", systemImage: "eye.slash") }
                    Button { confirmPIN = true } label: { TileLabel("Change PIN", systemImage: "circle.grid.3x3.fill") }
                    Button { lock.lock() } label: { TileLabel("Lock now", systemImage: "lock.fill") }.accessibilityIdentifier("lockNow")
                }
                BackupSection()
                Section("Appearance") {
                    NavigationLink { ThemePicker() } label: { LabeledContent { Text(ThemeSettings.shared.style.title) } label: { TileLabel("Theme", systemImage: "paintbrush.fill") } }.accessibilityIdentifier("themeLink")
                    // Alternate icons aren't supported when the app runs on a Mac.
                    if UIApplication.shared.supportsAlternateIcons {
                        NavigationLink { AppIconPicker() } label: { TileLabel("App Icon", systemImage: "app.badge.fill") }.accessibilityIdentifier("appIconLink")
                    }
                }
                Section("Vault") {
                    ForEach(ItemKind.allCases) { k in LabeledContent { Text("\(store.items(of: k).count)") } label: { TileLabel(k.title + "s", systemImage: k.symbol) } }
                    let soon = store.expiring.count
                    if soon > 0 {
                        NavigationLink { ExpiringView() } label: { expiringRow(soon) }.accessibilityIdentifier("expiringLink")
                    } else { expiringRow(soon) }
                    Toggle(isOn: Binding(get: { reminders.on }, set: { on in Task { remindersRefused = await !reminders.turn(on, items: store.items) } })) { TileLabel("Remind me before a card expires", systemImage: "bell.fill") }
                        .accessibilityIdentifier("toggle.reminders")
                    if remindersRefused { Text("Notifications are off for this app. Turn them on in your device's settings, then try again.").font(.footnote).foregroundStyle(.orange) }
                }
                SharingSection()
                SyncSection()
                SignInMethodsSection().disabled(account.deleting)
                Section(footer: Text("Only the crash type, where in the code it happened, the app version and the device model. Never your cards, passwords, notes, email or screen.")) {
                    Toggle(isOn: $crashReports) { TileLabel("Send crash reports", systemImage: "ladybug.fill") }
                        .accessibilityIdentifier("toggle.crashReports")
                        .onChange(of: crashReports) { _, on in CrashReporting.userEnabled = on }
                }
                Section("About security") {
                    Text("Everything is encrypted on this device with AES-256-GCM. The key lives in the Keychain (this device only) and your PIN is salted and hashed. Backups are encrypted with your recovery code before they leave the device, so nobody else — including us — can read them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section { Button(role: .destructive) { confirmErase = true } label: { TileLabel("Erase all data", systemImage: "trash") } }
                AccountSection()
                Section { Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))").font(.footnote).foregroundStyle(.secondary) }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Settings")
            .confirmationDialog("Erase every card, password and note? They're also removed from your other devices and your encrypted backup. This can't be undone.", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) { store.deleteAll() }
            }
            .sheet(isPresented: $confirmPIN) { ChangePINSheet().presentationDetents([.medium]) }
        }
    }
}

extension VaultItem {
    /// Canonical form applied on save: grouped card number, MM/YY expiry, trimmed title.
    var normalized: VaultItem {
        var c = self
        c.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .bankCard {
            c.number = CardLogic.formatted(String(CardLogic.digits(number).prefix(19)))
            c.expiry = ItemEditor.formatExpiry(expiry)
            c.cvv = String(CardLogic.digits(cvv).prefix(4))
        }
        return c
    }
}
