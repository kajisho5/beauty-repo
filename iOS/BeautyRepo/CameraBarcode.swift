import SwiftUI
import PhotosUI
import CoreImage
import Vision

enum ProductJAN {
    static func normalized(_ raw: String) -> String {
        raw.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace && $0 != "-" }
    }

    static func valid(_ digits: String) -> Bool {
        guard [8, 12, 13, 14].contains(digits.utf8.count) else { return false }
        var total = 0
        for (index, byte) in digits.utf8.reversed().enumerated() {
            guard byte >= 48, byte <= 57 else { return false }
            total += Int(byte - 48) * (index.isMultiple(of: 2) ? 1 : 3)
        }
        return total > 0 && total.isMultiple(of: 10)
    }

    // Vision represents UPC-A as a leading-zero EAN-13.
    static func key(_ code: String) -> String {
        let digits = normalized(code)
        return digits.count == 12 ? "0" + digits : digits
    }

    static func read(_ image: CIImage) -> String? {
        let detect = VNDetectBarcodesRequest()
        detect.symbologies = [.ean8, .ean13, .itf14, .code128]
        do {
            try VNImageRequestHandler(ciImage: image, options: [:]).perform([detect])
        } catch { return nil }
        let sorted = (detect.results ?? []).sorted { lhs, rhs in
            let a = lhs.boundingBox, b = rhs.boundingBox
            return hypot(a.midX - 0.5, a.midY - 0.5) < hypot(b.midX - 0.5, b.midY - 0.5)
        }
        for observation in sorted {
            guard let payload = observation.payloadStringValue else { continue }
            let code = normalized(payload)
            if valid(code) { return code }
        }
        return nil
    }
}

struct BarcodeHistoryItem: Codable, Identifiable, Equatable {
    let code: String
    let date: Date
    let name: String

    var id: String { ProductJAN.key(code) + "|" + name.lowercased() }

    static var fileURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("BeautyRepo", isDirectory: true)
            .appendingPathComponent("barcode-history.json")
    }
}

@MainActor
private final class BarcodeLog: ObservableObject {
    @Published private(set) var items: [BarcodeHistoryItem] = []
    @Published private(set) var enabled = true
    @Published var error: String?
    private var file = BarcodeHistoryItem.fileURL
    private var off: URL { file.deletingLastPathComponent().appendingPathComponent("barcode-history-off") }
    private var readable = true

