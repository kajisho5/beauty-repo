import SwiftUI
import UIKit

private enum StudioTab: String, CaseIterable {
    case filters = "フィルター", tuning = "調整", skin = "美肌", makeup = "メイク", crop = "切り抜き"

    var icon: String {
        switch self {
        case .filters: return "camera.filters"
        case .tuning: return "slider.horizontal.3"
        case .skin: return "sparkles"
        case .makeup: return "paintbrush.pointed"
        case .crop: return "crop"
        }
    }
}

private struct StudioChanges: Equatable {
    let ready: Bool
    let settings: StudioSettings
    let anchors: [CGPoint]
}

struct PhotoStudio: View {
    let unsaved: Bool
    let image: UIImage
    let onSave: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var session: StudioSession
    @State private var ready = false
    @State private var output: UIImage?
    @State private var before: UIImage?
    @State private var holding = false
    @State private var exporting = false
    @State private var alertText = ""
    @State private var confirmExit = false
    @State private var tab: StudioTab = .filters
    @State private var settings = StudioSettings()
    @State private var faces = 0
    @State private var anchors: [CGPoint] = []
    @State private var marking: [CGPoint] = []
    @State private var picking = false
    @State private var group = 0
    @State private var adjustIndex = 0
    @State private var skinIndex = -1
    @State private var makeupPart = -1
    @State private var offsetIndex = 0
    @State private var positioning = false
    @State private var cropIndex = 0
    @State private var compare = false
    @State private var choosingStock = false
    @State private var batch = false
    @State private var showingFinish = false
    @State private var history: [StudioSettings] = []
    @State private var redo: [StudioSettings] = []
    @State private var fromHistory = false
    @State private var previousEdit = Date.distantPast
    @AppStorage("beauty.studio.finish.v1") private var lastFinish = Data()
    @AppStorage("beauty.studio.favorites.v1") private var favoriteData = Data()

    init(image: UIImage, unsaved: Bool = false, onSave: @escaping (UIImage) -> Void) {
        self.image = image
        self.unsaved = unsaved
        self.onSave = onSave
        _session = State(initialValue: StudioSession(image: image))
    }

