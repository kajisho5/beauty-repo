import SwiftUI
import AVFoundation
import CoreImage
import ImageIO
import QuartzCore

enum LensCrop: String, CaseIterable {
    case portrait = "3:4", square = "1:1", full = "9:16", barcode = "JAN"

    var ratio: CGFloat {
        switch self {
        case .portrait: return 3 / 4
        case .square: return 1
        case .full: return 9 / 16
        case .barcode: return 1.7
        }
    }

    func rect(_ bounds: CGRect) -> CGRect {
        let width = min(bounds.width, bounds.height * ratio)
        let height = width / ratio
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height).integral.intersection(bounds)
    }
}

struct LensSettings: Equatable {
    var crop: LensCrop = .portrait
    var style = 0
    var strength = 70.0
    var skin = 0.0
    var warmth = 0.0
    var light = 0.0
    var previewGroup: Int?
}

enum LensIssue: Equatable {
    case denied, unavailable, interrupted, failed

    var text: String {
        switch self {
        case .denied: return "「設定」でカメラへのアクセスを許可してください。"
        case .unavailable: return "カメラが使えません。写真からも選べます。"
        case .interrupted: return "カメラが一時停止しました。"
        case .failed: return "映像を取得できませんでした。"
        }
    }
}

enum LensEvent {
    case preview(UIImage)
    case still(UIImage)
    case code(String)
    case failure(LensIssue)
    case device(front: Bool, torch: Bool, flip: Bool, maxZoom: CGFloat, bias: ClosedRange<Float>)
    case thumbnails([Int: UIImage])
    case light(Bool)
}

