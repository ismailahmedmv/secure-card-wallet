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
                Segments(options: [("Bank cards", ItemKind.bankCard), ("Discount cards", .discountCard)], choice: $segment)
                SyncPausedNote()
                if list.isEmpty {
                    ContentUnavailableView { Label("No cards yet", systemImage: segment.symbol) } description: { Text("Everything you add is encrypted on this device.") } actions: {
                        Button { adding = segment } label: { Label("Add your first card", systemImage: "plus").font(.headline).frame(minHeight: 44) }
                            .buttonStyle(.primary).accessibilityIdentifier("addFirst")
                    }
                    .padding(.top, 60)
                }
                LazyVStack(spacing: 18) { ForEach(list) { item in
                    if split {
                        Button { selection = item.id } label: {
                            CardFace(item: item, inList: true)
                                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Ink.link, lineWidth: selection == item.id ? 3 : 0).padding(-4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == item.id ? .isSelected : [])
                        .accessibilityIdentifier("cardRow")
                    } else {
                        NavigationLink(value: item) { CardFace(item: item, inList: true) }.buttonStyle(.plain)
                    }
                } }
            }
            .padding()
            }
        }
        .background(AppBackground())
        .navigationTitle("My Cards")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search everything")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = segment } label: { Image(systemName: "plus") }.buttonStyle(.square)
                    .accessibilityIdentifier("addButton").accessibilityLabel("Add card")
                    .keyboardShortcut("n", modifiers: .command)
            }.sharedBackgroundVisibility(.hidden)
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
                Text(group.kind.title + "s").font(.subheadline.weight(.semibold)).foregroundStyle(.dim).padding(.top, 6).accessibilityAddTraits(.isHeader)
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
            .contentShape(.panel).appGlass(in: .panel)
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
                            .buttonStyle(.primary).accessibilityIdentifier("addFirst")
                    }
                }
            }
            .themedForm()
            .navigationTitle(kind == .password ? "Passwords" : "Notes")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search everything")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }.buttonStyle(.square).accessibilityIdentifier("addButton")
                        .accessibilityLabel(kind == .password ? "Add password" : "Add note").keyboardShortcut("n", modifiers: .command)
                }.sharedBackgroundVisibility(.hidden)
            }
    }
}

/// Detail column of the iPad/Mac split view: the selected item, or a hint to pick one.
struct SplitDetail: View {
    let itemID: UUID?
    let kind: ItemKind

    var body: some View {
        Group {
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
        .containerBackground(for: .navigationSplitView) { AppBackground() }   // behind both columns, or a white or black strip stays at the top of the screen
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
                Text(subtitle).font(.subheadline).foregroundStyle(.dim).lineLimit(1)
            }
        }.padding(.vertical, 4)
    }
    private var subtitle: String {
        switch item.kind {
        case .password: item.login.isEmpty ? item.website : item.login
        case .note: item.notes.components(separatedBy: .newlines).first ?? ""
        case .bankCard: listsShowFullNumbers ? CardLogic.formatted(item.number) : CardLogic.ending(item.number)
        case .discountCard: item.number
        }
    }
}

struct Field: Identifiable { let label: String; let value: String; let secret: Bool; var copy = true; var id: String { label } }

