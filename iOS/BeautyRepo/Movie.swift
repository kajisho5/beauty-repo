import SwiftUI
import PhotosUI
import Photos
import AVKit
import AVFoundation
import CoreImage
import CoreTransferable
import UniformTypeIdentifiers

private final class FilmTemporary: @unchecked Sendable {
    let url: URL
    init(ext: String) {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("BeautyRepo-\(UUID().uuidString)").appendingPathExtension(ext)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

private struct FilmSource: Transferable {
    let file: FilmTemporary

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.file.url)
        } importing: { received in
            let ext = received.file.pathExtension.lowercased()
            let copy = FilmTemporary(ext: ["mov", "mp4", "m4v"].contains(ext) ? ext : "mov")
            try FileManager.default.copyItem(at: received.file, to: copy.url)
            return FilmSource(file: copy)
        }
    }
}

private struct FilmGrade: Equatable {
    var style = 0
    var strength = 75.0
    var warmth = 0.0
    var light = 0.0
    var skin = 0.0

    func render(_ input: CIImage) -> CIImage {
        StudioRender.live(input, filter: style, amount: strength, warmth: warmth, light: light, skin: skin)
            .cropped(to: input.extent)
    }
}

private enum FilmFailure: Error {
    case unreadable, export
}

@MainActor
private final class FilmEditor: ObservableObject {
    @Published var grade = FilmGrade()
    @Published var start = 0.0
    @Published var length = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var exporting = false
    @Published private(set) var saving = false
    @Published private(set) var loading = false
    @Published private(set) var output: FilmTemporary?
    @Published private(set) var saved = false
    @Published var problem: String?
    let player = AVPlayer()
    private var source: FilmSource?
    private var asset: AVURLAsset?
    private var track: AVAssetTrack?
    private var trackRange = CMTimeRange.invalid
    private var rotation = CGAffineTransform.identity
    private var exporter: AVAssetExportSession?
    private var previewWork: Task<Void, Never>?

    var minimum: Double { min(duration, 0.5) }
    var maximum: Double { min(30, max(minimum, duration - start)) }
    var busy: Bool { loading || saving || exporting }

    func load(_ picked: PhotosPickerItem) async {
        loading = true
        player.pause()
        defer { loading = false }
        do {
            guard let source = try await picked.loadTransferable(type: FilmSource.self) else { throw FilmFailure.unreadable }
            let movie = AVURLAsset(url: source.file.url)
            guard let video = try await movie.loadTracks(withMediaType: .video).first else { throw FilmFailure.unreadable }
            let range = try await video.load(.timeRange)
            let transform = try await video.load(.preferredTransform)
            guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw FilmFailure.unreadable }
            try Task.checkCancellation()
            self.source = source
            asset = movie
            track = video
            trackRange = range
            rotation = transform
            duration = range.duration.seconds
            start = 0
            length = min(30, duration)
            grade = FilmGrade()
            refresh()
        } catch {
            if !Task.isCancelled { problem = "動画を開けませんでした。写真アプリから別の動画を選んでください。" }
        }
    }

    func moveStart(_ seconds: Double) {
        start = min(max(0, seconds), max(0, duration - minimum))
        length = min(length, maximum)
        refresh()
    }

    func moveLength(_ seconds: Double) {
        length = min(maximum, max(minimum, seconds))
        refresh()
    }

    // A fresh video-only composition strips all source audio and preserves
    // portrait orientation. Both preview and final export use this same path.
    private func clip() throws -> (AVMutableComposition, AVVideoComposition) {
        guard let track else { throw FilmFailure.unreadable }
        let video = AVMutableComposition()
        guard let destination = video.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw FilmFailure.unreadable
        }
        let first = CMTimeAdd(trackRange.start, CMTime(seconds: start, preferredTimescale: 60_000))
        let interval = CMTimeRange(start: first, duration: CMTime(seconds: min(length, 30), preferredTimescale: 60_000))
        let selected = CMTimeRangeGetIntersection(interval, otherRange: trackRange)
        guard selected.duration.seconds > 0 else { throw FilmFailure.unreadable }
        try destination.insertTimeRange(selected, of: track, at: .zero)
        destination.preferredTransform = rotation
        let look = grade
        let filters = AVVideoComposition(asset: video, applyingCIFiltersWithHandler: { request in
            let rendered = look.render(request.sourceImage)
            request.finish(with: rendered, context: StudioRender.context)
        })
        return (video, filters)
    }

    func refresh() {
        output = nil
        saved = false
        previewWork?.cancel()
        player.pause()
        previewWork = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled, let self else { return }
            do {
                let (video, filters) = try self.clip()
                let item = AVPlayerItem(asset: video)
                item.videoComposition = filters
                self.player.replaceCurrentItem(with: item)
            } catch { self.problem = "この範囲を再生できません。開始位置を調整してください。" }
        }
    }

    func play() {
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    func export() {
        guard !busy else { return }
        player.pause()
        do {
            let (video, filters) = try clip()
            let preset = AVAssetExportPresetHighestQuality
            guard let session = AVAssetExportSession(asset: video, presetName: preset) else { throw FilmFailure.export }
            session.videoComposition = filters
            let type: AVFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
            guard session.supportedFileTypes.contains(type) else { throw FilmFailure.export }
            let result = FilmTemporary(ext: type == .mp4 ? "mp4" : "mov")
            session.outputFileType = type
            session.outputURL = result.url
            session.shouldOptimizeForNetworkUse = true
            exporter = session
            exporting = true
            session.exportAsynchronously { [weak self, weak session] in
                DispatchQueue.main.async {
                    guard let self, let session, self.exporter === session else { return }
                    self.exporting = false
                    self.exporter = nil
                    if session.status == .completed {
                        self.output = result
                        self.player.replaceCurrentItem(with: AVPlayerItem(url: result.url))
                    } else if session.status != .cancelled {
                        self.problem = "動画を書き出せませんでした。空き容量を確認するか、短い範囲でお試しください。"
                    }
                }
            }
        } catch {
            problem = "この動画を書き出せません。別の範囲か動画をお試しください。"
        }
    }

    func save() async {
        guard let output, !busy, !saved else { return }
        saving = true
        defer { saving = false }
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            problem = "「設定」で写真への追加を許可するか、「共有」からファイルに保存してください。"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: output.url, options: nil)
            }
            saved = true
        } catch {
            problem = "写真に保存できませんでした。「共有」からファイルにも保存できます。"
        }
    }

    func cancel() { exporter?.cancelExport() }
    func stop() { player.pause(); previewWork?.cancel(); cancel() }
}