/// Isolate capture configuration and expensive pixel work on separate serial queues.
/// The UI is portrait-only. Rotate and mirror the data output itself so the editor
/// receives exactly the same orientation and crop as the live view.
private final class LensDriver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    // Serialize shutdown and startup across flips, navigation and permission changes.
    private static let sessionQueue = DispatchQueue(label: "beauty.lens.session", qos: .userInitiated)
    private let control = LensDriver.sessionQueue
    private let frames = DispatchQueue(label: "beauty.lens.frames", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let scanner: Bool
    private let send: (LensEvent) -> Void
    private var camera: AVCaptureDevice?
    private var desired = false
    private var observers: [NSObjectProtocol] = []
    private var settings = LensSettings()
    private var grab: LensSettings?
    private var active = false
    private var lastTime: CFTimeInterval = 0
    private var lastScan: CFTimeInterval = 0
    private var lastGroup: Int?
    private var lastThumbs: CFTimeInterval = 0
    private var codeFound = false
    private var previewBusy = false

    init(scanner: Bool, send: @escaping (LensEvent) -> Void) {
        self.scanner = scanner
        self.send = send
        super.init()
        if scanner { settings.crop = .barcode }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                               object: session, queue: nil) { [weak self] _ in
                self?.control.async { [weak self] in
                    guard let self, self.desired else { return }
                    self.suspendFrames()
                    self.send(.failure(.interrupted))
                }
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                               object: session, queue: nil) { [weak self] _ in
                self?.recover()
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                               object: session, queue: nil) { [weak self] notice in
                if let error = notice.userInfo?[AVCaptureSessionErrorKey] as? AVError,
                   error.code == .mediaServicesWereReset {
                    self?.recover()
                } else {
                    self?.send(.failure(.failed))
                }
            }
        ]
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func recover() {
        control.async { [weak self] in
            guard let self, self.desired else { return }
            self.run()
        }
    }

    private func suspendFrames() {
        frames.async { [weak self] in
            self?.active = false
            self?.grab = nil
        }
    }

    func stop() {
        // Retain the driver until the sensor has stopped, even after dismissal.
        control.async { [self] in
            desired = false
            suspendFrames()
            setLamp(false)
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
        }
    }

    func start(front: Bool) {
        control.async { [self] in
            desired = true
            suspendFrames()
            setLamp(false)
            let position: AVCaptureDevice.Position = front ? .front : .back
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                    ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                send(.failure(.unavailable))
                return
            }
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                send(.failure(.unavailable))
                return
            }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            else if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                send(.failure(.unavailable))
                return
            }
            session.addOutput(output)
            let mirrored = device.position == .front
            if let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = mirrored
                }
            }
            session.commitConfiguration()
            camera = device
            configure { source in
                source.videoZoomFactor = max(source.minAvailableVideoZoomFactor, 1)
                if source.isFocusModeSupported(.continuousAutoFocus) { source.focusMode = .continuousAutoFocus }
                if source.isExposureModeSupported(.continuousAutoExposure) { source.exposureMode = .continuousAutoExposure }
                source.setExposureTargetBias(0, completionHandler: nil)
            }
            let opposite: AVCaptureDevice.Position = mirrored ? .back : .front
            let canFlip = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: opposite) != nil
            let bias = max(-2, device.minExposureTargetBias)...min(2, device.maxExposureTargetBias)
            send(.device(front: mirrored, torch: device.hasTorch, flip: canFlip,
                         maxZoom: min(5, device.maxAvailableVideoZoomFactor), bias: bias))
            run()
        }
    }

    private func run() {
        frames.async { [weak self] in
            self?.active = true
            self?.codeFound = false
            self?.lastGroup = nil
            self?.lastScan = 0
        }
        output.setSampleBufferDelegate(self, queue: frames)
        if !session.isRunning { session.startRunning() }
        if !session.isRunning && !session.isInterrupted { send(.failure(.failed)) }
    }

    private func configure(_ change: (AVCaptureDevice) -> Void) {
        guard let device = camera else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            change(device)
        } catch {
            send(.failure(.failed))
        }
    }

    private func setLamp(_ on: Bool) {
        guard let camera, camera.hasTorch else { return }
        configure { source in
            let mode: AVCaptureDevice.TorchMode = on ? .on : .off
            if source.isTorchModeSupported(mode), !on || source.isTorchAvailable {
                source.torchMode = mode
            }
        }
        send(.light(camera.torchMode == .on))
    }

    func lamp(_ on: Bool) {
        control.async { [weak self] in
            guard let self, self.desired else { return }
            self.setLamp(on)
        }
    }

    func zoom(_ value: CGFloat) {
        control.async { [weak self] in
            self?.configure { source in
                source.videoZoomFactor = min(source.maxAvailableVideoZoomFactor,
                                             max(source.minAvailableVideoZoomFactor, value))
            }
        }
    }

    func expose(_ value: Float) {
        control.async { [weak self] in
            self?.configure { source in
                let target = min(source.maxExposureTargetBias, max(source.minExposureTargetBias, value))
                source.setExposureTargetBias(target, completionHandler: nil)
            }
        }
    }

    func focus(_ point: CGPoint, crop: LensCrop) {
        control.async { [weak self] in
            self?.configure { source in
                let sensor = CGRect(x: 0, y: 0, width: 1080, height: 1920)
                let cropArea = crop.rect(sensor)
                let x = (point.x * cropArea.width + cropArea.minX) / sensor.width
                let y = (point.y * cropArea.height + cropArea.minY) / sensor.height
                let normalized = CGPoint(x: min(1, max(0, y)),
                                         y: min(1, max(0, source.position == .front ? x : 1 - x)))
                if source.isFocusPointOfInterestSupported, source.isFocusModeSupported(.autoFocus) {
                    source.focusPointOfInterest = normalized
                    source.focusMode = .autoFocus
                }
                if source.isExposurePointOfInterestSupported, source.isExposureModeSupported(.continuousAutoExposure) {
                    source.exposurePointOfInterest = normalized
                    source.exposureMode = .continuousAutoExposure
                }
            }
        }
    }

    func update(_ value: LensSettings) {
        frames.async { [weak self] in self?.settings = value }
    }

    func capture(_ value: LensSettings) {
        frames.async { [weak self] in self?.grab = value }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard active, !codeFound,
              grab != nil || (!previewBusy && now - lastTime > (scanner ? 0.065 : 0.042)),
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        autoreleasepool {
            lastTime = now
            let still = grab != nil
            let value = grab ?? settings
            grab = nil
            let source = CIImage(cvPixelBuffer: buffer)
            let crop = value.crop.rect(source.extent)
            let offset = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
            let raw = source.cropped(to: crop).transformed(by: offset)
            if scanner, now - lastScan > 0.24 {
                lastScan = now
                if let code = ProductJAN.read(raw) {
                    codeFound = true
                    send(.code(code))
                    return
                }
            }
            let scale: CGFloat = still ? 1 : min(1, 720 / crop.width)
            let image = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let styled = scanner ? image : StudioRender.live(image, filter: value.style, amount: value.strength,
                                                               warmth: value.warmth, light: value.light, skin: value.skin)
            guard let cg = context.createCGImage(styled, from: image.extent) else {
                if still { send(.failure(.failed)) }
                return
            }
            if still {
                active = false
                send(.still(UIImage(cgImage: cg)))
                return
            }
            previewBusy = true
            send(.preview(UIImage(cgImage: cg)))
            DispatchQueue.main.async { [weak self] in
                self?.frames.async { [weak self] in self?.previewBusy = false }
            }
            if let group = value.previewGroup,
               group != lastGroup || now - lastThumbs > 2 {
                lastGroup = group
                lastThumbs = now
                let factor = 112 / crop.width
                let tiny = raw.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
                var examples: [Int: UIImage] = [:]
                for index in [0] + Array((group * 6 + 1)...(group * 6 + 6)) where StudioRender.filterNames.indices.contains(index) {
                    let sample = StudioRender.live(tiny, filter: index, amount: 90, warmth: 0, light: 0, skin: 0)
                    if let result = context.createCGImage(sample, from: tiny.extent) { examples[index] = UIImage(cgImage: result) }
                }
                send(.thumbnails(examples))
            }
        }
    }
}