struct ItemDetailView: View {
    @Environment(LockManager.self) private var lock
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let itemID: UUID
    /// A password or a note.
    @State private var reveal = false
    /// The CVV and the PIN of a card, each on its own.
    @State private var shown: Set<String> = []
    @State private var turn = CardTurn()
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
        .onChange(of: lock.timesLeft) { reveal = false; shown = [] }
        .background(AppBackground())
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.subheadline.weight(.medium)).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Ink.popup, in: .bigButton).shadow(color: .black.opacity(0.18), radius: 10, y: 4).padding(.horizontal).padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder private func content(_ item: VaultItem) -> some View {
        let bank = item.kind == .bankCard
        ScrollView {
            VStack(spacing: 14) {
                Text(item.title).font(.title2.bold()).foregroundStyle(Ink.text).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)   // already large, and long words have to fit
                switch item.kind {
                case .bankCard:
                    TurningCard(item: item, turn: turn, showCode: shown.contains("CVV/CVC")).frame(maxWidth: 420)   // on an iPad or a Mac its text would be lost on a wider one
                    Button { turn.flip() } label: { Label(turn.turned ? "Show front" : "Show back", systemImage: "arrow.left.arrow.right") }
                        .buttonStyle(.small).accessibilityIdentifier("turnButton")
                case .discountCard:
                    CardFace(item: item).frame(maxWidth: 420)
                    if !item.number.isEmpty { BarcodeView(text: item.number).frame(height: 90).padding().background(.white, in: .panel) }
                case .password, .note:
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { secretButtons(item) }
                        VStack(alignment: .leading, spacing: 12) { secretButtons(item) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                let status = CardLogic.expiryStatus(item.expiry)
                if bank && (status == .soon || status == .expired) {
                    Label(status == .expired ? "This card has expired" : "This card expires soon", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.warning).frame(maxWidth: .infinity, alignment: .leading).padding(14).appGlass(in: .panel)
                }
                VStack(spacing: 0) {
                    Text("Information").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.link).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(Ink.soft).accessibilityAddTraits(.isHeader)
                    let all = fields(item)
                    ForEach(all) { f in
                        if f.id != all.first?.id { Rectangle().fill(Ink.hairline).frame(height: 1) }
                        let open = bank ? shown.contains(f.label) : reveal
                        FieldRow(field: f, open: open, onEye: bank && f.secret ? { shown.formSymmetricDifference([f.label]) } : nil) { copy(f.value, f.label) }
                    }
                }
                .clipShape(.panel).appGlass(in: .panel)
                // The question belongs to this button: SettingsExtras.swift says why.
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash").frame(maxWidth: .infinity) }
                    .buttonStyle(.panel)
                    .confirmationDialog("Delete \"\(item.title)\"?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { closing = item; store.delete(item); dismiss() }
                    }
            }
            .padding(.horizontal).padding(.bottom)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("View").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share").accessibilityIdentifier("shareButton")
                    Button { editing = true } label: { Image(systemName: "pencil") }.accessibilityLabel("Edit").accessibilityIdentifier("editButton")
                }.buttonStyle(.square)
            }.sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $editing) { ItemEditor(item: item) }
        .sheet(isPresented: $sharing) { ShareItemSheet(item: item) }
    }

    @ViewBuilder private func secretButtons(_ item: VaultItem) -> some View {
        Button { reveal.toggle() } label: { Label(reveal ? "Hide" : "Reveal", systemImage: reveal ? "eye.slash" : "eye") }
            .buttonStyle(.small).accessibilityIdentifier("revealButton")
        if item.kind == .password, let page = item.webAddress {
            Button { openURL(page) } label: { Label("Open website", systemImage: "safari") }.buttonStyle(.small).accessibilityIdentifier("openWebsite")
        }
    }

    private func fields(_ i: VaultItem) -> [Field] {
        let all: [Field]
        switch i.kind {
        case .bankCard: all = [Field(label: "Card name", value: i.title, secret: false, copy: false), Field(label: "Card number", value: CardLogic.formatted(i.number), secret: false),
                               Field(label: "Expiry date", value: i.expiry, secret: false), Field(label: "CVV/CVC", value: i.cvv, secret: true),
                               Field(label: "Cardholder", value: i.holder, secret: false), Field(label: "Account number", value: i.account, secret: false),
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
    let open: Bool
    /// Shows or hides this one value. Without it, one "Reveal" button does that for the whole screen.
    let onEye: (() -> Void)?
    let onCopy: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label).font(.caption).foregroundStyle(.dim)
                if field.secret && !open { Text(dots(field.value)).accessibilityLabel("Hidden") } else { Text(field.value).textSelection(.enabled) }
            }
            .font(.body.weight(.medium).monospacedDigit()).foregroundStyle(Ink.text).padding(.vertical, 9)
            Spacer(minLength: 8)
            if let onEye {
                Button(action: onEye) { Image(systemName: open ? "eye.slash" : "eye").frame(width: 44, height: 44) }.dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityLabel((open ? "Hide " : "Show ") + field.label)
            }
            if field.copy { Button(action: onCopy) { Image(systemName: "doc.on.doc").frame(width: 44, height: 44) }.dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityLabel("Copy \(field.label)") }
        }
        .buttonStyle(.borderless).tint(Ink.link)
        .padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 56)
    }
}

