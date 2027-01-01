import SwiftUI
import PhotosUI
import ImageIO

enum JournalPalette {
    static let rose = Color(red: 171 / 255, green: 67 / 255, blue: 93 / 255)
    static let paper = Color(red: 1, green: 251 / 255, blue: 250 / 255)
    static let petal = Color(red: 0.992, green: 0.928, blue: 0.936)
    static let ink = Color(red: 0.235, green: 0.16, blue: 0.175)
    static let categories = ["メイク", "スキンケア", "グッズ", "ネイル", "ヘアケア", "フレグランス", "その他"]

    static func color(_ value: String) -> Color? {
        let key = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard key.count == 6, let number = UInt32(key, radix: 16) else { return nil }
        return Color(red: Double(number >> 16) / 255,
                     green: Double(number >> 8 & 255) / 255, blue: Double(number & 255) / 255)
    }
}

extension String {
    var journalTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Date {
    var journalDate: String {
        let format = Date.FormatStyle().locale(Locale(identifier: "ja_JP"))
        let day = format.month().day()
        return formatted(Calendar.current.isDate(self, equalTo: Date(), toGranularity: .year) ? day : day.year())
    }
}

struct JournalPhoto: View {
    @EnvironmentObject private var store: BeautyStore
    let name: String?
    var color = ""
    var icon = "bag"
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = store.photo(name) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    let tint = JournalPalette.color(color) ?? JournalPalette.rose
                    LinearGradient(colors: [tint.opacity(0.08), tint.opacity(0.21)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: icon)
                        .font(.system(size: max(16, min(proxy.size.width, proxy.size.height) * 0.32), weight: .light))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct JournalBadge: View {
    let text: String
    var warning = false
    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(warning ? Color(red: 0.62, green: 0.27, blue: 0.10) : JournalPalette.rose)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(warning ? Color.orange.opacity(0.12) : JournalPalette.petal, in: Capsule())
    }
}

struct JournalSearch: View {
    @Binding var query: String
    let placeholder: String
    var scan: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("検索を消す")
            }
            if let scan {
                Button(action: scan) {
                    Image(systemName: "barcode.viewfinder").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("バーコード検索と履歴")
            }
        }
        .font(.subheadline)
        .padding(.leading, 14).padding(.trailing, scan == nil ? 14 : 4)
        .frame(minHeight: 46)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(JournalPalette.ink.opacity(0.1)))
    }
}

struct JournalOptionalDate: View {
    let label: String
    @Binding var date: Date?
    var time = false
    var pastOnly = false

    var body: some View {
        if let current = date {
            HStack(spacing: 5) {
                DatePicker(label, selection: Binding(get: { date ?? current }, set: { date = $0 }),
                           in: ...((pastOnly ? Date() : Date.distantFuture)),
                           displayedComponents: time ? [.date, .hourAndMinute] : [.date])
                Button {
                    date = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 38)
                }
                .buttonStyle(.borderless).accessibilityLabel(label + "を解除")
            }
        } else {
            Button {
                date = time ? (Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()) : Date()
            } label: {
                Label(label + "を設定", systemImage: "calendar.badge.plus")
            }
        }
    }
}

// Hold edits in memory until Save, so cancelling an edit never creates orphan photo files.
struct JournalPhotoField: View {
    @EnvironmentObject private var store: BeautyStore
    @Binding var name: String?
    @Binding var pending: UIImage?
    @Binding var busy: Bool
    @State private var item: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        let current = pending ?? store.photo(name)
        HStack(spacing: 15) {
            PhotosPicker(selection: $item, matching: .images) {
                HStack(spacing: 15) {
                    if let current {
                        Image(uiImage: current).resizable().scaledToFill().frame(width: 78, height: 78)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    } else {
                        Image(systemName: "photo.badge.plus")
                            .font(.title2).frame(width: 66, height: 66)
                            .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 13))
                    }
                    Text(current == nil ? "写真を選ぶ" : "写真を変更")
                }
            }
            .buttonStyle(.borderless)
            Spacer()
            if busy { ProgressView() }
            else if current != nil {
                Button {
                    name = nil
                    pending = nil
                    item = nil
                } label: {
                    Image(systemName: "minus.circle").frame(width: 40, height: 44)
                }
                .accessibilityLabel("写真を外す").buttonStyle(.borderless)
            }
        }
        .task(id: item) {
            guard let selection = item else { return }
            busy = true
            let bytes = try? await selection.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            let photo = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let bytes,
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: 3072] as CFDictionary
                guard let rendered = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
                return UIImage(cgImage: rendered)
            }.value
            guard !Task.isCancelled else { return }
            busy = false
            item = nil
            if let photo { pending = photo } else { failed = true }
        }
        .alert("写真を読み込めませんでした", isPresented: $failed) {
            Button("閉じる", role: .cancel) {}
        }
    }
}

