import SwiftUI
import PhotosUI
import ImageIO

enum MediaTools {
    static func decode(_ bytes: Data, maximum: Int = 3000) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(bytes as CFData,nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maximum]
        guard let bitmap = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: bitmap)
    }
    static func load(_ item: PhotosPickerItem, maximum: Int = 3000) async throws -> UIImage {
        guard let bytes = try await item.loadTransferable(type: Data.self), let image = decode(bytes, maximum: maximum) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }
    static func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return UIGraphicsImageRenderer(size: size,format: f)
    }
    static func fill(_ image: UIImage, in rect: CGRect, zoom: CGFloat = 1, offset: CGPoint = .zero) {
        let size = image.size
        guard size.width > 0, size.height > 0, let c = UIGraphicsGetCurrentContext() else { return }
        let ratio = max(rect.width / size.width, rect.height / size.height) * zoom
        let x = (size.width * ratio - rect.width) / 2, y = (size.height * ratio - rect.height) / 2
        c.saveGState(); c.clip(to: rect)
        image.draw(in: CGRect(x: rect.minX - x + offset.x * x, y: rect.minY - y + offset.y * y, width: size.width * ratio, height: size.height * ratio))
        c.restoreGState()
    }
}

struct NativeShare: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController,context: Context) {}
}

struct AddView: View {
    @EnvironmentObject private var flow: AppFlow
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack(spacing: 12) {
                        PhotoAction(title:"カメラ",icon:"camera",image:DemoArt.photos[0]) { flow.route = .camera }
                        PhotoAction(title:"色を比べる",icon:"eyedropper",image:DemoArt.photos[1]) { flow.route = .swatch }
                    }
                    Group {
                        action("今日の記録","使ったコスメと写真をまとめる","book.pages") { flow.newLook() }
                        action("写真・メイク編集","フィルター、美肌、メイク試着","slider.horizontal.3") { flow.route = .choose }
                        action("コラージュ","2枚・4枚・9枚で並べる","square.grid.3x3") { flow.route = .collage }
                        action("動画を編集","フィルターと切り取り","video") { flow.route = .movie }
                        action("持ちものに追加","開封日や残りの数を記録","bag.badge.plus") { flow.route = .product(BeautyProduct()) }
                        action("バーコード検索","Googleで調べる・履歴を見る","barcode.viewfinder") { flow.openScanner() }
                        action("レポを書く","提供品やレビューの下書き","square.and.pencil") { flow.route = .report(BeautyReport()) }
                    }
                }.padding()
            }
            .navigationTitle("新しく作る").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { CloseFlow() } }
        }
    }
    private func action(_ title: String, _ detail: String, _ icon: String, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).frame(width:48,height:48).background(Ink.powder,in:Circle())
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.headline).foregroundStyle(Ink.primary)
                    Text(detail).font(.caption).foregroundStyle(Ink.subtle)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption)
            }.contentShape(Rectangle())
        }
    }
}

struct AlbumView: View {
    @EnvironmentObject private var store: BeautyStore
    @EnvironmentObject private var flow: AppFlow
    @State private var query = ""
    @State private var favorites = false
    private var filtered: [BeautyLook] {
        store.data.looks.filter { look in
            guard !favorites || look.favorite else { return false }
            let names = store.data.products(for: look.productIDs).map { $0.brand + $0.displayName }.joined()
            return query.isEmpty || (look.title + look.memo + look.kind + names + BRDate.text(look.date)).localizedCaseInsensitiveContains(query)
        }.sorted { $0.date > $1.date }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing: 18) {
                    HStack {
                        Button { flow.route = .choose } label: { Label("写真編集",systemImage:"photo") }
                        Spacer()
                        Button { flow.route = .collage } label: { Label("比較・コラージュ", systemImage:"square.grid.2x2") }
                    }.buttonStyle(.bordered).font(.footnote.bold())
                    if filtered.isEmpty {
                        if !query.isEmpty || favorites {
                            ContentUnavailableView("該当する記録がありません",systemImage:"magnifyingglass")
                        } else {
                            Button { flow.newLook() } label: {
                                VStack(spacing: 13) {
                                    Image(systemName:"plus.circle").font(.title)
                                    Text("最初の記録を作る").font(.headline)
                                    Text("写真と使ったコスメを一緒に残せます").font(.footnote)
                                }.frame(maxWidth:.infinity,minHeight: 164).background(Ink.powder,in:RoundedRectangle(cornerRadius:20))
                            }
                            Text("サンプル写真で編集").font(Ink.heading(18))
                            SampleGrid { flow.route = .studio($0) }
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())],spacing:14) {
                            ForEach(filtered) { look in
                                VStack(alignment:.leading,spacing:6) {
                                    LookCard(look: look)
                                    HStack {
                                        Text(look.kind).foregroundStyle(.secondary).font(.caption)
                                        Spacer()
                                        if let name = look.photo {
                                            Button {
                                                if let original = store.photo(name) { flow.route = .studio(original) }
                                                else { store.error = "元の写真を開けませんでした。" }
                                            } label: { Label("編集",systemImage:"slider.horizontal.3") }.font(.caption)
                                        }
                                    }.padding(.horizontal, 4)
                                }
                            }
                        }
                    }
                }.padding()
            }
            .navigationTitle("アルバム")
            .searchable(text:$query,prompt:"記録名・コスメ・メモ")
            .toolbar {
                ToolbarItem(placement:.topBarTrailing) {
                    Button { favorites.toggle() } label: { Image(systemName:favorites ? "heart.fill" : "heart") }.accessibilityLabel("お気に入りだけ表示")
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { flow.newLook() } label: { Image(systemName:"plus") }.accessibilityLabel("記録を追加")
                }
            }
        }
    }
}