/// One line of a form: the label at the left and what is typed beside it, or below it with large text.
struct FormLine<Input: View>: View {
    let label: String
    let focus: FocusState<String?>.Binding
    /// For a field of several lines, which has no baseline to put the label on.
    let atTop: Bool
    @ViewBuilder let input: Input
    @Environment(\.dynamicTypeSize) private var textSize

    init(_ label: String, focus: FocusState<String?>.Binding, atTop: Bool = false, @ViewBuilder input: () -> Input) { self.label = label; self.focus = focus; self.atTop = atTop; self.input = input() }
    var body: some View {
        let line = textSize > .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: atTop ? .top : .firstTextBaseline, spacing: 8))
        line {
            Text(label).font(.subheadline).foregroundStyle(focus.wrappedValue == label ? Ink.link : Ink.secondary)
                .frame(width: textSize > .xxLarge ? nil : 124, alignment: .leading)
                .contentShape(Rectangle()).onTapGesture { focus.wrappedValue = label }.accessibilityHidden(true)
            input.focused(focus, equals: label).font(.body.weight(.medium)).accessibilityLabel(label)
        }
    }
}

struct ItemEditor: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var item: VaultItem
    @State private var showGenerator = false
    /// Save was tapped without a name.
    @State private var nameless = false
    /// The label of the line that is being typed in.
    @FocusState private var focus: String?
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
                        CardFace(item: item.normalized, preview: true).frame(maxWidth: 420).frame(maxWidth: .infinity).padding(.vertical, 6)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                ForEach(0..<Theme.gradients.count, id: \.self) { i in
                                    Button { withAnimation { item.colorIndex = i } } label: {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.gradient(i)).frame(width: 29, height: 29).padding(4)
                                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(item.colorIndex == i ? Ink.link : .clear, lineWidth: 2))
                                            .frame(width: 44, height: 44).contentShape(.rect)   // 44 to tap, 37 to look at
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("\(Theme.colorNames[i]) card")
                                    .accessibilityAddTraits(item.colorIndex == i ? .isSelected : [])
                                }
                            }
                        }
                    }.listRowBackground(Color.clear)
                    ScanControls(item: $item)
                }
                Section {
                    FormLine(nameField.label, focus: $focus) { TextField(nameField.label, text: $item.title, prompt: Text("Such as \(nameField.example)")).accessibilityIdentifier("field.title") }
                    if nameless && item.normalized.title.isEmpty {
                        Label("Fill in the \(nameField.label.lowercased()) to save", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.danger).accessibilityIdentifier("nameMissing")
                    }
                    switch item.kind {
                    case .bankCard:
                        FormLine("Card number", focus: $focus) { TextField("Card number", text: $item.number, prompt: Text("1234 5678 9012 3456")).keyboardType(.numberPad).accessibilityIdentifier("field.number") }
                        FormLine("Expiry (MM/YY)", focus: $focus) { TextField("Expiry (MM/YY)", text: $item.expiry, prompt: Text("MM/YY")).keyboardType(.numberPad).accessibilityIdentifier("field.expiry") }
                        FormLine("CVV/CVC", focus: $focus) { TextField("CVV/CVC", text: $item.cvv, prompt: Text("3 or 4 digits")).keyboardType(.numberPad).accessibilityIdentifier("field.cvv") }
                        FormLine("Cardholder", focus: $focus) { TextField("Cardholder", text: $item.holder, prompt: Text("Optional")).textInputAutocapitalization(.characters) }
                        // Not only digits: some banks have letters in it.
                        FormLine("Account number", focus: $focus) { TextField("Account number", text: $item.account, prompt: Text("Optional")).textInputAutocapitalization(.characters).autocorrectionDisabled().accessibilityIdentifier("field.account") }
                        FormLine("PIN", focus: $focus) { TextField("PIN", text: $item.pin, prompt: Text("Optional")).keyboardType(.numberPad) }
                    case .discountCard:
                        FormLine("Barcode number", focus: $focus) { TextField("Card / barcode number", text: $item.number, prompt: Text("On the card")).textInputAutocapitalization(.characters).accessibilityIdentifier("field.number") }
                        FormLine("Member name", focus: $focus) { TextField("Member name", text: $item.holder, prompt: Text("Optional")) }
                    case .password:
                        FormLine("Login / email", focus: $focus) { TextField("Login / email", text: $item.login, prompt: Text("Optional")).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress) }
                        HStack {
                            FormLine("Password", focus: $focus) {
                                Group {
                                    if showSecret { TextField("Password", text: $item.secret, prompt: Text("Optional")).monospaced() }
                                    else { SecureField("Password", text: $item.secret, prompt: Text("Optional")).textContentType(.password) }
                                }
                                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("field.secret")
                            }
                            Button { showSecret.toggle() } label: { Image(systemName: showSecret ? "eye.slash" : "eye").frame(minWidth: 32, minHeight: 36) }
                                .buttonStyle(.borderless).accessibilityIdentifier("showSecret").accessibilityLabel(showSecret ? "Hide password" : "Show password")
                            Button { showGenerator = true } label: { Image(systemName: "wand.and.stars").frame(minWidth: 32, minHeight: 36) }
                                .buttonStyle(.borderless).accessibilityIdentifier("generateButton").accessibilityLabel("Generate password")
                        }
                        if !item.secret.isEmpty { StrengthBar(password: item.secret) }
                        FormLine("Website", focus: $focus) { TextField("Website", text: $item.website, prompt: Text("Optional")).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    case .note:
                        EmptyView()
                    }
                    let notes = item.kind == .note ? "Note" : "Notes"
                    FormLine(notes, focus: $focus, atTop: true) { TextField(notes, text: $item.notes, prompt: Text(item.kind == .note ? "Write something private…" : "Optional"), axis: .vertical).lineLimit(item.kind == .note ? 5...12 : 1...12) }
                    Toggle("Favorite", isOn: $item.favorite)
                }.themedRow()
                if let validation {
                    Section { Label(validation, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.warning) }.themedRow()
                }
            }
            .themedForm()
            .navigationTitle(isNew ? "New \(item.kind.title)" : "Edit \(item.kind.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CancelItem { dismiss() }
                DoneItem(title: "Save", id: "saveButton") {
                    let done = item.normalized
                    guard !done.title.isEmpty else { nameless = true; focus = nameField.label; return }
                    store.upsert(done); dismiss()
                    ExpiryReminders.shared.offerAfterSaving(done)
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
                }.themedRow()
                Section("Options") {
                    HStack { Text("Length \(Int(length))").monospacedDigit().frame(minWidth: 100, alignment: .leading).fixedSize(); Slider(value: $length, in: 8...40, step: 1) }
                    Toggle("Uppercase (A-Z)", isOn: $upper)
                    Toggle("Digits (0-9)", isOn: $digits)
                    Toggle("Symbols (!@#)", isOn: $symbols)
                }.themedRow()
            }
            .themedForm()
            .onChange(of: length) { regen() }
            .onChange(of: upper) { regen() }
            .onChange(of: digits) { regen() }
            .onChange(of: symbols) { regen() }
            .navigationTitle("Generator").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CancelItem { dismiss() }
                ToolbarItem(placement: .confirmationAction) { Button { regen() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.square).accessibilityLabel("Regenerate") }.sharedBackgroundVisibility(.hidden)
                DoneItem(title: "Use", id: "usePassword") { onUse(password); dismiss() }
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
                    NavigationLink { ItemDetailView(itemID: item.id) } label: { CardFace(item: item, inList: true) }.buttonStyle(.plain)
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
        LabeledContent { Text("\(count)").foregroundStyle(count > 0 ? Ink.warning : Ink.secondary) } label: { TileLabel("Expiring / expired cards", systemImage: "calendar.badge.exclamationmark") }
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    HStack(spacing: 14) {
                        ShieldTile()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Secure Card Wallet").font(.headline)
                            Text("\(store.items.count) items · encrypted on this device").font(.subheadline).foregroundStyle(.dim)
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
                    NavigationLink { ThemePicker() } label: { LabeledContent { Text(ThemeSettings.shared.mode.title) } label: { TileLabel("Theme", systemImage: "paintbrush.fill") } }.accessibilityIdentifier("themeLink")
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
                    if remindersRefused { Text("Notifications are off for this app. Turn them on in your device's settings, then try again.").font(.footnote).foregroundStyle(.warning) }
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
                        .font(.footnote).foregroundStyle(.dim)
                }
                Section { Button(role: .destructive) { confirmErase = true } label: { TileLabel("Erase all data", systemImage: "trash", destructive: true) } }
                AccountSection()
                Section { Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))").font(.footnote).foregroundStyle(.dim) }
            }.themedRow() }
            .themedForm()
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