struct JournalEditor<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let changed: Bool
    let ready: Bool
    let save: () -> Bool
    let delete: (() -> Bool)?
    var deleteNote = "この記録を削除すると元に戻せません。"
    @ViewBuilder let content: () -> Content
    @State private var discard = false
    @State private var confirmDelete = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                content()
                if delete != nil {
                    Section {
                        Button("削除", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(JournalPalette.paper)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") {
                        if changed { discard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if save() { dismiss() } else { failed = true }
                    }
                    .disabled(!ready)
                }
            }
            .alert("変更を破棄しますか？", isPresented: $discard) {
                Button("編集を続ける", role: .cancel) {}
                Button("破棄する", role: .destructive) { dismiss() }
            }
            .alert("削除しますか？", isPresented: $confirmDelete) {
                Button("キャンセル", role: .cancel) {}
                Button("削除", role: .destructive) {
                    if delete?() == true { dismiss() } else { failed = true }
                }
            } message: { Text(deleteNote) }
            .alert("保存できませんでした", isPresented: $failed) {
                Button("閉じる", role: .cancel) {}
            } message: {
                Text("空き容量を確認してもう一度お試しください。")
            }
        }
        .tint(JournalPalette.rose)
    }
}

struct JournalProductSelection: View {
    @EnvironmentObject private var store: BeautyStore
    @Binding var ids: [UUID]
    @State private var search = ""
    @State private var add: BeautyProduct?

    var body: some View {
        NavigationLink {
            List {
                Button {
                    add = BeautyProduct()
                } label: { Label("商品を新しく登録", systemImage: "plus.circle") }
                ForEach(store.data.products.filter { product in
                    search.isEmpty || [product.brand, product.name, product.shade, product.barcode]
                        .joined().localizedStandardContains(search)
                }) { product in
                    Button {
                        if ids.contains(product.id) { ids.removeAll { $0 == product.id } }
                        else { ids.append(product.id) }
                    } label: {
                        HStack {
                            JournalPhoto(name: product.photo, color: product.color)
                                .frame(width: 51, height: 51).clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 3) {
                                if !product.brand.isEmpty {
                                    Text(product.brand).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(product.displayName).font(.subheadline).foregroundStyle(.primary)
                                if product.gifted { Text("提供品").font(.caption).foregroundStyle(JournalPalette.rose) }
                            }
                            Spacer()
                            Image(systemName: ids.contains(product.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(ids.contains(product.id) ? JournalPalette.rose : Color.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(ids.contains(product.id) ? .isSelected : [])
                }
            }
            .searchable(text: $search, prompt: "ブランド・商品名・色番")
            .navigationTitle("商品を選ぶ（\(ids.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $add) { item in
                ProductEditor(product: item, onSave: { saved in
                    if !ids.contains(saved.id) { ids.append(saved.id) }
                })
            }
        } label: {
            let picks = store.data.products(for: ids)
            VStack(alignment: .leading, spacing: 8) {
                Label(ids.isEmpty ? "商品を選ぶ" : "選択した商品　\(picks.count)点", systemImage: "bag")
                    .foregroundStyle(JournalPalette.rose)
                if !picks.isEmpty {
                    Text(picks.map(\.displayName).joined(separator: "、")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}
