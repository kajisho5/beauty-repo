import SwiftUI

extension BeautyReport {
    /// Keep all required names, disclosures and tags outside generated content.
    func post(products: [BeautyProduct]) -> String {
        let sponsored = gifted || products.contains(where: { $0.gifted })
        let itemNames = products.map { item in
            [item.brand, item.displayName].filter { !$0.isEmpty }.joined(separator: "　")
        }.joined(separator: "\n")
        var content = body.journalTrimmed
        let names = itemNames.isEmpty ? title.journalTrimmed : itemNames
        if !names.isEmpty && !content.contains(names) {
            content = [names, content].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        if sponsored && !content.hasPrefix("【提供】") { content = "【提供】" + content }
        var tokens = Set(content.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        var footer: [String] = []
        for tag in ((sponsored ? "#PR " : "") + tags).split(whereSeparator: { $0.isWhitespace }) {
            if tokens.insert(String(tag)).inserted { footer.append(String(tag)) }
        }
        return [content, footer.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    var deadlineDescription: String {
        guard let deadline else { return "期限なし" }
        let day: String
        if Calendar.current.isDateInToday(deadline) {
            day = "今日"
        } else if Calendar.current.isDateInTomorrow(deadline) {
            day = "明日"
        } else {
            day = deadline.journalDate
        }
        let time = deadline.formatted(Date.FormatStyle().locale(Locale(identifier: "ja_JP")).hour().minute())
        return day + " " + time + ((deadline < Date() && !done) ? " 期限超過" : " まで")
    }
}

struct ReportsScreen: View {
    @EnvironmentObject private var store: BeautyStore
    @State private var filter = 0
    @State private var query = ""
    @State private var editing: BeautyReport?
    private var filtered: [BeautyReport] {
        let values = store.data.reports.filter { report in
            if filter == 0 && report.done { return false }
            if filter == 1 && (report.done || report.deadline == nil) { return false }
            if filter == 2 && !report.done { return false }
            if query.journalTrimmed.isEmpty { return true }
            let names = store.data.products(for: report.productIDs).map { $0.brand + " " + $0.displayName }
            return ([report.title, report.body, report.tags, report.memo] + names)
                .joined(separator: " ").localizedStandardContains(query.journalTrimmed)
        }
        return values.sorted { a, b in
            if filter != 2, a.deadline != b.deadline {
                return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
            }
            return a.date > b.date
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    JournalSearch(query: $query, placeholder: "商品名・レポ・ハッシュタグ")
                    Picker("表示するレポ", selection: $filter) {
                        Text("下書き").tag(0)
                        Text("期限あり").tag(1)
                        Text("投稿済み").tag(2)
                    }.pickerStyle(.segmented)
                    if filter != 2 { compose }
                    reportList
                }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(JournalPalette.paper)
            .navigationTitle("レポ")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = BeautyReport() } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }.accessibilityLabel("レポを書く")
                }
            }
            .sheet(item: $editing) { item in
                ReportEditor(report: item, onSave: { report in
                    filter = report.done ? 2 : 0
                    query = ""
                })
            }
        }
        .tint(JournalPalette.rose)
    }

    private var compose: some View {
        Button {
            editing = BeautyReport()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "square.and.pencil").font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50).background(JournalPalette.rose, in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text("レポを書く").font(.headline)
                    Text("使用メモから、写真付きの下書きに。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.callout).foregroundStyle(JournalPalette.rose)
            }
            .padding(16)
            .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var reportList: some View {
        let reports = filtered
        if reports.isEmpty {
            ContentUnavailableView {
                Label(query.isEmpty ? ["下書きはまだありません", "期限のあるレポはありません", "投稿済みのレポはありません"][filter] : "該当するレポはありません", systemImage: "doc.text")
            } description: {
                if query.isEmpty && filter == 0 { Text("提供品の投稿期限や指定タグもまとめて記録できます。") }
            }
        } else {
            LazyVStack(spacing: 14) {
                ForEach(reports) { report in
                    Button { editing = report } label: { row(report) }.buttonStyle(.plain)
                        .contextMenu {
                            Button(report.done ? "下書きに戻す" : "投稿済みにする",
                                   systemImage: report.done ? "arrow.uturn.backward" : "checkmark") {
                                guard let i = store.data.reports.firstIndex(where: { $0.id == report.id }) else { return }
                                store.data.reports[i].done.toggle()
                            }
                            Button("複製", systemImage: "doc.on.doc") {
                                var copy = report
                                copy.id = UUID()
                                copy.done = false
                                copy.date = Date()
                                copy.url = ""
                                editing = copy
                            }
                        }
                }
            }
        }
    }

    private func row(_ report: BeautyReport) -> some View {
        let products = store.data.products(for: report.productIDs)
        return HStack(alignment: .top, spacing: 14) {
            JournalPhoto(name: report.photo ?? products.first?.photo, color: products.first?.color ?? "", icon: "doc.text")
                .frame(width: 87, height: 108).clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if report.gifted || products.contains(where: { $0.gifted }) { JournalBadge(text: "提供") }
                    if report.done {
                        Label("投稿済み", systemImage: "checkmark").font(.caption)
                    } else if report.deadline != nil {
                        Text(report.deadlineDescription)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(JournalPalette.rose)
                    } else { Text(report.date.journalDate).font(.caption).foregroundStyle(.secondary) }
                }
                Text(report.title).font(.headline).lineLimit(2)
                Text(report.body.isEmpty ? report.memo : report.body).font(.subheadline)
                    .lineLimit(2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(JournalPalette.ink.opacity(0.06)))
        .contentShape(Rectangle())
    }
}

