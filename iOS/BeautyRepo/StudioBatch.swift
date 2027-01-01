import SwiftUI
import PhotosUI
import Photos

// A compact finish contains only the selected filter, sliders and active colors.
// Geometry (crop, face number, points, offsets) and photos are never serialized here.
enum StudioFinish {
    static func valid(_ s: StudioSettings) -> Bool {
        guard StudioPalette.filters.indices.contains(s.filter),
              s.skin.count == 12, s.shapes.count == 3, s.tuning.count == 8,
              s.makeup.count == StudioPalette.parts.count,
              (0...100).contains(s.amount), (0...100).contains(s.faceAmount),
              s.skin.allSatisfy({ (0...100).contains($0) }),
              s.shapes.allSatisfy({ (0...100).contains($0) }) else { return false }
        for (i, value) in s.tuning.enumerated() {
            guard (-100...100).contains(value), value >= 0 || i < 4 || i == 5 else { return false }
        }
        return s.makeup.allSatisfy { pigment in
            (0...0xFFFFFF).contains(pigment.rgb) && (0...100).contains(pigment.amount) &&
            (0...2).contains(pigment.finish) && (-100...100).contains(pigment.x) &&
            (-100...100).contains(pigment.y) && (-100...100).contains(pigment.size)
        }
    }

    static func encode(_ s: StudioSettings) -> String {
        guard valid(s) else { return "" }
        var bytes = [UInt8(s.filter), UInt8(s.amount.rounded()), UInt8(s.faceAmount.rounded())]
        bytes += s.tuning.map { UInt8(($0 + 100).rounded()) }
        bytes += s.skin.map { UInt8($0.rounded()) }
        bytes += s.shapes.map { UInt8($0.rounded()) }
        for (i, layer) in s.makeup.enumerated() where layer.amount > 0 {
            bytes += [UInt8(i), UInt8(layer.rgb >> 16), UInt8((layer.rgb >> 8) & 255),
                      UInt8(layer.rgb & 255), UInt8(layer.amount.rounded()), UInt8(layer.finish)]
        }
        return "BR2." + Data(bytes).base64EncodedString()
    }

    static func decode(_ text: String) -> StudioSettings? {
        guard text.utf8.count <= 256 else { return nil }
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.hasPrefix("BR2."), let data = Data(base64Encoded: String(code.dropFirst(4))),
              (26...86).contains(data.count), (data.count - 26).isMultiple(of: 6) else { return nil }
        let bytes = [UInt8](data)
        var s = StudioSettings()
        s.filter = Int(bytes[0])
        s.amount = Double(bytes[1])
        s.faceAmount = Double(bytes[2])
        s.tuning = bytes[3..<11].map { Double($0) - 100 }
        s.skin = bytes[11..<23].map { Double($0) }
        s.shapes = bytes[23..<26].map { Double($0) }
        var visited = Set<Int>()
        for offset in stride(from: 26, to: bytes.count, by: 6) {
            let i = Int(bytes[offset])
            guard s.makeup.indices.contains(i), visited.insert(i).inserted else { return nil }
            let rgb = Int(bytes[offset + 1]) * 65536 + Int(bytes[offset + 2]) * 256 + Int(bytes[offset + 3])
            s.makeup[i] = StudioPigment(rgb: rgb, amount: Double(bytes[offset + 4]), finish: Int(bytes[offset + 5]))
        }
        return valid(s) ? s : nil
    }

    static func saved(_ data: Data) -> StudioSettings? {
        guard !data.isEmpty, data.count <= 8192,
              let s = try? JSONDecoder().decode(StudioSettings.self, from: data), valid(s) else { return nil }
        // Also sanitize local recipes from earlier builds (which stored layer offsets).
        return decode(encode(s))
    }
}

struct StudioFinishSheet: View {
    let settings: StudioSettings
    let apply: (StudioSettings) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var copied = false

