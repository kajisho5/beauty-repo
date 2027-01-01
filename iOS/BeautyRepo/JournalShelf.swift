import SwiftUI

struct ShelfScreen: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @Environment(\.dismiss) private var dismiss
    let initialWishlist: Bool
    @State private var section: Int
    @State private var query = ""
    @State private var category = ""
    @State private var status = 0
    @State private var sort = 0
    @State private var add: BeautyProduct?
    private let statuses = ["すべて", "開封中", "未開封", "買い足し", "使用目安", "提供品"]

    init(initialWishlist: Bool = false) {
        self.initialWishlist = initialWishlist
        _section = State(initialValue: initialWishlist ? 1 : 0)
    }

    private var results: [BeautyProduct] {
        let filtered = store.data.products.filter { p in
            switch section {
            case 0: guard !p.wishlist && p.quantity > 0 else { return false }
            case 1: guard p.wishlist else { return false }
            case 2: guard p.favorite else { return false }
            default: guard !p.wishlist && p.quantity == 0 else { return false }
            }
            if !category.isEmpty && category != p.category { return false }
            if !query.journalTrimmed.isEmpty {
                let text = [p.name, p.brand, p.shade, p.category, p.barcode, p.memo].joined(separator: " ")
                guard text.localizedStandardContains(query.journalTrimmed) else { return false }
            }
            if section != 0 { return true }
            switch status {
            case 1: return p.opened != nil
            case 2: return p.stock.contains(where: { $0 == nil })
            case 3: return p.lowStock
            case 4: return p.expiring
            case 5: return p.gifted
            default: return true
            }
        }
        return filtered.sorted { a, b in
            switch sort {
            case 1: return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
            case 2: return (a.bestBefore ?? .distantFuture) < (b.bestBefore ?? .distantFuture)
            case 3: return a.price < b.price
            default: return a.createdAt > b.createdAt
            }
        }
    }

    private func newProduct() {
        var p = BeautyProduct()
        if section == 1 { p.wishlist = true; p.stock = [] }
        if section == 2 { p.favorite = true }
        if !category.isEmpty { p.category = category }
        add = p
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    JournalSearch(query: $query, placeholder: "商品名・色番・バーコード", scan: { flow.openScanner() })
                    Picker("表示リスト", selection: $section) {
                        Text("手持ち").tag(0)
                        Text("欲しい").tag(1)
                        Text("お気に入り").tag(2)
                        Text("使い切り").tag(3)
                    }
                    .pickerStyle(.segmented)
                    if section == 0 { statusFilter }
                    filters
                    gallery
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(JournalPalette.paper)
            .navigationTitle("持ちもの")
            .toolbar {
                if initialWishlist {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("閉じる") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { flow.openScanner() } label: { Image(systemName: "barcode.viewfinder") }
                        .accessibilityLabel("バーコード検索と履歴")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: newProduct) {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                    .accessibilityLabel("商品を追加")
                }
            }
            .navigationDestination(for: UUID.self) { id in JournalProductDetail(id: id) }
            .sheet(item: $add) { product in
                ProductEditor(product: product, onSave: { saved in
                    section = saved.wishlist ? 1 : (saved.quantity > 0 ? 0 : 3)
                    status = 0
                    category = ""
                    query = ""
                })
            }
        }
        .tint(JournalPalette.rose)
    }

    private var filters: some View {
        HStack {
            Menu {
                Picker("カテゴリー", selection: $category) {
                    Text("すべて").tag("")
                    ForEach(JournalPalette.categories, id: \.self) { Text($0).tag($0) }
                }
            } label: {
                Label(category.isEmpty ? "カテゴリー" : category, systemImage: "line.3.horizontal.decrease.circle")
            }
            Spacer()
            Menu {
                Picker("並び替え", selection: $sort) {
                    Text("新しい順").tag(0)
                    Text("商品名順").tag(1)
                    Text("使用目安が近い順").tag(2)
                    Text("価格が安い順").tag(3)
                }
            } label: {
                Label(["新しい順", "商品名順", "使用目安順", "価格順"][sort], systemImage: "arrow.up.arrow.down")
            }
        }
        .font(.subheadline.weight(.medium))
        .frame(minHeight: 34)
    }

    private var statusFilter: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(statuses.indices, id: \.self) { n in
                    Button { status = n } label: {
                        Text(statuses[n]).font(.subheadline.weight(.medium))
                            .foregroundStyle(status == n ? .white : JournalPalette.ink)
                            .padding(.vertical, 10).padding(.horizontal, 15)
                            .background(status == n ? JournalPalette.rose : JournalPalette.petal, in: Capsule())
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(status == n ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var gallery: some View {
        let values = results
        if values.isEmpty {
            let filtering = !query.isEmpty || !category.isEmpty || (section == 0 && status != 0)
            ContentUnavailableView {
                Label(filtering ? "見つかりませんでした" : ["最初のコスメを登録", "欲しいものをストック", "お気に入りはまだありません", "使い切ったらここに記録"][section],
                      systemImage: section == 2 ? "heart" : "bag")
            } description: {
                if !filtering {
                    Text(["商品の開封日や使った日の写真を、あとから確認できます。",
                          "気になった商品や色番を残しておきましょう。",
                          "写真のハートを押すとここに並びます。",
                          "在庫がゼロになった商品も使った記録から確認できます。"][section])
                }
            } actions: {
                if filtering {
                    Button("条件をリセット") { query = ""; category = ""; status = 0 }
                } else if section == 0 || section == 1 {
                    Button("商品を追加", action: newProduct).buttonStyle(.borderedProminent)
                } else {
                    Button("手持ちを開く") { section = 0 }
                }
            }
        } else {
            if section == 1 {
                let total = values.reduce(0) { $0 + $1.price }
                HStack {
                    Text("欲しいもの \(values.count) 点")
                    Spacer()
                    Text("¥\(total.formatted())").font(.headline)
                }
                .font(.subheadline)
                .padding(14)
                .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 14))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 136, maximum: 240), spacing: 14)],
                      alignment: .leading, spacing: 20) {
                ForEach(values) { p in
                    ZStack(alignment: .topTrailing) {
                        NavigationLink(value: p.id) { JournalProductTile(product: p) }
                            .buttonStyle(.plain)
                        Button {
                            guard let i = store.data.products.firstIndex(where: { $0.id == p.id }) else { return }
                            store.data.products[i].favorite.toggle()
                        } label: {
                            Image(systemName: p.favorite ? "heart.fill" : "heart").font(.subheadline.weight(.medium))
                                .frame(width: 32, height: 32).background(.white.opacity(0.94), in: Circle())
                                .frame(width: 48, height: 48)
                        }
                        .accessibilityLabel(p.favorite ? "お気に入りから外す" : "お気に入りに追加")
                        .accessibilityHint(p.displayName)
                    }
                }
            }
        }
    }
}