struct SampleGrid: View {
    var action: (UIImage) -> Void
    var body: some View {
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
            ForEach(0..<4,id:\.self) { i in
                Button { action(DemoArt.photos[i]) } label: {
                    PhotoTile(image:DemoArt.photos[i]).aspectRatio(1,contentMode:.fit)
                }.accessibilityLabel(["ローズメイク","色見本","クリーム","アイシャドウ"][i])
            }
        }
    }
}

struct PhotoSource: View {
    @EnvironmentObject private var flow: AppFlow
    @EnvironmentObject private var store: BeautyStore
    @State private var selection: PhotosPickerItem?
    @State private var loading = false
    @State private var failed = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing: 18) {
                    PhotosPicker(selection:$selection,matching:.images) {
                        Label("写真を選ぶ",systemImage:"photo.on.rectangle").font(.headline).frame(maxWidth:.infinity,minHeight:40)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                    Button { flow.route = .camera } label: {
                        Label("カメラで撮影",systemImage:"camera").frame(maxWidth:.infinity,minHeight:40)
                    }.buttonStyle(.bordered)
                    if loading { ProgressView() }
                    if failed { Text("写真を開けませんでした。もう一度選択してください。").foregroundStyle(.red) }
                    let entries = store.data.looks.filter { $0.photo != nil }
                    if !entries.isEmpty {
                        Text("アルバム").font(Ink.heading(20))
                        ScrollView(.horizontal,showsIndicators: false) {
                            LazyHStack {
                                ForEach(entries.prefix(20)) { entry in
                                    if let image = store.thumbnail(entry.photo, maximum: 320) {
                                        Button {
                                            if let original = store.photo(entry.photo) { flow.route = .studio(original) }
                                            else { failed = true }
                                        } label: { PhotoTile(image: image).frame(width:100,height:100) }
                                            .accessibilityLabel(entry.title)
                                    }
                                }
                            }.frame(height: 100)
                        }
                    }
                    Text("サンプルで試す").font(Ink.heading(20))
                    SampleGrid { flow.route = .studio($0) }
                }.padding(20)
            }
            .navigationTitle("写真・メイク編集").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { CloseFlow() } }
            .task(id:selection) {
                guard let selection else { return }
                loading = true; failed = false
                defer { loading = false }
                do {
                    let image = try await MediaTools.load(selection)
                    if !Task.isCancelled { flow.route = .studio(image) }
                } catch { failed = true }
            }
        }
    }
}

struct OutputView: View {
    @EnvironmentObject private var flow: AppFlow
    @EnvironmentObject private var store: BeautyStore
    let image: UIImage
    @State private var busy = false
    @State private var message = ""
    @State private var sharing = false
    @State private var saved = false
    @State private var confirmClose = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(uiImage:image).resizable().scaledToFit().frame(maxHeight: 425)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    Button { flow.newLook(image) } label: {
                        Label("使ったコスメと一緒に記録",systemImage:"book.pages").frame(maxWidth:.infinity,minHeight:34)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                    HStack(spacing:10) {
                        Button { save() } label: { Label("写真に保存",systemImage:"square.and.arrow.down").frame(maxWidth:.infinity,minHeight:36) }.disabled(busy)
                        Button { sharing = true } label: { Label("共有",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity,minHeight:36) }
                    }.font(.subheadline.weight(.medium)).buttonStyle(.bordered)
                    Button("この写真をさらに編集") { flow.route = .studio(image, unsaved: !saved) }.padding(.vertical,6)
                    if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(.secondary) }
                }.padding()
            }
            .disabled(busy)
            .navigationTitle("仕上がり").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button {
                        if saved { flow.route = nil } else { confirmClose = true }
                    } label: { Image(systemName:"xmark") }
                    .accessibilityLabel("仕上がりを閉じる").disabled(busy)
                }
            }
            .confirmationDialog("仕上がりを保存しますか？", isPresented:$confirmClose, titleVisibility:.visible) {
                Button("写真に保存") { save() }
                Button("保存せずに閉じる",role:.destructive) { flow.route = nil }
                Button("戻る",role:.cancel) {}
            }
        }.sheet(isPresented:$sharing) { NativeShare(items:[image]) }
    }
    private func save() {
        busy = true
        Task {
            defer { busy = false }
            guard await PHPhotoLibrary.requestAuthorization(for:.addOnly) == .authorized else {
                message = "「設定」から写真の追加を許可してください。"; return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                saved = true
                message = "写真に保存しました"
            } catch { message = "保存できませんでした。共有からも書き出せます。" }
        }
    }
}