struct ReportEditor: View {
    @EnvironmentObject private var store: BeautyStore
    private let original: BeautyReport
    private let onSave: ((BeautyReport) -> Void)?
    @State private var report: BeautyReport
    @State private var pending: UIImage?
    @State private var loading = false
    @State private var previous: String?
    @State private var drafting: Task<Void, Never>?
    @State private var suggestion = ""
    @State private var copied = false
    @State private var shareSheet = false
    @State private var style = 0

    init(report: BeautyReport = BeautyReport(), image: UIImage? = nil,
         onSave: ((BeautyReport) -> Void)? = nil) {
        self.original = report
        self.onSave = onSave
        _report = State(initialValue: report)
        _pending = State(initialValue: image)
    }

    private var products: [BeautyProduct] { store.data.products(for: report.productIDs) }
    private var hasGift: Bool { products.contains { $0.gifted } }
    private var post: String { report.post(products: products) }
    private var exists: Bool { store.data.reports.contains { $0.id == report.id } }
    private var ready: Bool {
        guard !loading, drafting == nil else { return false }
        return !report.title.journalTrimmed.isEmpty || !report.body.journalTrimmed.isEmpty ||
            !report.memo.journalTrimmed.isEmpty || !products.isEmpty
    }

    var body: some View {
        JournalEditor(title: exists ? "レポを編集" : "レポを書く",
                      changed: report != original || pending != nil,
                      ready: ready, save: save, delete: exists ? remove : nil) {
            Section {
                TextField("タイトル（商品の名前など）", text: $report.title)
                JournalProductSelection(ids: $report.productIDs)
                JournalPhotoField(name: $report.photo, pending: $pending, busy: $loading)
            }
            campaign
            draft
            preview
            Section("投稿の記録") {
                Toggle("投稿済み", isOn: $report.done)
                DatePicker("記録日", selection: $report.date, displayedComponents: .date)
                TextField("投稿先のURL", text: $report.url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let url = URL(string: report.url), url.scheme?.lowercased() == "https", url.host != nil {
                    Link("投稿を確認", destination: url)
                }
            }
        }
        .onDisappear { drafting?.cancel(); drafting = nil }
        .onChange(of: post) { _, _ in copied = false }
        .sheet(isPresented: $shareSheet) {
            JournalShare(text: post, image: pending ?? store.photo(report.photo))
        }
    }

    private var campaign: some View {
        Section {
            Toggle("提供品・PR", isOn: Binding(get: { report.gifted || hasGift }, set: { report.gifted = $0 }))
                .disabled(hasGift)
            JournalOptionalDate(label: "投稿期限", date: $report.deadline, time: true)
            TextField("指定タグを空白で区切って入力", text: $report.tags, axis: .vertical)
                .lineLimit(1...5).textInputAutocapitalization(.never).autocorrectionDisabled()
        } header: { Text("キャンペーン") }
        footer: {
            if hasGift || report.gifted {
                Text("提供品には【提供】と #PR が付きます。指定タグと併せて投稿前に確認してください。")
            }
        }
    }

    @ViewBuilder private var draft: some View {
        Section {
            TextField("質感や発色、使ってみて気になったことなど", text: $report.memo, axis: .vertical)
                .lineLimit(3...12)
            if drafting != nil {
                HStack {
                    ProgressView()
                    Text("端末で文章を整えています").font(.subheadline)
                    Spacer()
                    Button("中止") { drafting?.cancel(); drafting = nil }.buttonStyle(.borderless)
                }
            } else {
                if ReportAssistant.available {
                    Button("Apple Intelligenceで文章を整える", systemImage: "sparkles", action: generate)
                        .disabled(report.memo.journalTrimmed.isEmpty)
                }
                Picker("本文の形式", selection: $style) {
                    Text("そのまま").tag(0)
                    Text("箇条書き").tag(1)
                    Text("見出し付き").tag(2)
                }.pickerStyle(.segmented)
                Button("メモを本文に使う", systemImage: "text.insert", action: useMemo)
                    .disabled(report.memo.journalTrimmed.isEmpty)
            }
        } header: { Text("自分用の使用メモ") }
        footer: {
            Text(ReportAssistant.available
                 ? "文章調整に使うのは使用メモのみです。写真や指定タグは渡しません。"
                 : "この端末ではメモから手動で下書きを作れます。Apple Intelligenceによる文章調整には対応端末と設定が必要です。")
        }
        Section("本文") {
            TextField("投稿する文章を入力", text: $report.body, axis: .vertical)
                .lineLimit(5...20)
            if !suggestion.isEmpty { Text(suggestion).font(.footnote).foregroundStyle(.secondary) }
            if let previous {
                Button("変更前の本文に戻す", systemImage: "arrow.uturn.backward") {
                    report.body = previous
                    self.previous = nil
                    suggestion = ""
                }
            }
        }
    }

    private var preview: some View {
        Section {
            Text(post.isEmpty ? "本文や商品を追加するとここに表示されます。" : post)
                .textSelection(.enabled)
                .font(.subheadline)
                .lineSpacing(4)
            HStack {
                Text("\(post.count)文字").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "コピー済み" : "コピー", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = post
                    copied = true
                }.buttonStyle(.borderless)
                Button("共有", systemImage: "square.and.arrow.up") { shareSheet = true }
                    .buttonStyle(.borderless)
            }
            .font(.subheadline)
            .disabled(report.body.journalTrimmed.isEmpty)
        } header: { Text("投稿プレビュー") }
        footer: { Text("保存した内容は端末内に残ります。自動で投稿されることはありません。") }
    }