    func load(folder: URL) {
        // Keep the sample notebook's searches separate from personal history.
        file = folder.appendingPathComponent(BarcodeHistoryItem.fileURL.lastPathComponent)
        readable = true
        items = []
        enabled = !FileManager.default.fileExists(atPath: off.path)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let saved = try JSONDecoder().decode([BarcodeHistoryItem].self, from: Data(contentsOf: file))
            var seen = Set<String>()
            items = saved.sorted { $0.date > $1.date }.filter { seen.insert($0.id).inserted }
        } catch {
            readable = false
            self.error = "以前の検索履歴を読み込めませんでした。元の履歴を保護しているため、今回は保存できません。"
        }
    }

    private func ensureFolder() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func toggle(_ save: Bool) {
        guard enabled != save else { return }
        do {
            try ensureFolder()
            if save {
                if FileManager.default.fileExists(atPath: off.path) { try FileManager.default.removeItem(at: off) }
            } else {
                try Data().write(to: off, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            enabled = save
        } catch {
            self.error = "履歴の設定を変更できませんでした。"
        }
    }

    private func replace(_ values: [BarcodeHistoryItem]) {
        guard readable else { return }
        do {
            try ensureFolder()
            let encoded = try JSONEncoder().encode(values)
            try encoded.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            items = values
        } catch {
            self.error = "検索履歴を更新できませんでした。端末の空き容量をご確認ください。"
        }
    }

    func record(code: String, name: String) {
        guard enabled else { return }
        let value = BarcodeHistoryItem(code: code, date: Date(), name: name)
        replace([value] + Array(items.filter { $0.id != value.id }.prefix(199)))
    }

    func delete(_ item: BarcodeHistoryItem) { replace(items.filter { $0.id != item.id }) }
    func clear() { replace([]) }
}

private enum ScanTab: String, CaseIterable {
    case scanner = "スキャン", enter = "入力・検索", history = "検索履歴"
}

private enum ScanField: Hashable { case code, name, filter }

struct BarcodeScreen: View {
    let onProduct: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: BeautyStore
    @StateObject private var lens = LensController(scanner: true)
    @StateObject private var log = BarcodeLog()
    @State private var tab = ScanTab.scanner
    @State private var entry = ""
    @State private var keyword = ""
    @State private var query = ""
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var clearAll = false
    @State private var received = false
    @FocusState private var focus: ScanField?

    private var code: String { ProductJAN.normalized(entry) }
    private var validCode: Bool { ProductJAN.valid(code) }
    private var term: String { keyword.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var product: BeautyProduct? {
        guard validCode else { return nil }
        return store.data.products.first { ProductJAN.key($0.barcode) == ProductJAN.key(code) }
    }
    private var maySearch: Bool { (validCode || code.isEmpty) && (!code.isEmpty || !term.isEmpty) }
    private var filtered: [BarcodeHistoryItem] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return log.items.filter { item in
            value.isEmpty || item.code.localizedStandardContains(value) || item.name.localizedStandardContains(value)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                Picker("検索方法", selection: $tab) {
                    ForEach(ScanTab.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }
                .pickerStyle(.segmented).padding(.horizontal, 17).padding(.top, 6)
                .disabled(importing)
                if tab == .history {
                    history
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 17) {
                            if tab == .scanner { scanner }
                            else { form }
                            if importing { ProgressView("写真から読み取っています…").frame(maxWidth: .infinity) }
                        }
                        .padding(18)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .background(JournalPalette.paper)
            .navigationTitle("商品を調べる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { lens.stop(); dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("閉じる")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if tab != .history {
                        Button { tab = .history } label: { Image(systemName: "clock.arrow.circlepath") }
                            .disabled(importing).accessibilityLabel("検索履歴")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") { focus = nil }
                }
            }
        }
        .tint(JournalPalette.rose)
        .onAppear { log.load(folder: store.folder) }
        .onChange(of: phase, initial: true) { _, _ in syncCamera() }
        .onChange(of: tab) { _, _ in focus = nil; syncCamera() }
        .onChange(of: lens.code) { _, detected in
            if let detected, tab == .scanner { receive(detected) }
        }
        .onDisappear { lens.stop() }
        .task(id: selection) { if let selection { await load(selection) } }
        .alert("商品検索", isPresented: Binding(get: { log.error != nil }, set: { if !$0 { log.error = nil } })) {
            Button("閉じる", role: .cancel) { log.error = nil }
        } message: { Text(log.error ?? "") }
        .confirmationDialog("検索履歴をすべて削除しますか？", isPresented: $clearAll, titleVisibility: .visible) {
            Button("履歴をすべて削除", role: .destructive) { log.clear() }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("持ちものやブラウザの履歴は削除されません。") }
    }

    private func syncCamera() {
        if tab == .scanner, phase == .active, !importing { lens.start() }
        else { lens.stop() }
    }

    private func receive(_ value: String) {
        lens.stop()
        lens.code = nil
        entry = value
        keyword = ""
        received = true
        tab = .enter
    }

    private func load(_ item: PhotosPickerItem) async {
        importing = true
        lens.stop()
        var found: String?
        if let data = try? await item.loadTransferable(type: Data.self) {
            found = await Task.detached(priority: .userInitiated) {
                guard let image = LensImport.image(data) else { return nil as String? }
                return ProductJAN.read(CIImage(cgImage: image))
            }.value
        }
        guard !Task.isCancelled else { return }
        importing = false
        selection = nil
        if let found { receive(found) }
        else {
            log.error = "バーコードを読み取れませんでした。数字の部分まで鮮明に写った写真を選ぶか、番号を直接入力してください。"
            syncCamera()
        }
    }

    private func search() {
        guard maySearch else { return }
        focus = nil
        let digits = code, name = term
        var target = URLComponents()
        target.scheme = "https"
        target.host = "www.google.com"
        target.path = "/search"
        target.queryItems = [URLQueryItem(name: "q", value: [digits, name].filter { !$0.isEmpty }.joined(separator: " "))]
        guard let url = target.url else { return }
        openURL(url) { ok in
            if ok { log.record(code: digits, name: name) }
            else { log.error = "Google を開けませんでした。ブラウザの設定をご確認ください。" }
        }
    }

    private var scanner: some View {
        VStack(spacing: 18) {
            VStack(spacing: 7) {
                Text("バーコードを枠に合わせてください")
                    .font(.headline).multilineTextAlignment(.center)
                Text("タップでピントを合わせ、ピンチで拡大できます")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            ZStack {
                LensPreview(lens: lens, crop: .barcode)
                if lens.ready {
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(lensAccentForCode, lineWidth: 2).padding(13)
                        .allowsHitTesting(false)
                    Rectangle().fill(lensAccentForCode.opacity(0.8)).frame(height: 1)
                        .padding(.horizontal, 24).allowsHitTesting(false)
                }
            }
            .aspectRatio(LensCrop.barcode.ratio, contentMode: .fit)
            .background(Color.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 22))
            if lens.ready {
                HStack(spacing: 24) {
                    if lens.hasLight {
                        Button { lens.toggleLight() } label: {
                            Label(lens.isLit ? "消灯" : "ライト", systemImage: lens.isLit ? "flashlight.on.fill" : "flashlight.off.fill")
                        }.frame(minHeight: 44)
                    }
                    if lens.maxZoom >= 2 {
                        Button { lens.magnify(lens.zoom > 1 ? 1 : 2) } label: {
                            Label(lens.zoom > 1 ? "1 倍に戻す" : "2 倍に拡大", systemImage: "plus.magnifyingglass")
                        }.frame(minHeight: 44)
                    }
                }.font(.subheadline.weight(.medium))
            }
            VStack(spacing: 10) {
                photoButton
                Button { received = false; tab = .enter } label: {
                    Label("番号や商品名を入力", systemImage: "keyboard")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 16))
                }
            }.font(.subheadline.weight(.semibold))
            Text("カメラの映像や選んだ写真は端末内で読み取ります。Google 検索は内容を確認してから開けます。")
                .font(.footnote).foregroundStyle(.secondary).lineSpacing(4)
        }
    }

    private var lensAccentForCode: Color { Color(red: 1, green: 0.76, blue: 0.8) }

    private var photoButton: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label("写真から読み取る", systemImage: "photo.on.rectangle")
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay { RoundedRectangle(cornerRadius: 16).stroke(JournalPalette.rose.opacity(0.4)) }
        }.disabled(importing)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            if received && validCode {
                Label("バーコードを読み取りました", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(JournalPalette.rose).font(.subheadline.weight(.medium))
            }
            Text("バーコード番号").font(.subheadline.weight(.semibold))
            HStack {
                TextField("JAN / EAN / UPC", text: $entry)
                    .focused($focus, equals: .code).keyboardType(.numberPad)
                    .font(.title3.monospacedDigit())
                    .onChange(of: entry) { _, value in
                        if !ProductJAN.valid(ProductJAN.normalized(value)) { received = false }
                    }
                if !entry.isEmpty {
                    Button { entry = ""; received = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.accessibilityLabel("番号を消す")
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 56)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            Text(code.isEmpty ? "8・12・13・14 桁に対応。商品名だけでも検索できます。" :
                 validCode ? "桁数とチェックデジットを確認しました" : "桁数または番号をご確認ください")
                .font(.caption).foregroundStyle(code.isEmpty || validCode ? Color.secondary : Color.red)
            if let product {
                HStack {
                    JournalPhoto(name: product.photo, color: product.color)
                        .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.wishlist ? "欲しいものに登録済み" : "持ちものに登録済み").font(.caption).foregroundStyle(.secondary)
                        Text(product.displayName).font(.subheadline.weight(.medium))
                    }
                }
            }
            TextField("商品名・色番・ブランドなど（任意）", text: $keyword)
                .focused($focus, equals: .name).submitLabel(.search).onSubmit { search() }
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            Button { search() } label: {
                Label("Google で検索", systemImage: "arrow.up.right.square")
                    .foregroundStyle(.white).font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(JournalPalette.rose, in: RoundedRectangle(cornerRadius: 16))
            }.disabled(!maySearch).opacity(maySearch ? 1 : 0.45)
            Text("入力した検索語だけを Google に送ります。" + (log.enabled ? "端末に履歴を保存します。" : "アプリの履歴はオフです。"))
                .foregroundStyle(.secondary).font(.caption)
            if validCode {
                Button {
                    focus = nil
                    lens.stop()
                    onProduct(product?.barcode ?? code)
                } label: {
                    Label(product == nil ? "この番号で商品を登録" : "登録した商品を見る",
                          systemImage: product == nil ? "plus.circle" : "bag")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                        .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            photoButton
        }
    }

    private var history: some View {
        List {
            Section {
                TextField("番号や商品名で絞り込み", text: $query)
                    .focused($focus, equals: .filter)
                Toggle("履歴を保存", isOn: Binding(get: { log.enabled }, set: { log.toggle($0) }))
            } footer: {
                Text("直近の検索を最大200件保存します。履歴をオフにしても、保存済みの履歴は残ります。")
            }
            Section {
                if filtered.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "検索履歴はまだありません" : "一致する履歴がありません",
                                           systemImage: "clock.arrow.circlepath")
                } else {
                    ForEach(filtered) { item in
                        Button {
                            received = false
                            entry = item.code
                            keyword = item.name
                            tab = .enter
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    if !item.name.isEmpty { Text(item.name).lineLimit(2) }
                                    if !item.code.isEmpty { Text(item.code).monospacedDigit() }
                                    Text(item.date, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.foregroundStyle(.primary).contentShape(Rectangle())
                        }
                        .swipeActions {
                            Button("削除", role: .destructive) { log.delete(item) }
                        }
                    }
                }
            }
            if !log.items.isEmpty {
                Section {
                    Button("検索履歴をすべて削除", role: .destructive) { clearAll = true }
                } footer: {
                    Text("このアプリの履歴だけを削除します。Google やブラウザに残る履歴は各サービスで管理してください。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }
}
