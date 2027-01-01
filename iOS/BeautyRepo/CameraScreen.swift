import SwiftUI
import PhotosUI

private let lensAccent = Color(red: 1, green: 0.74, blue: 0.8)

private struct LensVideo: View {
    @ObservedObject var frames: LensFrameStore

    var body: some View {
        if let image = frames.image {
            Image(uiImage: image).resizable().scaledToFill()
                .accessibilityHidden(true)
        }
    }
}

struct LensPreview: View {
    @ObservedObject var lens: LensController
    let crop: LensCrop
    var grid = false
    @Environment(\.openURL) private var openURL
    @State private var focusPoint: CGPoint?
    @State private var startZoom: CGFloat?

    private func gridLines(_ size: CGSize) -> Path {
        Path { path in
            for k in [CGFloat(1) / 3, CGFloat(2) / 3] {
                path.move(to: CGPoint(x: 0, y: size.height * k))
                path.addLine(to: CGPoint(x: size.width, y: size.height * k))
                path.move(to: CGPoint(x: size.width * k, y: 0))
                path.addLine(to: CGPoint(x: size.width * k, y: size.height))
            }
        }
    }

    var body: some View {
        GeometryReader { area in
            let rect = crop.rect(CGRect(origin: .zero, size: area.size))
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.065))
                LensVideo(frames: lens.frames)
                    .frame(width: rect.width, height: rect.height).clipped()
                if lens.ready {
                    if grid { gridLines(rect.size).stroke(.white.opacity(0.48), lineWidth: 0.6) }
                    if let focusPoint {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(lensAccent, lineWidth: 1.6).frame(width: 64, height: 64)
                            .position(focusPoint)
                            .task(id: focusPoint) {
                                try? await Task.sleep(for: .seconds(1.4))
                                if !Task.isCancelled { withAnimation { self.focusPoint = nil } }
                            }
                    }
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            focusPoint = location
                            lens.focus(CGPoint(x: location.x / max(1, rect.width),
                                               y: location.y / max(1, rect.height)))
                        }
                        .simultaneousGesture(MagnificationGesture().onChanged { value in
                            if startZoom == nil { startZoom = lens.zoom }
                            lens.magnify((startZoom ?? 1) * value)
                        }.onEnded { _ in startZoom = nil })
                        .accessibilityHidden(true)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .position(x: area.size.width / 2, y: area.size.height / 2)
            if !lens.ready {
                if let issue = lens.issue {
                    VStack(spacing: 8) {
                        Text(issue.text).font(.subheadline).multilineTextAlignment(.center)
                        if issue == .denied {
                            Button("設定を開く") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                            .frame(minHeight: 44)
                        } else {
                            Button("もう一度試す") { lens.retry() }.frame(minHeight: 44)
                        }
                    }
                    .padding(.horizontal, 15).foregroundStyle(.white)
                    .frame(width: area.size.width, height: area.size.height)
                } else {
                    ProgressView().tint(.white).frame(width: area.size.width, height: area.size.height)
                        .accessibilityLabel("カメラの準備中")
                }
            }
        }
    }
}

private enum LensTool: String, CaseIterable {
    case styles = "フィルター", skin = "美肌", light = "明るさ", warmth = "色温度", exposure = "露出"

    var icon: String {
        switch self {
        case .styles: return "camera.filters"
        case .skin: return "sparkles"
        case .light: return "sun.max"
        case .warmth: return "thermometer.medium"
        case .exposure: return "plusminus.circle"
        }
    }
}

struct CameraScreen: View {
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var lens = LensController()
    @State private var look = LensSettings()
    @State private var grid = false
    @State private var timer = 0
    @State private var countdown = 0
    @State private var tool: LensTool?
    @State private var family = 0
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var importError = false
    @State private var finished = false

    private var working: Bool { countdown > 0 || lens.taking || importing }