private struct JournalProductTile: View {
    let product: BeautyProduct
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            JournalPhoto(name: product.photo, color: product.color)
                .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 19))
                .padding(.bottom, 4)
            HStack {
                Text(product.brand.isEmpty ? product.category : product.brand).tracking(0.6).lineLimit(1)
                Spacer(minLength: 0)
                if product.wishlist {
                    if product.price > 0 { Text("¥\(product.price.formatted())") }
                } else { Text("\(product.quantity)点") }
            }
            .font(.caption).foregroundStyle(.secondary)
            Text(product.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            HStack(spacing: 5) {
                if let color = JournalPalette.color(product.color) {
                    Circle().fill(color).frame(width: 13, height: 13)
                }
                Text(product.shade.isEmpty ? product.category : product.shade)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if product.expiring, let date = product.bestBefore {
                JournalBadge(text: "使用目安 " + date.journalDate, warning: true)
            } else if product.lowStock {
                JournalBadge(text: "買い足し候補", warning: true)
            } else if product.gifted {
                JournalBadge(text: "提供品")
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(JournalPalette.ink)
    }
}

struct ProductEditor: View {
    @EnvironmentObject private var store: BeautyStore
    @State private var product: BeautyProduct
    @State private var pending: UIImage?
    @State private var busy = false
    private let original: BeautyProduct
    private let onSave: ((BeautyProduct) -> Void)?

    init(product: BeautyProduct = BeautyProduct(), image: UIImage? = nil, onSave: ((BeautyProduct) -> Void)? = nil) {
        _product = State(initialValue: product)
        _pending = State(initialValue: image)
        original = product
        self.onSave = onSave
    }

    private var exists: Bool { store.data.products.contains { $0.id == product.id } }
    private var ready: Bool {
        !product.name.journalTrimmed.isEmpty && !busy &&
            (product.color.isEmpty || JournalPalette.color(product.color) != nil)
    }

    var body: some View {
        JournalEditor(title: exists ? "商品を編集" : "商品を追加",
                      changed: original != product || pending != nil,
                      ready: ready, save: save, delete: exists ? remove : nil,
                      deleteNote: "使った日の記録とレポからもこの商品のリンクが外れます。") {
            Section {
                JournalPhotoField(name: $product.photo, pending: $pending, busy: $busy)
                TextField("商品名（必須）", text: $product.name)
                TextField("ブランド", text: $product.brand)
                TextField("色番・容量", text: $product.shade)
                Picker("カテゴリー", selection: $product.category) {
                    let options = JournalPalette.categories
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                    if !options.contains(product.category) { Text(product.category).tag(product.category) }
                }
                colorField
                HStack {
                    Text("価格")
                    Spacer()
                    TextField("未設定", text: integer($product.price, maxValue: 100_000_000))
                        .multilineTextAlignment(.trailing).keyboardType(.numberPad)
                    Text("円")
                }
                TextField("バーコード番号", text: $product.barcode)
                    .keyboardType(.numberPad).autocorrectionDisabled()
            }
            Section {
                Toggle("お気に入り", isOn: $product.favorite)
                Toggle("提供品", isOn: $product.gifted)
                Toggle("欲しいものリスト", isOn: $product.wishlist)
                    .onChange(of: product.wishlist) { _, flag in
                        if !flag && product.stock.isEmpty { product.stock = [nil] }
                    }
            }
            if !product.wishlist {
                stockSection
                limits
            }
            Section("メモ") {
                TextField("購入先・使用感・リピートしたい理由", text: $product.memo, axis: .vertical)
                    .lineLimit(2...12)
            }
        }
    }

    private func integer(_ binding: Binding<Int>, maxValue: Int) -> Binding<String> {
        Binding(get: { binding.wrappedValue == 0 ? "" : String(binding.wrappedValue) }, set: { raw in
            let digits = raw.precomposedStringWithCompatibilityMapping.filter(\.isNumber)
            binding.wrappedValue = min(Int(digits) ?? (digits.isEmpty ? 0 : maxValue), maxValue)
        })
    }

    @ViewBuilder private var colorField: some View {
        HStack {
            ColorPicker("登録色", selection: Binding(get: {
                JournalPalette.color(product.color) ?? JournalPalette.rose
            }, set: { selected in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                if UIColor(selected).getRed(&r, green: &g, blue: &b, alpha: &a) {
                    let bytes = [r, g, b].map { min(255, max(0, Int(($0 * 255).rounded()))) }
                    product.color = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
                }
            }), supportsOpacity: false)
            TextField("#RRGGBB", text: $product.color)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled().font(.subheadline.monospaced())
                .frame(width: 92)
            if !product.color.isEmpty {
                Button { product.color = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("登録色を解除").buttonStyle(.borderless)
            }
        }
        if !product.color.isEmpty && JournalPalette.color(product.color) == nil {
            Text("色は6桁の英数字で入力してください。例 #BD5067").font(.footnote).foregroundStyle(JournalPalette.rose)
        }
    }

    private var stockSection: some View {
        Section {
            HStack {
                Text("ストック").font(.headline)
                Spacer()
                Text("\(product.stock.count)点").font(.headline).monospacedDigit()
                Stepper("在庫数", value: Binding(
                    get: { product.stock.count },
                    set: { value in
                        if value > product.stock.count {
                            product.stock.append(nil)
                        } else if value < product.stock.count {
                            product.stock.removeLast()
                        }
                    }), in: 0...999)
                .labelsHidden().fixedSize()
            }
            ForEach(product.stock.indices, id: \.self) { index in
                HStack {
                    if product.stock[index] == nil {
                        Text("\(index + 1)点目・未開封")
                        Spacer()
                        Button("今日開封") {
                            guard product.stock.indices.contains(index) else { return }
                            product.stock[index] = Date()
                        }
                        .buttonStyle(.borderless)
                    } else {
                        JournalOptionalDate(label: "\(index + 1)点目", date: Binding(get: {
                            product.stock.indices.contains(index) ? product.stock[index] : nil
                        }, set: { value in
                            if product.stock.indices.contains(index) { product.stock[index] = value }
                        }), pastOnly: true)
                    }
                    Menu {
                        Button("使い切りにする", systemImage: "checkmark.circle") {
                            guard product.stock.indices.contains(index) else { return }
                            product.stock.remove(at: index)
                            product.finished += 1
                        }
                        Button("在庫から外す", systemImage: "minus.circle", role: .destructive) {
                            if product.stock.indices.contains(index) { product.stock.remove(at: index) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).frame(width: 34, height: 40)
                    }
                    .accessibilityLabel("\(index + 1)点目の操作")
                }
            }
            if product.finished > 0 { LabeledContent("使い切り", value: "\(product.finished)点") }
        } footer: {
            Text("開封日は日付をタップして変更できます。すべて使い切っても写真やレポは残ります。")
        }
    }

    private var limits: some View {
        Section {
            JournalOptionalDate(label: "使用期限", date: $product.expiry)
            Stepper(product.months == 0 ? "開封後の目安なし" : "開封後 \(product.months)か月",
                    value: $product.months, in: 0...120)
            Stepper(product.low == 0 ? "買い足し目安なし" : "残り \(product.low)点で買い足し",
                    value: $product.low, in: 0...99)
            if let end = product.bestBefore { LabeledContent("使用目安", value: end.journalDate) }
        } header: { Text("使い忘れを防ぐ") }
        footer: { Text("商品の表示を確認して設定してください。使用期限と開封後の目安のうち、早い日を表示します。") }
    }

    private func save() -> Bool {
        guard ready else { return false }
        var value = product
        value.name = value.name.journalTrimmed
        value.brand = value.brand.journalTrimmed
        value.shade = value.shade.journalTrimmed
        value.barcode = value.barcode.journalTrimmed
        if !value.color.isEmpty && !value.color.hasPrefix("#") { value.color = "#" + value.color }
        if value.wishlist && !exists { value.stock = [] }
        if let pending {
            guard let path = store.savePhoto(pending) else { return false }
            value.photo = path
        }
        var data = store.data
        if let index = data.products.firstIndex(where: { $0.id == value.id }) {
            data.products[index] = value
        } else {
            data.products.insert(value, at: 0)
        }
        guard store.commit(data, removeDetached: true) else {
            if pending != nil, let photo = value.photo { store.removePhoto(named: photo) }
            return false
        }
        onSave?(value)
        return true
    }

    private func remove() -> Bool {
        var data = store.data
        data.products.removeAll { $0.id == product.id }
        for i in data.reports.indices {
            data.reports[i].productIDs.removeAll { $0 == product.id }
        }
        for i in data.looks.indices {
            data.looks[i].productIDs.removeAll { $0 == product.id }
        }
        return store.commit(data, removeDetached: true)
    }
}

private struct JournalProductDetail: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: BeautyStore
    let id: UUID
    @State private var editor: BeautyProduct?
    @State private var report: BeautyReport?
    @State private var look: BeautyLook?

    private var current: BeautyProduct? { store.data.products.first { $0.id == id } }

    var body: some View {
        Group {
            if let item = current {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        JournalPhoto(name: item.photo, color: item.color)
                            .frame(maxWidth: .infinity).frame(height: 255)
                            .clipShape(RoundedRectangle(cornerRadius: 24))
                        heading(item)
                        if !item.wishlist { inventory(item) }
                        if !item.memo.isEmpty {
                            Text(item.memo).textSelection(.enabled).font(.subheadline).lineSpacing(4)
                        }
                        if !item.barcode.isEmpty, let url = google(item.barcode) {
                            Link(destination: url) {
                                Label("Googleで調べる ・ " + item.barcode, systemImage: "barcode.viewfinder")
                                    .font(.subheadline).lineLimit(2)
                            }
                        }
                        actions(item)
                        history
                    }.padding(20)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("編集") { editor = item }
                    }
                }
            } else { Color.clear.onAppear { dismiss() } }
        }
        .background(JournalPalette.paper)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor, onDismiss: { if current == nil { dismiss() } }) { value in
            ProductEditor(product: value)
        }
        .sheet(item: $report) { ReportEditor(report: $0) }
        .sheet(item: $look) { LookEditor(look: $0) }
    }

    private func google(_ code: String) -> URL? {
        var url = URLComponents(string: "https://www.google.com/search")
        url?.queryItems = [URLQueryItem(name: "q", value: code)]
        return url?.url
    }

    private func heading(_ item: BeautyProduct) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(item.brand.isEmpty ? item.category : item.brand).font(.subheadline).tracking(1.4)
                .foregroundStyle(.secondary)
            Text(item.name).font(.title2.weight(.semibold))
            HStack {
                if let color = JournalPalette.color(item.color) {
                    Circle().fill(color).frame(width: 20, height: 20)
                }
                if !item.shade.isEmpty { Text(item.shade).font(.subheadline) }
                Spacer()
                if item.gifted { JournalBadge(text: "提供品") }
                if item.price > 0 { Text("¥\(item.price.formatted())").font(.subheadline) }
            }
        }
    }

    private func inventory(_ item: BeautyProduct) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("ストック　\(item.quantity)点").font(.headline)
                Spacer()
                if item.lowStock { JournalBadge(text: "買い足し候補", warning: true) }
            }
            if let date = item.opened {
                LabeledContent("開封日", value: date.journalDate)
            } else if item.quantity > 0 {
                Text("未開封").foregroundStyle(.secondary)
            }
            if let date = item.bestBefore {
                LabeledContent("使用目安", value: date.journalDate)
                    .foregroundStyle(item.expiring ? JournalPalette.rose : JournalPalette.ink)
            }
            HStack {
                Button {
                    update { $0.stock.append(nil) }
                } label: {
                    Label("1点追加", systemImage: "plus")
                }.disabled(item.quantity >= 999)
                Spacer()
                if item.stock.contains(where: { $0 == nil }) {
                    Button("1点を今日開封") {
                        update { p in
                            if let i = p.stock.firstIndex(where: { $0 == nil }) { p.stock[i] = Date() }
                        }
                    }
                }
                Button("在庫を編集") { editor = item }
            }
        }
        .font(.subheadline)
        .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
    }

    private func update(_ operation: (inout BeautyProduct) -> Void) {
        var data = store.data
        guard let i = data.products.firstIndex(where: { $0.id == id }) else { return }
        operation(&data.products[i])
        store.commit(data)
    }

    @ViewBuilder private func actions(_ item: BeautyProduct) -> some View {
        if item.wishlist {
            Button {
                update { value in
                    value.wishlist = false
                    value.stock.append(nil)
                }
            } label: {
                Label("購入して手持ちに追加", systemImage: "bag.badge.plus").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            HStack(spacing: 10) {
                Button {
                    look = BeautyLook(productIDs: [id])
                } label: { Label("使用記録", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                Button {
                    report = BeautyReport(title: item.name, productIDs: [id], gifted: item.gifted)
                } label: { Label("レポを書く", systemImage: "square.and.pencil").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }.controlSize(.large).font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder private var history: some View {
        let looks = store.data.looks.filter { $0.productIDs.contains(id) }.sorted { $0.date > $1.date }
        let reports = store.data.reports.filter { $0.productIDs.contains(id) }.sorted { $0.date > $1.date }
        if !looks.isEmpty {
            Text("使った日の記録").font(.headline)
            ForEach(looks) { l in
                Button { look = l } label: {
                    historyRow(photo: l.photo, title: l.title.isEmpty ? l.kind : l.title, date: l.date)
                }.buttonStyle(.plain)
            }
        }
        if !reports.isEmpty {
            Text("レポ").font(.headline)
            ForEach(reports) { r in
                Button { report = r } label: {
                    historyRow(photo: r.photo, title: r.title, date: r.date)
                }.buttonStyle(.plain)
            }
        }
    }

    private func historyRow(photo: String?, title: String, date: Date) -> some View {
        HStack(spacing: 12) {
            JournalPhoto(name: photo, icon: "calendar")
                .frame(width: 62, height: 62).clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(date.journalDate).font(.caption).foregroundStyle(.secondary)
                Text(title).font(.subheadline.weight(.medium))
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
