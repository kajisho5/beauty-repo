import SwiftUI
import UniformTypeIdentifiers

private let archiveType = UTType(exportedAs: "com.seventhwell.BeautyRepo.backup", conformingTo: .data)

struct NotebookFile: FileDocument {
    static var readableContentTypes: [UTType] { [archiveType] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let value = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

enum NotebookArchive {
    private static let magic = Data("BRJ2".utf8)
    struct Info: Codable {
        let content: JournalData
        let photos: [String]
        let sizes: [Int]
    }
    static func read(_ url: URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size > 8, size <= 512 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count == size, data.starts(with:magic) || data.starts(with:Data("BRJ1".utf8)) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
    static func valid(_ name: String) -> Bool {
        name.utf8.count == 40 && name.hasSuffix(".jpg") && UUID(uuidString:String(name.dropLast(4))) != nil
    }
    static func encode(_ data: JournalData,folder: URL) async throws -> Data {
        let names = data.referencedPhotos.sorted()
        var images: [Data] = []
        var total = 0
        for name in names {
            guard valid(name) else { throw CocoaError(.fileReadCorruptFile) }
            let file = try Data(contentsOf:folder.appendingPathComponent(name),options:.mappedIfSafe)
            total += file.count
            guard total < 490 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            images.append(file)
        }
        let info = try JSONEncoder().encode(Info(content:data,photos:names,sizes:images.map(\.count)))
        guard info.count < 22 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        var result = magic
        withUnsafeBytes(of:UInt32(info.count).bigEndian) { result.append(contentsOf:$0) }
        result.append(info)
        for image in images { result.append(image) }
        return result
    }
    @MainActor static func unpack(_ bytes: Data, store: BeautyStore) throws -> JournalData {
        let bad = CocoaError(.fileReadCorruptFile)
        guard bytes.count > 8 else { throw bad }
        if bytes.starts(with:Data("BRJ1".utf8)) { return try LegacyBackup.decode(bytes,store:store) }
        guard bytes.starts(with:magic) else { throw bad }
        let size = bytes[4..<8].reduce(0) { $0 * 256 + Int($1) }
        var offset = 8 + size
        guard size <= 24 * 1024 * 1024, offset <= bytes.count else { throw bad }
        let info = try JSONDecoder().decode(Info.self,from:bytes.subdata(in:8..<offset))
        var data = info.content
        guard info.photos.count == info.sizes.count, info.photos.count == data.referencedPhotos.count,
              Set(info.photos) == data.referencedPhotos, info.photos.allSatisfy(valid),
              Set(data.products.map(\.id)).count == data.products.count,
              Set(data.reports.map(\.id)).count == data.reports.count,
              Set(data.looks.map(\.id)).count == data.looks.count,
              data.products.allSatisfy({ (0...1200).contains($0.months) && (0...1000000000).contains($0.price) }) else { throw bad }
        var renamed: [String:String] = [:]
        do {
            for (id, length) in zip(info.photos,info.sizes) {
                guard length > 0, length <= bytes.count - offset else { throw bad }
                let chunk = bytes.subdata(in:offset..<(offset+length))
                guard chunk.starts(with:[0xff,0xd8,0xff]), MediaTools.decode(chunk, maximum:24) != nil else { throw bad }
                let newName = UUID().uuidString+".jpg"
                try chunk.write(to:store.folder.appendingPathComponent(newName),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                renamed[id] = newName
                offset += length
            }
            guard offset == bytes.count else { throw bad }
            for i in data.products.indices { if let old = data.products[i].photo { data.products[i].photo = renamed[old] } }
            for i in data.reports.indices { if let old = data.reports[i].photo { data.reports[i].photo = renamed[old] } }
            for i in data.looks.indices { if let old = data.looks[i].photo { data.looks[i].photo = renamed[old] } }
            return data
        } catch {
            for key in renamed.values { store.removePhoto(named:key) }
            throw error
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @AppStorage("beauty.demo") private var demo = false
    @AppStorage("beauty.tint") private var tint = 0
    @State private var showImport = false
    @State private var showExport = false
    @State private var document: NotebookFile?
    @State private var candidate: Data?
    @State private var confirm = false
    @State private var busy = false
    @State private var result = ""
    @State private var showResult = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("Compact").resizable().frame(width:64,height:64).clipShape(RoundedRectangle(cornerRadius:17))
                        VStack(alignment:.leading,spacing: 6) {
                            Text(demo ? "サンプル入りノート" : "マイノート").font(.headline)
                            Text("記録 \(store.data.looks.count)件　コスメ \(store.data.products.count)点").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Button(demo ? "マイノートに戻る" : "サンプル入りノートへ") {
                        flow.route = nil
                        flow.page = .today
                        demo.toggle()
                    }
                } footer: { Text("自分のノートとサンプルは別々に保存されます。") }
                Section("マイコスメ") {
                    Button { flow.route = .wish } label: { Label("ウィッシュリスト",systemImage:"heart") }
                    Button { flow.openScanner() } label: { Label("バーコード検索・検索履歴",systemImage:"barcode.viewfinder") }
                    Button { flow.route = .due } label: { Label("期限とストック",systemImage:"calendar.badge.clock") }
                }
                if !demo { DeadlineToggle() }
                Section("アクセントカラー") {
                    HStack {
                        ForEach(Ink.accents.indices, id:\.self) { i in
                            Button { tint = i } label: {
                                Circle().fill(Ink.accents[i]).frame(width:32,height:32)
                                    .overlay { if tint == i { Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                                    .frame(maxWidth:.infinity,minHeight:42)
                            }.accessibilityLabel(Ink.names[i]).buttonStyle(.plain)
                        }
                    }
                    Text(Ink.names.indices.contains(tint) ? Ink.names[tint] : Ink.names[0]).font(.caption)
                }
                Section {
                    Button { backup() } label: { Label("ファイルに保存",systemImage:"square.and.arrow.up") }
                    Button { showImport = true } label: { Label("バックアップを読み込む",systemImage:"arrow.down.doc") }
                    if busy { ProgressView() }
                } header: { Text("バックアップ") }
                footer: {
                    Text("コスメ・写真・記録・レポが対象です。検索履歴は含みません。ファイルは暗号化されません。旧版の .beautyrepo も読み込めます。")
                }
                Section("このアプリについて") {
                    NavigationLink("プライバシーとデータ") { PrivacyPage() }
                    LabeledContent("バージョン",value: version)
                }
            }
            .disabled(busy)
            .navigationTitle("マイページ").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { CloseFlow().disabled(busy) } }
        }
        .fileImporter(isPresented:$showImport,allowedContentTypes:[archiveType,.data]) { choice in
            guard case let .success(url) = choice else { return }
            busy = true
            Task {
                defer { busy = false }
                do { candidate = try await NotebookArchive.read(url); confirm = true }
                catch { notify("バックアップを開けません。形式とサイズ（最大512MB）を確認してください。") }
            }
        }
        .fileExporter(isPresented:$showExport,document:document,contentType:archiveType,defaultFilename:"BeautyRepo-"+BRDate.text(Date(),"yyyyMMdd")) { answer in
            document = nil
            switch answer { case .success: notify("バックアップを保存しました。"); case .failure: notify("保存できませんでした。") }
        }
        .confirmationDialog("記録の読み込み",isPresented:$confirm,titleVisibility:.visible) {
            Button("現在のノートに追加") { restore(replace:false) }
            Button("現在のノートを置き換える",role:.destructive) { restore(replace:true) }
            Button("キャンセル",role:.cancel) { candidate = nil }
        } message: { Text("追加した場合、同じIDの記録は現在の内容を残します。旧版のファイルは読み込むたびに新しい記録として追加されます。") }
        .alert("バックアップ",isPresented:$showResult) { Button("閉じる") {} } message: { Text(result) }
    }
    private var version: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "") + " (" + (info?["CFBundleVersion"] as? String ?? "") + ")"
    }
    private func notify(_ value: String) { result = value; showResult = true }
    private func backup() {
        busy = true
        Task {
            defer { busy = false }
            do {
                document = try await NotebookFile(bytes: NotebookArchive.encode(store.data,folder:store.folder))
                showExport = true
            } catch { notify("保存できません。写真の枚数や空き容量を確認してください。") }
        }
    }
    private func restore(replace: Bool) {
        guard let bytes = candidate else { return }
        candidate = nil; busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let input = try NotebookArchive.unpack(bytes,store:store)
                var next = store.data
                if replace { next = input }
                else {
                    let existing = Set(next.products.map(\.id))
                    let reports = Set(next.reports.map(\.id))
                    let looks = Set(next.looks.map(\.id))
                    next.products += input.products.filter { !existing.contains($0.id) }
                    next.reports += input.reports.filter { !reports.contains($0.id) }
                    next.looks += input.looks.filter { !looks.contains($0.id) }
                }
                let ok = store.commit(next,removeDetached:replace)
                for photo in input.referencedPhotos.subtracting(store.data.referencedPhotos) { store.removePhoto(named:photo) }
                if ok { notify("読み込み完了。コスメ \(next.products.count)点、記録 \(next.looks.count)件、レポ \(next.reports.count)件。") }
            } catch { notify("読み込めませんでした。元の記録は変更していません。") }
        }
    }
}

struct PrivacyPage: View {
    var body: some View {
        List {
            Section("写真とメイク") {
                Text("顔の位置は端末内で解析し、メイクや補正の位置合わせに利用します。本人の特定には使いません。画像や顔の特徴を開発者のサーバーへ送ることはありません。")
                Text("カメラは撮影やバーコード読取時にだけ使います。アプリは独自のシャッター音を鳴らしません。端末や地域による動作の違いがあります。")
            }
            Section("保存と削除") {
                Text("記録は端末内のこのアプリに保存されます。各編集画面で削除できます。アプリ削除前にはファイルにバックアップしてください。端末の設定によりシステムのバックアップに含まれることがあります。")
            }
            Section("検索と共有") {
                Text("Googleで検索すると検索語がブラウザとGoogleに渡ります。アプリの履歴を削除してもブラウザの履歴には影響しません。共有や保存を実行すると選んだデータが共有先に渡ります。")
            }
            Section("レポの文章調整") {
                Text("対応機種ではApple Intelligenceが端末上で文章を整えます。内容や提供表記、期限をご自身で確認してから投稿してください。")
            }
        }.navigationTitle("プライバシー")
    }
}