    private func useMemo() {
        let lines = report.memo.components(separatedBy: .newlines).map(\.journalTrimmed).filter { !$0.isEmpty }
        let text: String
        switch style {
        case 1: text = lines.map { "・" + $0 }.joined(separator: "\n")
        case 2: text = "使ってみた感想\n" + lines.joined(separator: "\n\n")
        default: text = report.memo.journalTrimmed
        }
        previous = report.body
        report.body = text
        suggestion = ""
    }

    private func generate() {
        let source = report.memo
        let existing = report.body
        guard drafting == nil, !source.journalTrimmed.isEmpty else { return }
        suggestion = ""
        drafting = Task { @MainActor in
            let response = await ReportAssistant.suggest(source.journalTrimmed)
            guard !Task.isCancelled else { return }
            drafting = nil
            guard report.memo == source, report.body == existing else {
                suggestion = "編集中の文章を優先しました。"
                return
            }
            if response.generated {
                previous = existing
                report.body = response.body
                suggestion = "元の感想と異なるところがないか確認してください。"
            } else {
                suggestion = "文章を整えられませんでした。本文は変えずに残しています。"
            }
        }
    }

    private func save() -> Bool {
        guard ready else { return false }
        var value = report
        if value.title.journalTrimmed.isEmpty {
            value.title = products.first?.displayName ?? (value.date.journalDate + "のレポ")
        }
        if hasGift { value.gifted = true }
        if let pending {
            guard let name = store.savePhoto(pending) else { return false }
            value.photo = name
        }
        var data = store.data
        if let index = data.reports.firstIndex(where: { $0.id == report.id }) {
            data.reports[index] = value
        } else {
            data.reports.insert(value, at: 0)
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
        data.reports.removeAll { $0.id == report.id }
        return store.commit(data, removeDetached: true)
    }
}

private struct JournalShare: UIViewControllerRepresentable {
    let text: String
    let image: UIImage?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [text]
        if let image { items.append(image) }
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