    var body: some View {
        VStack(spacing: 6) {
            toolbar
            viewfinder
            if let tool, lens.ready { controls(tool) }
            buttons
            shutterRow
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.092, green: 0.067, blue: 0.08).ignoresSafeArea())
        .foregroundStyle(.white).tint(lensAccent)
        .buttonStyle(.plain)
        .onChange(of: phase, initial: true) { _, state in
            if state == .active, !finished, !importing { lens.start() }
            else { countdown = 0; lens.stop() }
        }
        .onDisappear { countdown = 0; lens.stop() }
        .onChange(of: look) { _, value in lens.update(value) }
        .onChange(of: lens.photo) { _, image in
            if let image { finish(image) }
        }
        .onChange(of: lens.ready) { _, ready in if !ready { countdown = 0 } }
        .task(id: countdown) {
            guard countdown > 0 else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, countdown > 0 else { return }
            countdown -= 1
            if countdown == 0 { lens.shutter() }
        }
        .task(id: selection) { if let selection { await load(selection) } }
        .alert("写真を読み込めませんでした", isPresented: $importError) {
            Button("閉じる", role: .cancel) { }
        }
    }

    private func finish(_ image: UIImage) {
        guard !finished else { return }
        finished = true
        lens.stop()
        onCapture(image)
    }

    private func load(_ item: PhotosPickerItem) async {
        importing = true
        countdown = 0
        lens.stop()
        if let data = try? await item.loadTransferable(type: Data.self),
           let image = await Task.detached(priority: .userInitiated, operation: {
               LensImport.image(data)
           }).value {
            guard !Task.isCancelled else { return }
            finish(UIImage(cgImage: image))
        } else if !Task.isCancelled {
            importing = false
            importError = true
            selection = nil
            if phase == .active { lens.start() }
        }
    }

    private func symbol(_ icon: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .foregroundStyle(selected ? lensAccent : Color.white)
        }
        .accessibilityLabel(label)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            symbol("xmark", "閉じる") { countdown = 0; lens.stop(); dismiss() }
            Spacer()
            if lens.hasLight {
                symbol(lens.isLit ? "flashlight.on.fill" : "flashlight.off.fill",
                       lens.isLit ? "ライトを消す" : "ライトをつける", selected: lens.isLit) { lens.toggleLight() }
            }
            symbol("grid", grid ? "グリッドを隠す" : "グリッドを表示", selected: grid) { grid.toggle() }
            Menu {
                ForEach([0, 3, 5, 10], id: \.self) { seconds in
                    Button(seconds == 0 ? "オフ" : "\(seconds) 秒") { timer = seconds }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                    if timer > 0 { Text("\(timer)").font(.caption.bold()) }
                }.frame(minWidth: 44, minHeight: 44)
                    .foregroundStyle(timer == 0 ? Color.white : lensAccent)
            }
            .accessibilityLabel(timer == 0 ? "タイマーオフ" : "タイマー \(timer) 秒")
            .disabled(working)
            Menu {
                ForEach([LensCrop.portrait, .square, .full], id: \.self) { option in
                    Button(option.rawValue) { look.crop = option }
                }
            } label: {
                Text(look.crop.rawValue).font(.subheadline.weight(.semibold))
                    .monospacedDigit().frame(minWidth: 46, minHeight: 44)
            }.accessibilityLabel("写真の比率 \(look.crop.rawValue)").disabled(working)
        }
    }

    private var viewfinder: some View {
        ZStack {
            LensPreview(lens: lens, crop: look.crop, grid: grid)
            if countdown > 0 {
                Text("\(countdown)").font(.system(size: 84, weight: .light, design: .rounded))
                    .shadow(radius: 6).monospacedDigit().contentTransition(.numericText(countsDown: true))
            } else if importing || lens.taking {
                ProgressView().controlSize(.large).tint(.white)
            } else if lens.ready {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        if look.style != 0 {
                            Text(StudioRender.filterNames[look.style])
                                .font(.caption.weight(.medium)).lineLimit(1)
                        } else {
                            Label("アプリ音なし", systemImage: "speaker.slash")
                                .font(.caption.weight(.medium))
                        }
                        if lens.maxZoom > 1.1 {
                            Divider().background(.white.opacity(0.4)).frame(height: 14)
                            Button {
                                lens.magnify(lens.zoom < min(2, lens.maxZoom) ? min(2, lens.maxZoom) : 1)
                            } label: {
                                Text(String(format: "%.1f×", lens.zoom)).monospacedDigit()
                                    .font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel("ズーム \(String(format: "%.1f", lens.zoom)) 倍")
                        }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 38)
                    .background(.black.opacity(0.55), in: Capsule()).padding(.bottom, 9)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(LensTool.allCases, id: \.self) { item in
                Button {
                    tool = tool == item ? nil : item
                    look.previewGroup = tool == .styles ? family : nil
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 19))
                        Text(item.rawValue).font(.caption2.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(item == tool ? lensAccent : Color.white.opacity(0.91))
                    .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                }
                .accessibilityAddTraits(item == tool ? .isSelected : [])
            }
        }
        .disabled(working || !lens.ready).opacity(lens.ready ? 1 : 0.4)
    }

    private var shutterRow: some View {
        HStack {
            PhotosPicker(selection: $selection, matching: .images) {
                Image(systemName: "photo.on.rectangle").font(.system(size: 23))
                    .frame(width: 52, height: 52).background(.white.opacity(0.1), in: Circle())
            }
            .accessibilityLabel("写真を選んで編集する").disabled(working)
            Spacer()
            Button {
                if countdown > 0 { countdown = 0 }
                else if timer > 0 { countdown = timer }
                else { lens.shutter() }
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 2.5).frame(width: 74, height: 74)
                    if countdown > 0 {
                        Image(systemName: "stop.fill").font(.title2).foregroundStyle(lensAccent)
                    } else {
                        Circle().fill(lensAccent).frame(width: 63, height: 63)
                    }
                }.frame(width: 84, height: 84)
            }
            .accessibilityLabel(countdown > 0 ? "タイマーを停止" : "撮影")
            .disabled(lens.taking || !lens.ready || importing).opacity(lens.ready ? 1 : 0.4)
            Spacer()
            Button { lens.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 24)).frame(width: 52, height: 52)
                    .background(.white.opacity(0.1), in: Circle())
            }.accessibilityLabel(lens.isFront ? "背面カメラに切り替え" : "前面カメラに切り替え")
                .disabled(working || !lens.canFlip || !lens.ready).opacity(lens.canFlip ? 1 : 0.4)
        }
        .padding(.horizontal, 23)
    }

    @ViewBuilder
    private func controls(_ item: LensTool) -> some View {
        VStack(spacing: 2) {
            switch item {
            case .styles:
                styleStrip
                if look.style != 0 { slider("強さ", $look.strength, 0...100, 70) }
            case .skin: slider("美肌", $look.skin, 0...100, 0)
            case .warmth: slider("色温度", $look.warmth, -100...100, 0)
            case .light: slider("明るさ", $look.light, -100...100, 0)
            case .exposure:
                if lens.biasRange.lowerBound < lens.biasRange.upperBound {
                    let bounds = Double(lens.biasRange.lowerBound)...Double(lens.biasRange.upperBound)
                    let ev = Binding<Double>(get: { Double(lens.bias) }, set: { lens.expose(Float($0)) })
                    slider("露出", ev, bounds, 0, exposure: true)
                } else {
                    Text("このカメラは露出調整に対応していません").font(.footnote)
                }
            }
        }
        .disabled(working)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ limits: ClosedRange<Double>,
                        _ reset: Double, exposure: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(title).lineLimit(1)
            Slider(value: value, in: limits, step: exposure ? 0.1 : 1)
                .accessibilityLabel(title)
                .accessibilityValue(exposure ? String(format: "%+.1f EV", value.wrappedValue) : String(Int(value.wrappedValue)))
            Text(exposure ? String(format: "%+.1f", value.wrappedValue) : String(Int(value.wrappedValue)))
                .monospacedDigit().frame(minWidth: 34)
            Button { value.wrappedValue = reset } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
            }.accessibilityLabel("\(title)をリセット")
        }.font(.footnote).padding(.leading, 8)
    }

    private var styleStrip: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(StudioRender.filterGroups.indices, id: \.self) { index in
                        Button {
                            family = index
                            look.previewGroup = index
                        } label: {
                            Text(StudioRender.filterGroups[index]).font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(index == family ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                                .foregroundStyle(index == family ? lensAccent : Color.white)
                                .frame(minHeight: 40)
                        }
                        .accessibilityAddTraits(index == family ? .isSelected : [])
                    }
                }
            }.scrollIndicators(.hidden)
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach([0] + Array((family * 6 + 1)...(family * 6 + 6)), id: \.self) { index in
                        Button { look.style = index } label: {
                            VStack(spacing: 3) {
                                ZStack {
                                    Color.white.opacity(0.13)
                                    if let sample = lens.examples[index] {
                                        Image(uiImage: sample).resizable().scaledToFill()
                                    }
                                }
                                .frame(width: 56, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(index == look.style ? lensAccent : Color.clear, lineWidth: 2)
                                }
                                Text(index == 0 ? "なし" : StudioRender.filterNames[index])
                                    .font(.caption2).lineLimit(1).minimumScaleFactor(0.65).frame(width: 59)
                            }
                        }
                        .accessibilityAddTraits(index == look.style ? .isSelected : [])
                    }
                }.padding(.horizontal, 2)
            }.scrollIndicators(.hidden).id(family)
        }
    }
}