struct MovieView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var editor = FilmEditor()
    @State private var selection: PhotosPickerItem?
    @State private var adjustment = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    if editor.duration > 0 {
                        preview
                        trimControls.disabled(editor.busy)
                        styleControls.disabled(editor.busy)
                        exportControls
                    } else if !editor.loading {
                        intro
                    }
                    if editor.loading { ProgressView("動画を読み込んでいます…").frame(maxWidth: .infinity) }
                }
                .padding(18)
            }
            .background(JournalPalette.paper)
            .navigationTitle("動画を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { CloseFlow().disabled(editor.exporting || editor.saving) }
                if editor.duration > 0 {
                    ToolbarItem(placement: .topBarTrailing) {
                        PhotosPicker("選び直す", selection: $selection, matching: .videos)
                            .disabled(editor.busy)
                    }
                }
            }
        }
        .task(id: selection) {
            if let selection {
                await editor.load(selection)
                if !Task.isCancelled { self.selection = nil }
            }
        }
        .onChange(of: editor.grade) { _, _ in editor.refresh() }
        .onChange(of: phase) { _, state in if state != .active { editor.player.pause() } }
        .onDisappear { editor.stop() }
        .alert("動画の編集", isPresented: Binding(get: { editor.problem != nil }, set: { if !$0 { editor.problem = nil } })) {
            Button("閉じる", role: .cancel) { editor.problem = nil }
        } message: { Text(editor.problem ?? "") }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack").font(.system(size: 45, weight: .light))
                .foregroundStyle(JournalPalette.rose).frame(width: 99, height: 99)
                .background(JournalPalette.petal, in: Circle())
            Text("光の変化も、色の記録に。").font(Ink.heading(21))
            Text("リップのツヤやラメのきらめきを、最大30秒の\n無音クリップに。元の動画はそのまま残ります。")
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(5)
                .multilineTextAlignment(.center)
            PhotosPicker(selection: $selection, matching: .videos) {
                Label("動画を選ぶ", systemImage: "video")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(JournalPalette.rose, in: RoundedRectangle(cornerRadius: 16))
            }.padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.top, 58)
    }

    private var preview: some View {
        VStack(spacing: 9) {
            VideoPlayer(player: editor.player)
                .frame(height: 270).clipShape(RoundedRectangle(cornerRadius: 19))
            HStack {
                Label("音声なし", systemImage: "speaker.slash").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button { editor.play() } label: {
                    Label("最初から再生", systemImage: "play.circle")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }
        }
    }

    private var trimControls: some View {
        VStack(spacing: 8) {
            HStack {
                Label("切り抜く範囲", systemImage: "scissors").font(.headline)
                Spacer()
                Text(String(format: "%.1f 〜 %.1f 秒", editor.start, editor.start + editor.length))
                    .monospacedDigit().font(.footnote).foregroundStyle(.secondary)
            }
            if editor.duration > editor.minimum {
                HStack {
                    Text("開始").font(.subheadline)
                    Slider(value: Binding(get: { editor.start }, set: { editor.moveStart($0) }),
                           in: 0...(editor.duration - editor.minimum)).accessibilityLabel("開始位置")
                        .accessibilityValue(String(format: "%.1f 秒", editor.start))
                }
            }
            HStack {
                Text("長さ").font(.subheadline)
                if editor.maximum > editor.minimum {
                    Slider(value: Binding(get: { editor.length }, set: { editor.moveLength($0) }),
                           in: editor.minimum...editor.maximum)
                        .accessibilityLabel("長さ").accessibilityValue(String(format: "%.1f 秒", editor.length))
                } else { Spacer() }
                Text(String(format: "%.1f 秒", editor.length)).monospacedDigit().font(.footnote)
            }
        }
        .padding(15).background(.white, in: RoundedRectangle(cornerRadius: 17))
    }

    private var styleControls: some View {
        VStack(spacing: 13) {
            HStack {
                Text("フィルター").font(.headline)
                Spacer()
                Menu {
                    Button("オリジナル") { editor.grade.style = 0 }
                    ForEach(StudioRender.filterGroups.indices, id: \.self) { index in
                        Menu(StudioRender.filterGroups[index]) {
                            ForEach((index * 6 + 1)..<(index * 6 + 7), id: \.self) { preset in
                                Button(StudioRender.filterNames[preset]) { editor.grade.style = preset }
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text(StudioRender.filterNames[editor.grade.style])
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }
            Picker("調整", selection: $adjustment) {
                Text("強さ").tag(0)
                Text("美肌").tag(1)
                Text("明るさ").tag(2)
                Text("色温度").tag(3)
            }.pickerStyle(.segmented)
            switch adjustment {
            case 1: adjustmentSlider("美肌", $editor.grade.skin, 0...100)
            case 2: adjustmentSlider("明るさ", $editor.grade.light, -100...100)
            case 3: adjustmentSlider("色温度", $editor.grade.warmth, -100...100)
            default:
                if editor.grade.style != 0 {
                    adjustmentSlider("強さ", $editor.grade.strength, 0...100)
                } else {
                    Text("フィルターを選ぶと強さを調整できます。")
                        .font(.footnote).foregroundStyle(.secondary).frame(minHeight: 34)
                }
            }
        }
        .padding(15).background(.white, in: RoundedRectangle(cornerRadius: 17))
    }

    private func adjustmentSlider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 11) {
            Slider(value: value, in: range, step: 1)
                .accessibilityLabel(title)
                .accessibilityValue(String(Int(value.wrappedValue)))
            Text("\(Int(value.wrappedValue))").font(.subheadline.monospacedDigit()).frame(minWidth: 34)
        }
    }

    @ViewBuilder
    private var exportControls: some View {
        if editor.exporting {
            HStack {
                ProgressView("書き出し中…")
                Spacer()
                Button("中止", role: .cancel) { editor.cancel() }.frame(minHeight: 44)
            }
        } else if let result = editor.output {
            HStack(spacing: 14) {
                Button {
                    Task { await editor.save() }
                } label: {
                    Label(editor.saved ? "保存済み" : "写真に保存", systemImage: editor.saved ? "checkmark" : "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(JournalPalette.petal, in: RoundedRectangle(cornerRadius: 15))
                }.disabled(editor.saved || editor.busy)
                ShareLink(item: result.url) {
                    Label("共有", systemImage: "square.and.arrow.up")
                        .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 52)
                        .background(JournalPalette.rose, in: RoundedRectangle(cornerRadius: 15))
                }.disabled(editor.busy)
            }.font(.subheadline.weight(.semibold))
        } else {
            Button { editor.export() } label: {
                Label("無音で書き出す", systemImage: "film")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(JournalPalette.rose, in: RoundedRectangle(cornerRadius: 16))
            }.disabled(editor.busy)
        }
    }
}
