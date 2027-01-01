import UIKit
import CoreImage
import ImageIO

// Each editor serializes its own work. Vision runs once per source, never per shade or slider event.
actor StudioSession {
    private let image: UIImage
    private var original: CIImage?
    private var preview: CIImage?
    private var thumb: CIImage?
    private var faces: [StudioFace] = []
    private(set) var usedCalibration = false
    private var thumbs = [Int: UIImage]()
    private var beforeCrop: StudioSettings?
    private var croppedOriginal: UIImage?

    init(image: UIImage) { self.image = image }

    func prepare() -> Int {
        if preview != nil { return faces.count }
        let orientation: CGImagePropertyOrientation
        switch image.imageOrientation {
        case .up: orientation = .up
        case .down: orientation = .down
        case .left: orientation = .left
        case .right: orientation = .right
        case .downMirrored: orientation = .downMirrored
        case .upMirrored: orientation = .upMirrored
        case .leftMirrored: orientation = .leftMirrored
        case .rightMirrored: orientation = .rightMirrored
        @unknown default: orientation = .up
        }
        guard let raw = image.cgImage.map({ CIImage(cgImage: $0) }) ?? image.ciImage else { return 0 }
        let upright = raw.oriented(orientation)
        let source = upright.transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
        let longest = max(source.extent.width, source.extent.height)
        guard longest > 0, longest.isFinite else { return 0 }
        func resize(_ maxSide: CGFloat) -> CIImage {
            let scale = min(1, maxSide / longest)
            guard scale < 1 else { return source }
            let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let flattened = StudioRender.context.createCGImage(scaled, from: scaled.extent.integral) else { return scaled }
            return CIImage(cgImage: flattened)
        }
        original = resize(3600)
        let small = resize(1080)
        preview = small
        thumb = resize(180)
        faces = StudioFace.detect(small)
        if image === DemoArt.photos[0], faces.first.map(StudioFace.alignsWithPracticePortrait) != true {
            faces = [.practice]
            usedCalibration = true
        }
        return faces.count
    }

    private func raster(_ source: CIImage) -> UIImage? {
        guard let cg = StudioRender.context.createCGImage(source, from: source.extent.integral) else { return nil }
        return UIImage(cgImage: cg)
    }

    func thumbnail(_ id: Int) -> UIImage? {
        if let cached = thumbs[id] { return cached }
        guard !Task.isCancelled, let thumb else { return nil }
        let image = StudioRender.live(thumb, filter: id, amount: 100, warmth: 0, light: 0, skin: 0)
        let result = raster(image)
        thumbs[id] = result
        return result
    }

    func before(_ s: StudioSettings) -> UIImage? {
        guard let preview else { return nil }
        var key = StudioSettings()
        key.crop = s.crop
        key.cropX = s.cropX
        key.cropY = s.cropY
        key.mirror = s.mirror
        key.turns = s.turns
        key.zoom = s.zoom
        if beforeCrop != key {
            beforeCrop = key
            croppedOriginal = raster(StudioRender.crop(preview, key))
        }
        return croppedOriginal
    }

    func render(_ s: StudioSettings, anchors: [CGPoint] = [], full: Bool = false) -> UIImage? {
        guard !Task.isCancelled, let source = full ? original : preview else { return nil }
        let manual = StudioFace(anchors: anchors, size: source.extent.size)
        let selected = faces.indices.contains(s.selectedFace) ? faces[s.selectedFace] : nil
        return autoreleasepool {
            let filtered = StudioRender.photo(source, settings: s, face: manual ?? selected)
            guard !Task.isCancelled else { return nil }
            return raster(filtered)
        }
    }

    func contactSheet(_ items: [UIImage], names: [String]) -> UIImage? {
        guard items.count == 4, names.count == 4 else { return nil }
        let aspect = items[0].size.width / max(1, items[0].size.height)
        let tile = CGSize(width: 1000 * min(1, aspect), height: 1000 * min(1, 1 / aspect))
        let canvas = CGSize(width: tile.width * 2 + 30, height: tile.height * 2 + 150)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: canvas, format: format).image { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: canvas))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            for i in 0..<4 {
                let x = CGFloat(i % 2) * (tile.width + 10) + 10
                let y = CGFloat(i / 2) * (tile.height + 70) + 10
                items[i].draw(in: CGRect(origin: CGPoint(x: x, y: y), size: tile))
                let caption = CGRect(x: x, y: y + tile.height + 9, width: tile.width, height: 50)
                let font = UIFont.systemFont(ofSize: min(32, tile.width / 10), weight: .medium)
                (names[i] as NSString).draw(in: caption, withAttributes: [
                    .font: font, .paragraphStyle: style, .foregroundColor: UIColor(red: 0.3, green: 0.17, blue: 0.19, alpha: 1)
                ])
            }
        }
    }
}