final class LensFrameStore: ObservableObject {
    @Published var image: UIImage?
}

@MainActor
final class LensController: ObservableObject {
    let frames = LensFrameStore()
    @Published var examples: [Int: UIImage] = [:]
    @Published var ready = false
    @Published var issue: LensIssue?
    @Published var isFront = false
    @Published var hasLight = false
    @Published var isLit = false
    @Published var canFlip = false
    @Published var maxZoom: CGFloat = 1
    @Published var zoom: CGFloat = 1
    @Published var bias: Float = 0
    @Published var biasRange: ClosedRange<Float> = -2...2
    @Published var photo: UIImage?
    @Published var code: String?
    @Published var taking = false
    private let scanner: Bool
    private var wantsCamera = false
    private var currentID = UUID()
    private var driver: LensDriver?
    private var adjustment = LensSettings()

    init(scanner: Bool = false) {
        self.scanner = scanner
        if scanner { adjustment.crop = .barcode }
    }

    func start() {
        guard !wantsCamera else { return }
        wantsCamera = true
        issue = nil
        let request = UUID()
        currentID = request
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: open(request)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.currentID == request, self.wantsCamera else { return }
                    if allowed { self.open(request) }
                    else { self.issue = .denied }
                }
            }
        default: issue = .denied
        }
    }

    private func open(_ request: UUID) {
        let camera = LensDriver(scanner: scanner) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wantsCamera, self.currentID == request else { return }
                self.receive(event)
            }
        }
        driver = camera
        camera.update(adjustment)
        camera.start(front: isFront)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.currentID == request, self.wantsCamera,
                  !self.ready, self.issue == nil else { return }
            self.issue = .failed
        }
    }

    private func receive(_ event: LensEvent) {
        switch event {
        case .failure(let reason):
            ready = false
            taking = false
            issue = reason
        case .preview(let image):
            if !ready { ready = true; issue = nil }
            frames.image = image
        case .still(let image):
            stop()
            photo = image
        case .code(let value):
            stop()
            code = value
        case .device(let front, let torch, let flip, let maximum, let range):
            isFront = front
            canFlip = flip
            hasLight = torch
            maxZoom = maximum
            biasRange = range
            bias = 0
            zoom = 1
        case .light(let lit): isLit = lit
        case .thumbnails(let images): examples = images
        }
    }

    func stop() {
        wantsCamera = false
        currentID = UUID()
        driver?.stop()
        driver = nil
        ready = false
        taking = false
        isLit = false
        frames.image = nil
        examples = [:]
    }

    func retry() { stop(); start() }
    func flip() { isFront.toggle(); retry() }
    func toggleLight() { driver?.lamp(!isLit) }
    func update(_ value: LensSettings) { adjustment = value; driver?.update(value) }
    func focus(_ point: CGPoint) { driver?.focus(point, crop: adjustment.crop) }
    func expose(_ value: Float) { bias = value; driver?.expose(value) }
    func magnify(_ value: CGFloat) {
        zoom = max(1, min(maxZoom, value))
        driver?.zoom(zoom)
    }

    func shutter() {
        guard ready, !taking else { return }
        taking = true
        driver?.capture(adjustment)
        let request = currentID
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, self.currentID == request, self.taking else { return }
            self.stop()
            self.issue = .failed
        }
    }
}

enum LensImport {
    static func image(_ data: Data, limit: Int = 4096) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