    private var codeInput: Binding<String> {
        Binding(get: { input }, set: { input = String($0.prefix(257)) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let code = StudioFinish.encode(settings)
                    Text(code).font(.footnote.monospaced()).textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = code
                        copied = true
                    } label: {
                        Label(copied ? "コピーしました" : "コードをコピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: code) { Label("仕上げを共有", systemImage: "square.and.arrow.up") }
                } header: { Text("今の仕上げ") } footer: {
                    Text("フィルター・調整・美肌・メイクの設定を共有できます。写真や顔の位置、切り抜きの情報は含みません。")
                }
                Section("受け取った仕上げ") {
                    TextField("BR2. で始まるコードを貼り付け", text: codeInput, axis: .vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).lineLimit(2...6)
                    if let result = StudioFinish.decode(input) {
                        Text(StudioRender.filterNames[result.filter] + "　メイク " +
                             String(result.makeup.filter { $0.amount > 0 }.count) + "パーツ")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("この写真に適用") { apply(result) }
                    } else if !input.isEmpty {
                        Text("コードが正しくありません。全文を貼り付けてください。").font(.footnote).foregroundStyle(Ink.rose)
                    }
                }
            }
            .navigationTitle("仕上げコード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

private struct BatchPhoto: Identifiable {
    let id: Int
    let url: URL
    let thumbnail: UIImage
    let missedFace: Bool
}

// Never retain full-size output across loop iterations. Share the temporary files
// directly and render each thumbnail from its already-encoded, metadata-free JPEG.
private actor BatchWorker {
    func render(_ item: PhotosPickerItem, index: Int, folder: URL, style: StudioSettings) async throws -> BatchPhoto {
        let photo = try await MediaTools.load(item)
        try Task.checkCancellation()
        let editor = StudioSession(image: photo)
        let faces = await editor.prepare()
        try Task.checkCancellation()
        guard let result = await editor.render(style, full: true) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let file = folder.appendingPathComponent(String(format: "BeautyRepo-%02d.jpg", index + 1))
        return try autoreleasepool {
            guard let jpeg = result.jpegData(compressionQuality: 0.94),
                  let thumb = MediaTools.decode(jpeg, maximum: 350) else { throw CocoaError(.fileWriteUnknown) }
            try jpeg.write(to: file, options: [.atomic, .completeFileProtection])
            return BatchPhoto(id: index, url: file, thumbnail: thumb, missedFace: style.hasPortrait && faces == 0)
        }
    }
}

struct StudioBatchSheet: View {
    let settings: StudioSettings
    @Environment(\.dismiss) private var dismiss
    @State private var selections: [PhotosPickerItem] = []
    @State private var results: [BatchPhoto] = []
    @State private var running: Task<Void, Never>?
    @State private var current = 0
    @State private var errorText = ""
    @State private var sharing = false
    @State private var saving = false
    @State private var saved = false
    @State private var folder: URL?

    private var busy: Bool { running != nil || saving }
    private var files: [URL] { results.map(\.url) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("同じ仕上げでそろえる").font(Ink.heading(20))
                    Text("選んだ2〜9枚にフィルター・調整・美肌・メイクを適用します。元の比率を保ち、顔の位置は写真ごとに検出します。複数人の場合は一番大きな顔が対象です。")
                        .font(.subheadline).foregroundStyle(Ink.subtle)
                    PhotosPicker(selection: $selections, maxSelectionCount: 9, selectionBehavior: .ordered, matching: .images) {
                        Label(selections.isEmpty ? "写真を選択" : "写真を選び直す（\(selections.count)枚）", systemImage: "photo.stack")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered).disabled(busy)
                    .onChange(of: selections) { _, _ in
                        clearResults()
                        errorText = ""
                    }
                    if running != nil {
                        ProgressView(value: Double(current), total: Double(max(1, selections.count))) {
                            Text("\(min(current + 1, selections.count)) / \(selections.count) 枚目を編集中")
                        }
                        Button("中止する", role: .cancel) { running?.cancel() }
                    } else if results.isEmpty {
                        Button {
                            process()
                        } label: {
                            Text("まとめて編集").frame(maxWidth: .infinity, minHeight: 36)
                        }.buttonStyle(.borderedProminent).disabled(selections.count < 2)
                    } else {
                        resultPanel
                    }
                    if !errorText.isEmpty { Text(errorText).font(.footnote).foregroundStyle(Ink.rose) }
                }.padding(20)
            }
            .navigationTitle("一括編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() }.disabled(busy) } }
        }
        .sheet(isPresented: $sharing) { NativeShare(items: files) }
        .interactiveDismissDisabled(busy)
        .onDisappear {
            if !sharing {
                running?.cancel()
                clearResults()
            }
        }
    }

    private var resultPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
                ForEach(results) { item in
                    Color(.systemGray6).aspectRatio(1, contentMode: .fit)
                        .overlay(Image(uiImage: item.thumbnail).resizable().scaledToFit())
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay(alignment: .bottomLeading) {
                            Text(String(item.id + 1)).font(.caption.bold()).foregroundStyle(.white)
                                .padding(6).background(.black.opacity(0.6), in: Circle()).padding(3)
                        }
                }
            }
            let skipped = results.filter(\.missedFace).map { String($0.id + 1) }
            if !skipped.isEmpty {
                Text(skipped.joined(separator: "、") + "枚目は顔を検出できなかったため、顔補正・メイクを省いています。")
                    .font(.footnote).foregroundStyle(Ink.subtle)
            }
            Button(action: save) {
                Label(saved ? "保存しました" : "\(results.count)枚を写真に保存",
                      systemImage: saved ? "checkmark" : "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.borderedProminent).disabled(saved || saving)
            Button { sharing = true } label: {
                Label("まとめて共有", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.bordered).disabled(saving)
        }
    }

    private func clearResults() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        results = []
        current = 0
        saved = false
    }

    private func process() {
        guard (2...9).contains(selections.count), let style = StudioFinish.decode(StudioFinish.encode(settings)) else { return }
        let picks = selections
        let output = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        clearResults()
        folder = output
        errorText = ""
        running = Task { @MainActor in
            defer { running = nil }
            do {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let worker = BatchWorker()
                var skipped = [String]()
                for (index, item) in picks.enumerated() {
                    try Task.checkCancellation()
                    do {
                        let result = try await worker.render(item, index: index, folder: output, style: style)
                        results.append(result)
                    } catch { skipped.append(String(index + 1)) }
                    try Task.checkCancellation()
                    current = index + 1
                }
                if !skipped.isEmpty {
                    errorText = skipped.joined(separator: "、") + "枚目は処理できませんでした。写真のダウンロード状況と空き容量をご確認ください。"
                }
            } catch {
                clearResults()
                if !Task.isCancelled { errorText = "編集用の一時ファイルを作れませんでした。" }
            }
        }
    }

    private func save() {
        saving = true
        let urls = files
        Task { @MainActor in
            defer { saving = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                errorText = "写真への追加が許可されていません。共有からファイルに保存できます。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for url in urls {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
                    }
                }
                saved = true
            } catch { errorText = "写真に保存できませんでした。空き容量をご確認ください。" }
        }
    }
}