    private var tick: StudioChanges { .init(ready: ready, settings: settings, anchors: anchors) }
    private var availableFace: Bool { faces > 0 || anchors.count == 3 }
    private var faceTab: Bool { tab == .makeup || tab == .skin }
    private var accent: Color { Ink.rose }
    private var favorites: [Int] {
        (try? JSONDecoder().decode([Int].self, from: favoriteData))?.filter { StudioPalette.names.indices.contains($0) } ?? []
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                header
                previewPanel
                if picking {
                    positionControls
                } else {
                    editingBar
                    Divider()
                    ScrollView(.vertical, showsIndicators: false) {
                        controlPanel.padding(.vertical, 7)
                    }
                    .frame(height: min(220, max(158, geometry.size.height * 0.30)))
                    Divider()
                    tabBar
                }
            }
            .background(Color.white)
        }
        .foregroundStyle(Ink.primary)
        .buttonStyle(.plain)
        .tint(accent)
        .interactiveDismissDisabled()
        .task {
            let n = await session.prepare()
            guard !Task.isCancelled else { return }
            faces = n
            ready = true
        }
        .task(id: tick) { await refresh() }
        .onChange(of: settings) { old, _ in remember(old) }
        .confirmationDialog(unsaved ? "この写真は未保存です。破棄しますか？" : "編集した内容を破棄しますか？", isPresented: $confirmExit, titleVisibility: .visible) {
            Button(unsaved ? "写真を破棄" : "編集を破棄", role: .destructive) { dismiss() }
            Button("編集に戻る", role: .cancel) {}
        }
        .alert("写真の編集", isPresented: Binding(get: { !alertText.isEmpty }, set: { if !$0 { alertText = "" } })) {
            Button("閉じる") {}
        } message: { Text(alertText) }
        .sheet(isPresented: $batch) {
            StudioBatchSheet(settings: settings)
        }
        .sheet(isPresented: $showingFinish) {
            StudioFinishSheet(settings: settings) { saved in
                applyFinish(saved)
                showingFinish = false
            }
        }
        .sheet(isPresented: $choosingStock) {
            StudioStock { rgb in
                if settings.makeup.indices.contains(makeupPart) { select(rgb, makeupPart) }
                choosingStock = false
            }
        }
        .sheet(isPresented: $compare) {
            StudioCompare(session: session, start: settings, anchors: anchors, makeup: faceTab && availableFace) { index in
                if faceTab && availableFace { settings.applyLook(index) }
                else { settings.filter = index; group = max(0, (index - 1) / 6) }
                compare = false
            } save: { grid in
                compare = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    onSave(grid)
                }
            }
        }
        .overlay {
            if exporting {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    ProgressView("写真を仕上げています").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
    }

    private func remember(_ old: StudioSettings) {
        if fromHistory {
            fromHistory = false
            previousEdit = .distantPast
            return
        }
        let now = Date()
        if now.timeIntervalSince(previousEdit) > 0.32 || history.isEmpty {
            history.append(old)
            if history.count > 48 { history.removeFirst() }
        }
        previousEdit = now
        redo.removeAll()
    }

    private func refresh() async {
        guard ready else { return }
        let state = settings
        let points = anchors
        do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
        let original = await session.before(state)
        let rendered = await session.render(state, anchors: points)
        guard !Task.isCancelled else { return }
        before = original
        output = rendered
        if rendered == nil { alertText = "写真を読み込めませんでした。別の写真をお試しください。" }
    }

    private func finish() {
        guard !exporting else { return }
        exporting = true
        let state = settings
        let points = anchors
        Task { @MainActor in
            let result = await session.render(state, anchors: points, full: true)
            exporting = false
            if let result { onSave(result) }
            else { alertText = "写真を仕上げられませんでした。もう一度お試しください。" }
        }
    }

    private func applyFinish(_ saved: StudioSettings) {
        guard StudioFinish.valid(saved) else { return }
        var next = settings
        next.filter = saved.filter
        next.amount = saved.amount
        next.tuning = saved.tuning
        next.skin = saved.skin
        next.makeup = saved.makeup
        next.shapes = saved.shapes
        next.faceAmount = saved.faceAmount
        settings = next
        group = max(0, (saved.filter - 1) / 6)
        if saved.hasPortrait && !availableFace { tab = .makeup }
    }

    private var header: some View {
        HStack(spacing: 2) {
            icon("xmark", "編集を閉じる") {
                if !unsaved && settings == StudioSettings() { dismiss() } else { confirmExit = true }
            }
            Text("写真を編集").font(Ink.heading(18))
            Spacer()
            Menu {
                Button("一括編集（2〜9枚）", systemImage: "photo.stack") { batch = true }
                Button("仕上げコードの共有・読込", systemImage: "square.and.arrow.up") { showingFinish = true }
                Divider()
                Button("この仕上げを保存", systemImage: "bookmark") {
                    guard let preset = StudioFinish.decode(StudioFinish.encode(settings)) else { return }
                    if let data = try? JSONEncoder().encode(preset) {
                        lastFinish = data
                        alertText = "フィルター・調整・美肌・メイクを1件保存しました。別の写真にも使えます。"
                    }
                }
                if let saved = StudioFinish.saved(lastFinish) {
                    Button("前回の仕上げを適用", systemImage: "wand.and.stars") {
                        applyFinish(saved)
                    }
                    Button("保存した仕上げを削除", systemImage: "trash", role: .destructive) { lastFinish = Data() }
                }
                Button("すべてリセット", systemImage: "arrow.counterclockwise", role: .destructive) {
                    settings = StudioSettings()
                    anchors = []
                    group = 0
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("一括編集・仕上げコード・保存とリセット")
            .disabled(picking)
            Button(action: finish) {
                Text("次へ").font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 19).frame(height: 35).background(accent, in: Capsule())
                    .frame(minHeight: 44)
            }
            .disabled(!ready || picking || output == nil)
            .opacity(ready && !picking ? 1 : 0.45)
        }
        .padding(.trailing, 14).padding(.leading, 4).frame(minHeight: 51)
    }

    private func icon(_ name: String, _ label: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.28)
        .accessibilityLabel(label)
    }

    private var previewPanel: some View {
        ZStack {
            Color(red: 0.969, green: 0.958, blue: 0.957)
            if picking {
                markerPanel
            } else {
                let source = holding ? before : output
                Image(uiImage: source ?? image).resizable().scaledToFit()
                    .accessibilityLabel(holding ? "編集前の写真" : "編集中の写真")
                if !ready {
                    ProgressView().padding().background(.thinMaterial, in: Circle())
                }
                if holding {
                    Text("編集前").font(.footnote.bold()).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 6)
                        .background(.black.opacity(0.57), in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var markerPanel: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        Color.clear.contentShape(Rectangle()).gesture(
                            SpatialTapGesture().onEnded { point in
                                guard marking.count < 3, geo.size.width > 0, geo.size.height > 0 else { return }
                                marking.append(CGPoint(x: point.location.x / geo.size.width, y: 1 - point.location.y / geo.size.height))
                            }
                        )
                        ForEach(marking.indices, id: \.self) { index in
                            Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                                .frame(width: 22, height: 22).background(accent, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                .position(x: marking[index].x * geo.size.width, y: (1 - marking[index].y) * geo.size.height)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
    }

    private var positionControls: some View {
        VStack(spacing: 12) {
            Text(["画面左の目の中心をタップ", "画面右の目の中心をタップ", "唇の中心をタップ", "位置を確認してください"][min(3, marking.count)])
                .font(.headline).padding(.top)
            Text("目と唇の位置からメイクの範囲を推定します。")
                .font(.caption).foregroundStyle(Ink.subtle)
            HStack {
                Button("キャンセル") { picking = false }
                Spacer()
                Button("やり直す") { marking.removeAll() }
                Spacer()
                Button("決定") {
                    guard StudioFace(anchors: marking, size: image.size) != nil else {
                        alertText = "両目は画面の左から右へ、唇は両目より下の位置を選んでください。"
                        return
                    }
                    anchors = marking
                    picking = false
                }
                .bold().foregroundStyle(accent).disabled(marking.count != 3)
            }
            .padding(.horizontal, 24).frame(height: 56)
        }
    }

    private var editingBar: some View {
        HStack(spacing: 0) {
            icon("arrow.uturn.backward", "元に戻す", enabled: !history.isEmpty) {
                if let previous = history.popLast() {
                    redo.append(settings)
                    fromHistory = true
                    settings = previous
                }
            }
            icon("arrow.uturn.forward", "やり直す", enabled: !redo.isEmpty) {
                if let next = redo.popLast() {
                    history.append(settings)
                    fromHistory = true
                    settings = next
                }
            }
            Spacer()
            if faceTab, availableFace {
                Menu {
                    ForEach(0..<faces, id: \.self) { i in
                        Button("顔 \(i + 1)") { anchors = []; settings.selectedFace = i }
                    }
                    Button("3点で手動設定") { marking = []; picking = true }
                } label: {
                    Label(anchors.isEmpty ? "顔 \(settings.selectedFace + 1)" : "手動", systemImage: "face.dashed")
                        .font(.caption.bold()).foregroundStyle(accent).frame(minHeight: 44)
                }
                Spacer()
            }
            Button { compare = true } label: {
                Label("4枚比較", systemImage: "square.grid.2x2").font(.caption.bold()).frame(minHeight: 44)
            }
            .disabled(!ready)
            Spacer()
            Label("編集前", systemImage: "square.on.square")
                .font(.caption.bold()).foregroundStyle(holding ? accent : Ink.primary)
                .frame(minHeight: 44).padding(.horizontal, 8).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in holding = true }.onEnded { _ in holding = false })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("押している間だけ元の写真を表示します")
                .accessibilityAction { holding.toggle() }
        }
        .padding(.horizontal, 7)
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(StudioTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                    holding = false
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 20, weight: .medium)).frame(height: 24)
                        Text(item.rawValue).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(tab == item ? accent : Ink.subtle)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var controlPanel: some View {
        if faceTab && !availableFace {
            VStack(spacing: 10) {
                Text(ready ? "顔の位置を手動で合わせます" : "顔を探しています").font(.headline)
                Text("正面を向いた写真がおすすめです。").font(.footnote).foregroundStyle(Ink.subtle)
                Button("両目と唇の位置を選ぶ") { marking = []; picking = true }
                    .font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal, 18)
                    .frame(minHeight: 44).background(accent, in: Capsule()).disabled(!ready)
            }
            .padding(.top, 12).frame(maxWidth: .infinity)
        } else {
            switch tab {
            case .filters: filterTools
            case .tuning: adjustmentTools
            case .skin: skinTools
            case .makeup: makeupTools
            case .crop: cropTools
            }
        }
    }
}

private extension Color {
    init(studio rgb: Int) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private extension PhotoStudio {
    func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) { content() }.padding(.horizontal, 14)
        }
    }

    func choice(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? accent : Ink.subtle)
                .lineLimit(1).padding(.horizontal, 12).frame(height: 31)
                .background(selected ? Ink.powder : Color.clear, in: Capsule()).frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func scale(_ title: String, _ binding: Binding<Double>, _ range: ClosedRange<Double> = 0...100, reset: Double = 0) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                .frame(minWidth: 48, maxWidth: 78, alignment: .leading)
            Slider(value: binding, in: range, step: 1)
                .accessibilityLabel(title).accessibilityValue(String(Int(binding.wrappedValue)))
            Text(String(Int(binding.wrappedValue))).font(.footnote.bold()).monospacedDigit()
                .foregroundStyle(accent).frame(width: 37, alignment: .trailing)
            icon("arrow.counterclockwise", title + "をリセット") { binding.wrappedValue = reset }
        }
        .padding(.leading, 17).padding(.trailing, 4)
    }

    var filterTools: some View {
        VStack(spacing: 2) {
            row {
                choice("♡ お気に入り", selected: group == -1) { group = -1 }
                ForEach(StudioPalette.groups.indices, id: \.self) { i in
                    choice(StudioPalette.groups[i], selected: group == i) { group = i }
                }
            }
            let start = max(0, group) * 6 + 1
            let ids = group < 0 ? favorites : Array(start..<(start + 6))
            row {
                ForEach([0] + ids, id: \.self) { i in
                    Button { settings.filter = i } label: {
                        StudioThumbnail(session: session, index: i, active: settings.filter == i, ready: ready)
                    }
                    .accessibilityAddTraits(settings.filter == i ? .isSelected : [])
                }
                if group < 0 && favorites.isEmpty {
                    Text("好きな色を選び、♡ でここに追加").font(.caption).foregroundStyle(Ink.subtle)
                }
            }.id(group)
            HStack(spacing: 0) {
                let saved = favorites.contains(settings.filter)
                icon(saved ? "heart.fill" : "heart", saved ? "お気に入りから削除" : "お気に入りに追加", enabled: settings.filter != 0) {
                    var list = favorites.filter { $0 != settings.filter }
                    if !saved { list.append(settings.filter) }
                    favoriteData = (try? JSONEncoder().encode(list)) ?? Data()
                }
                .foregroundStyle(accent).padding(.leading, 6)
                scale("強さ", $settings.amount, reset: 90)
            }
        }
    }

    var adjustmentTools: some View {
        let names = ["明るさ", "色温度", "コントラスト", "彩度", "鮮明さ", "シャドウ", "ハイライト", "周辺減光"]
        let icons = ["sun.max", "thermometer.medium", "circle.lefthalf.filled", "drop", "triangle",
                     "moon.stars", "sun.haze", "circle.dashed"]
        let i = adjustIndex
        let signed = i < 4 || i == 5
        return VStack(spacing: 12) {
            row {
                ForEach(names.indices, id: \.self) { index in
                    Button { adjustIndex = index } label: {
                        VStack(spacing: 6) {
                            Image(systemName: icons[index]).font(.title3)
                                .frame(width: 48, height: 48).background(i == index ? Ink.powder : Color(.systemGray6), in: Circle())
                            Text(names[index]).font(.caption)
                            Circle().fill(settings.tuning[index] == 0 ? Color.clear : accent).frame(width: 4, height: 4)
                        }
                        .frame(minWidth: 63).foregroundStyle(i == index ? accent : Ink.subtle)
                    }
                }
            }
            scale(names[i], $settings.tuning[i], signed ? -100...100 : 0...100)
        }
        .padding(.top, 12)
    }

    var skinTools: some View {
        let names = StudioPalette.skinNames + ["目の大きさ", "小鼻", "輪郭"]
        let i = skinIndex
        return VStack(spacing: 4) {
            row {
                choice("仕上がり", selected: i < 0) { skinIndex = -1 }
                ForEach(names.indices, id: \.self) { index in
                    choice(names[index], selected: i == index) { skinIndex = index }
                }
            }
            if i < 0 {
                row {
                    icon("nosign", "美肌補正を解除") {
                        settings.skin = StudioSettings().skin
                        settings.shapes = StudioSettings().shapes
                    }
                    ForEach(StudioPalette.beauty.indices, id: \.self) { index in
                        let set = StudioPalette.beauty[index]
                        Button { settings.skin = set.values } label: {
                            VStack(spacing: 4) {
                                Circle().fill(LinearGradient(colors: [Color(studio: set.light), Color(studio: set.deep)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 44, height: 44).padding(3)
                                    .overlay(Circle().stroke(settings.skin == set.values ? accent : .clear, lineWidth: 2))
                                Text(set.name).font(.caption)
                            }.frame(minWidth: 62)
                        }
                        .accessibilityHint(set.detail)
                    }
                }
            } else {
                let value = i < 12 ? $settings.skin[i] : $settings.shapes[i - 12]
                scale(names[i], value)
                Text("肌の質感を残しながら、選んだ顔だけを補正します。")
                    .font(.caption).foregroundStyle(Ink.subtle)
            }
            scale("顔補正全体", $settings.faceAmount, reset: 100)
        }
    }

    var makeupTools: some View {
        VStack(spacing: 3) {
            row {
                choice("フルメイク", selected: makeupPart < 0) { makeupPart = -1 }
                ForEach(StudioPalette.parts.indices, id: \.self) { index in
                    let name = StudioPalette.parts[index] + (settings.makeup[index].amount > 0 ? " •" : "")
                    choice(name, selected: makeupPart == index) { makeupPart = index; positioning = false }
                }
            }
            if makeupPart < 0 {
                row {
                    icon("nosign", "メイクをすべて解除") { settings.makeup = StudioSettings().makeup }
                    ForEach(StudioPalette.recipes.indices, id: \.self) { i in
                        let set = StudioPalette.recipes[i]
                        Button { settings.applyLook(i) } label: {
                            VStack(spacing: 5) {
                                HStack(spacing: -7) {
                                    ForEach(0..<3, id: \.self) { part in
                                        Circle().fill(Color(studio: StudioPalette.shades[part][set.shade[part]].rgb))
                                            .frame(width: 31, height: 31).overlay(Circle().stroke(.white, lineWidth: 1.3))
                                    }
                                }.padding(.top, 3)
                                Text(set.name).font(.caption)
                            }
                            .padding(7).background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 13))
                        }
                    }
                }
                scale("顔補正全体", $settings.faceAmount, reset: 100)
            } else {
                pigmentTools(makeupPart)
            }
        }
    }

    func pigmentTools(_ part: Int) -> some View {
        let colors = StudioPalette.shades[part]
        let layer = settings.makeup[part]
        let name = colors.first(where: { $0.rgb == layer.rgb })?.label ?? String(format: "#%06X", layer.rgb)
        return VStack(spacing: 0) {
            if positioning {
                row {
                    choice("色に戻る", selected: false) { positioning = false }
                    ForEach(["横位置", "縦位置", "大きさ"].indices, id: \.self) { i in
                        choice(["横位置", "縦位置", "大きさ"][i], selected: offsetIndex == i) { offsetIndex = i }
                    }
                }
                let p = $settings.makeup[part]
                scale(["横位置", "縦位置", "大きさ"][offsetIndex], [p.x, p.y, p.size][offsetIndex], -100...100)
            } else {
                row {
                    icon("nosign", "この色を外す") { settings.makeup[part] = StudioSettings().makeup[part] }
                    icon("bag", "持ちものや欲しいものの色で試す") { choosingStock = true }
                    ColorPicker("カスタム色", selection: customColor(part), supportsOpacity: false)
                        .labelsHidden().frame(width: 44, height: 44)
                    ForEach(colors.indices, id: \.self) { i in
                        let shade = colors[i]
                        Button { select(shade.rgb, part) } label: {
                            Circle().fill(Color(studio: shade.rgb))
                                .frame(width: 36, height: 36).padding(3)
                                .overlay(Circle().stroke(layer.rgb == shade.rgb && layer.amount > 0 ? accent : .clear, lineWidth: 2))
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel(shade.label)
                    }
                }
                HStack(spacing: 2) {
                    Text(layer.amount == 0 ? "色を選択" : name)
                        .font(.caption.bold()).lineLimit(1).padding(.leading, 14)
                    Spacer()
                    if [0, 1, 2].contains(part) {
                        Menu {
                            ForEach(0..<3, id: \.self) { index in
                                Button(["自然", "ツヤ", "マット"][index]) { settings.makeup[part].finish = index }
                            }
                        } label: {
                            Text(["自然", "ツヤ", "マット"][layer.finish] + "⌄").font(.caption.bold())
                                .foregroundStyle(accent).padding(.horizontal, 6).frame(minHeight: 44)
                        }
                    }
                    Button { positioning = true } label: {
                        Label("位置", systemImage: "move.3d").font(.caption).foregroundStyle(accent)
                            .padding(.horizontal, 8).frame(minHeight: 44)
                    }
                }.padding(.trailing, 8)
            }
            scale("濃さ", $settings.makeup[part].amount)
        }
    }

    func select(_ rgb: Int, _ index: Int) {
        settings.makeup[index].rgb = rgb
        if settings.makeup[index].amount == 0 { settings.makeup[index].amount = StudioPalette.defaults[index] }
    }

    func customColor(_ index: Int) -> Binding<Color> {
        Binding(get: { Color(studio: settings.makeup[index].rgb) }, set: { tint in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(tint).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            let channels = [r, g, b].map { min(255, max(0, Int(($0 * 255).rounded()))) }
            select(channels[0] * 65536 + channels[1] * 256 + channels[2], index)
        })
    }

    var cropTools: some View {
        let names = ["元の比率", "1 : 1", "4 : 5", "3 : 4", "9 : 16", "16 : 9"]
        return VStack(spacing: 4) {
            row {
                ForEach(names.indices, id: \.self) { index in
                    choice(names[index], selected: index == settings.crop) { settings.crop = index }
                }
            }
            row {
                icon("rotate.right", "90度回転") { settings.turns = (settings.turns + 1) % 4 }
                icon("arrow.left.and.right.righttriangle.left.righttriangle.right", "左右反転") { settings.mirror.toggle() }
                ForEach(0..<3, id: \.self) { i in
                    choice(["拡大", "左右", "上下"][i], selected: cropIndex == i) { cropIndex = i }
                }
            }
            if cropIndex == 0 {
                scale("拡大 %", Binding(get: { settings.zoom * 100 }, set: { settings.zoom = $0 / 100 }),
                      100...300, reset: 100)
            } else {
                scale(cropIndex == 1 ? "左右" : "上下", cropIndex == 1 ? $settings.cropX : $settings.cropY, -100...100)
            }
        }
    }
}

