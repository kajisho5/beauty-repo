import SwiftUI

struct LookEditor: View {
    @EnvironmentObject private var store: BeautyStore
    @State private var look: BeautyLook
    @State private var image: UIImage?
    @State private var busy = false
    @State private var studio = false
    @State private var writing: BeautyReport?
    private let original: BeautyLook
    private let kinds = ["メイク", "スキンケア", "色見本", "ネイル", "その他"]

    init(look: BeautyLook = BeautyLook(), image: UIImage? = nil) {
        self.original = look
        _look = State(initialValue: look)
        _image = State(initialValue: image)
    }

    private var exists: Bool { store.data.looks.contains { $0.id == look.id } }
    private var current: UIImage? { image ?? store.photo(look.photo) }
    private var ready: Bool {
        guard !busy else { return false }
        return image != nil || look.photo != nil || !look.productIDs.isEmpty ||
            !look.memo.journalTrimmed.isEmpty || !look.title.journalTrimmed.isEmpty ||
            !look.condition.journalTrimmed.isEmpty
    }

    var body: some View {
        JournalEditor(title: exists ? "記録を編集" : "今日の記録",
                      changed: original != look || image != nil, ready: ready,
                      save: save, delete: exists ? remove : nil) {
            Section {
                if let current {
                    Button { studio = true } label: {
                        Image(uiImage: current)
                            .resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 310)
                            .background(JournalPalette.paper)
                            .overlay(alignment: .bottomTrailing) {
                                Label("写真を編集", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                                    .padding(.horizontal, 13).padding(.vertical, 9)
                                    .background(.black.opacity(0.57), in: Capsule())
                                    .padding(12)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).listRowInsets(EdgeInsets())
                    .accessibilityLabel("メイク・フィルターで写真を編集")
                }
                JournalPhotoField(name: $look.photo, pending: $image, busy: $busy)
            }
            Section {
                TextField("タイトル（例　ローズメイク）", text: $look.title)
                DatePicker("記録日", selection: $look.date, displayedComponents: .date)
                Picker("種類", selection: $look.kind) {
                    ForEach(kinds, id: \.self) { Text($0).tag($0) }
                    if !kinds.contains(look.kind) { Text(look.kind).tag(look.kind) }
                }
                Toggle("お気に入り", isOn: $look.favorite)
            }
            Section("使ったコスメ") {
                JournalProductSelection(ids: $look.productIDs)
            }
            Section("肌の調子") {
                TextField("乾燥・しっとり・テカリなど", text: $look.condition)
                HStack(spacing: 9) {
                    ForEach(["好調", "ふつう", "乾燥", "ゆらぎ"], id: \.self) { value in
                        Button(value) { look.condition = look.condition == value ? "" : value }
                            .buttonStyle(.bordered)
                            .tint(look.condition == value ? JournalPalette.rose : Color.secondary)
                    }
                }.font(.subheadline)
            }
            Section("メモ") {
                TextField("重ねた色・手順・時間が経ってからの印象", text: $look.memo, axis: .vertical)
                    .lineLimit(3...16)
                Button("この記録からレポを書く", systemImage: "square.and.pencil") {
                    writing = BeautyReport(title: look.title, productIDs: look.productIDs,
                                           photo: look.photo, memo: look.memo)
                }.disabled(!ready)
            }
        }
        .fullScreenCover(isPresented: $studio) {
            if let current {
                PhotoStudio(image: current) { edited in
                    image = edited
                    studio = false
                }
            }
        }
        .sheet(item: $writing) { report in
            ReportEditor(report: report, image: image)
        }
    }

    private func save() -> Bool {
        guard ready else { return false }
        var value = look
        if value.title.journalTrimmed.isEmpty {
            value.title = value.date.journalDate + "の" + value.kind
        }
        if let image {
            guard let name = store.savePhoto(image) else { return false }
            value.photo = name
        }
        var data = store.data
        if let index = data.looks.firstIndex(where: { $0.id == look.id }) {
            data.looks[index] = value
        } else {
            data.looks.insert(value, at: 0)
        }
        guard store.commit(data, removeDetached: true) else {
            if image != nil, let photo = value.photo { store.removePhoto(named: photo) }
            return false
        }
        return true
    }

    private func remove() -> Bool {
        var data = store.data
        data.looks.removeAll { $0.id == look.id }
        return store.commit(data, removeDetached: true)
    }
}