private struct StudioThumbnail: View {
    let session: StudioSession
    let index: Int
    let active: Bool
    let ready: Bool
    @State private var picture: UIImage?
    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Ink.powder)
                if let picture { Image(uiImage: picture).resizable().scaledToFill() }
            }
            .frame(width: 58, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Ink.rose : .clear, lineWidth: 2.5))
            Text(StudioRender.filterNames[index]).font(.caption).foregroundStyle(active ? Ink.rose : Ink.primary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(width: 65)
        .task(id: ready) {
            if ready { picture = await session.thumbnail(index) }
        }
    }
}

private struct StudioCompare: View {
    let session: StudioSession
    let start: StudioSettings
    let anchors: [CGPoint]
    let makeup: Bool
    let choose: (Int) -> Void
    let save: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pictures: [UIImage] = []
    @State private var page = 0
    @State private var exporting = false
    @State private var failed = false

    private var indexes: [Int] {
        if makeup { return (0..<4).map { ($0 + 4 * page) % 12 } }
        let initial = max(1, start.filter)
        return (0..<4).map { (initial + $0 - 1 + 4 * page) % 96 + 1 }
    }

    private var names: [String] {
        indexes.map { index in
            if makeup { return StudioPalette.recipes[index].name }
            return StudioRender.filterNames[index]
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("気になる仕上がりをタップして選択").font(.subheadline).foregroundStyle(Ink.subtle)
                ScrollView {
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 15) {
                        ForEach(0..<4, id: \.self) { i in
                            Button { choose(indexes[i]) } label: {
                                VStack(spacing: 5) {
                                    if pictures.indices.contains(i) {
                                        Image(uiImage: pictures[i]).resizable().scaledToFit()
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    } else { ProgressView().frame(height: 145) }
                                    Text(names[i]).font(.subheadline.bold())
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!pictures.indices.contains(i))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                if failed { Text("比較画像を作れませんでした。").font(.footnote) }
                HStack {
                    Button("前の4枚") { page = max(0, page - 1) }.disabled(page == 0)
                    Spacer()
                    Button("次の4枚") { page += 1 }.disabled(page == (makeup ? 2 : 23))
                }.padding(.horizontal, 18).frame(minHeight: 44)
                Button {
                    exporting = true
                    Task { @MainActor in
                        let result = await session.contactSheet(pictures, names: names)
                        exporting = false
                        if let result { save(result) } else { failed = true }
                    }
                } label: {
                    Text("4枚をまとめて次へ").font(.headline).frame(maxWidth: .infinity).frame(height: 36)
                }
                .buttonStyle(.borderedProminent).disabled(pictures.count != 4 || exporting).padding(.horizontal)
            }
            .padding(.bottom, 8)
            .navigationTitle(makeup ? "フルメイク比較" : "フィルター比較")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .task(id: page) {
                failed = false
                pictures.removeAll()
                for index in indexes {
                    var state = start
                    if makeup { state.applyLook(index) } else { state.filter = index }
                    let output = await session.render(state, anchors: anchors)
                    guard !Task.isCancelled else { return }
                    guard let output else { failed = true; return }
                    pictures.append(output)
                }
            }
        }
        .tint(Ink.rose)
    }
}

private struct StudioStock: View {
    let select: (Int) -> Void
    @EnvironmentObject private var store: BeautyStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var products: [BeautyProduct] {
        store.data.products.filter { item in
            JournalPalette.color(item.color) != nil &&
                (search.isEmpty || (item.brand + item.displayName).localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List(products) { product in
                Button {
                    let hex = product.color.replacingOccurrences(of: "#", with: "")
                    if let rgb = Int(hex, radix: 16) { select(rgb) }
                } label: {
                    HStack {
                        Circle().fill(JournalPalette.color(product.color) ?? Ink.powder)
                            .frame(width: 39, height: 39)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(product.displayName).font(.body.weight(.medium))
                            Text(product.brand + "  " + product.color).font(.caption).foregroundStyle(Ink.subtle)
                        }
                        Spacer()
                        if product.wishlist { Image(systemName: "heart").foregroundStyle(Ink.rose) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if products.isEmpty {
                    ContentUnavailableView("試せる色がありません", systemImage: "paintpalette",
                        description: Text("持ちものに登録した色や、腕の色比較から商品に保存した色を使えます。"))
                }
            }
            .searchable(text: $search, prompt: "ブランド・商品名・色")
            .navigationTitle("コスメの色を試す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
    }
}
