import UIKit
import CoreImage
import Vision

// All coordinates refer to the oriented image, never the preview's aspect-fit bounds.
// Geometry exists for this edit only, and is never included in a photo or a saved preset.
struct StudioFace {
    let box: CGRect
    let eyes: [[CGPoint]]
    let brows: [[CGPoint]]
    let outer: [CGPoint]
    let inner: [CGPoint]
    let nose: [CGPoint]
    let jaw: [CGPoint]

    init?(_ face: VNFaceObservation) {
        guard let points = face.landmarks, face.boundingBox.width > 0.02 else { return nil }
        func read(_ part: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            part?.normalizedPoints ?? []
        }
        let pair = [read(points.leftEye), read(points.rightEye)]
        guard pair.allSatisfy({ $0.count >= 4 }) else { return nil }
        box = face.boundingBox
        eyes = pair.sorted { $0.studioMid.x < $1.studioMid.x }
        brows = [read(points.leftEyebrow), read(points.rightEyebrow)].sorted { $0.studioMid.x < $1.studioMid.x }
        outer = read(points.outerLips)
        inner = read(points.innerLips)
        nose = read(points.nose)
        jaw = read(points.faceContour)
    }

    static func detect(_ image: CIImage) -> [StudioFace] {
        let request = VNDetectFaceLandmarksRequest()
        do {
            try VNImageRequestHandler(ciImage: image, orientation: .up, options: [:]).perform([request])
            return (request.results ?? []).compactMap(StudioFace.init).sorted { $0.box.width > $1.box.width }
        } catch { return [] }
    }

    // When Vision cannot locate a face, three user-selected positions define
    // a local coordinate frame. These strokes are adjustable and explicitly manual.
    init?(anchors: [CGPoint], size: CGSize) {
        guard anchors.count == 3, size.width > 0, size.height > 0 else { return nil }
        let left = anchors[0], right = anchors[1], mouth = anchors[2]
        let w = (right.x - left.x) / 0.42
        let eyeline = (left.y + right.y) / 2
        let h = (eyeline - mouth.y) / 0.38
        guard w > 0.06, h > 0.06, w < 4, h < 4 else { return nil }
        let rect = CGRect(x: (left.x + right.x - w) / 2, y: eyeline - 0.63 * h, width: w, height: h)
        let angle = atan2((right.y - left.y) * size.height, (right.x - left.x) * size.width)
        func normal(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - rect.minX) / w, y: (point.y - rect.minY) / h)
        }
        func point(_ c: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            let ratio = w * size.width / (h * size.height)
            return CGPoint(x: c.x + dx * cos(angle) - dy * sin(angle) / ratio,
                           y: c.y + dy * cos(angle) + dx * sin(angle) * ratio)
        }
        func ellipse(_ c: CGPoint, _ rw: CGFloat, _ rh: CGFloat) -> [CGPoint] {
            (0..<20).map { i in
                let a = CGFloat(i) * CGFloat.pi / 10
                return point(c, cos(a) * rw, sin(a) * rh)
            }
        }
        box = rect
        eyes = [left, right].map { ellipse(normal($0), 0.115, 0.034) }
        brows = [left, right].map { eye in
            let center = normal(eye)
            return [point(center, -0.13, 0.09), point(center, 0, 0.115), point(center, 0.13, 0.095)]
        }
        let lipCenter = normal(mouth)
        outer = ellipse(lipCenter, 0.16, 0.045)
        inner = ellipse(lipCenter, 0.135, 0.007)
        nose = [point(lipCenter, 0, 0.15)]
        jaw = []
    }

    func render(_ input: CIImage, settings s: StudioSettings) -> CIImage {
        let area = input.extent
        let rect = CGRect(x: area.minX + box.minX * area.width, y: area.minY + box.minY * area.height,
                          width: box.width * area.width, height: box.height * area.height)
        guard let canvas = StudioCanvas(face: self, rect: rect) else { return input }
        let amount = s.faceAmount / 100
        let skin = s.skin.map { $0 * amount / 100 }
        var image = input
        if skin[0...3].contains(where: { $0 > 0 }) || skin[5] > 0 {
            if let mask = canvas.complexionMask() {
                var smoother = input
                if skin[0] > 0 { smoother = StudioRender.soften(input, amount: skin[0] * 100) }
                smoother = StudioRender.balance(smoother, red: -skin[2] * 0.18 - skin[3] * 0.08,
                                                green: skin[2] * 0.06, blue: skin[2] * 0.03 + skin[3] * 0.28)
                if skin[1] > 0 {
                    smoother = smoother.applyingFilter("CIExposureAdjust", parameters: ["inputEV": skin[1] * 0.48])
                }
                if skin[5] > 0 {
                    smoother = smoother.applyingFilter("CIHighlightShadowAdjust", parameters: [
                        "inputHighlightAmount": 1 - skin[5] * 0.88, "inputShadowAmount": 0
                    ])
                }
                let gate = StudioRender.skinGate(input)
                let black = CIImage(color: .black).cropped(to: area)
                let masked = mask.composited(over: black)
                    .applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": gate])
                    .cropped(to: area)
                image = smoother.applyingFilter("CIBlendWithMask", parameters: [
                    "inputMaskImage": masked, "inputBackgroundImage": input
                ]).cropped(to: area)
            }
        }
        if skin[7] > 0, let mask = canvas.eyeMask() {
            let sharper = image.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": skin[7] * 1.35])
            image = sharper.applyingFilter("CIBlendWithMask", parameters: [
                "inputMaskImage": mask, "inputBackgroundImage": image
            ]).cropped(to: area)
        }
        if let pigment = canvas.paint(s, skin: skin) {
            // Preserve skin detail and the luminance of the original lips under the tint.
            let hue = pigment.applyingFilter("CIColorBlendMode", parameters: ["inputBackgroundImage": image])
            image = pigment.composited(over: image).applyingFilter("CIDissolveTransition", parameters: [
                "inputTargetImage": hue, "inputTime": 0.44
            ]).cropped(to: area)
        }

        func warp(_ p: CGPoint, _ radius: CGFloat, _ strength: Double) {
            guard strength != 0 else { return }
            let center = CIVector(x: rect.minX + rect.width * p.x, y: rect.minY + rect.height * p.y)
            image = image.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
                "inputCenter": center, "inputRadius": radius * rect.width, "inputScale": strength * amount / 100
            ]).cropped(to: area)
        }
        for eye in eyes { warp(eye.studioMid, 0.21, s.shapes[0] * 0.16) }
        if !nose.isEmpty { warp(nose.studioMid, 0.16, -s.shapes[1] * 0.14) }
        for x: CGFloat in [0.16, 0.84] {
            warp(CGPoint(x: x, y: 0.29), 0.32, -s.shapes[2] * 0.135)
        }
        return image
    }
}

private extension Array where Element == CGPoint {
    var studioMid: CGPoint {
        guard !isEmpty else { return .zero }
        return CGPoint(x: map(\.x).reduce(0, +) / CGFloat(count), y: map(\.y).reduce(0, +) / CGFloat(count))
    }
    var studioBounds: CGRect {
        guard let first else { return .zero }
        var x1 = first.x, y1 = first.y, x2 = first.x, y2 = first.y
        for point in self {
            x1 = Swift.min(x1, point.x)
            y1 = Swift.min(y1, point.y)
            x2 = Swift.max(x2, point.x)
            y2 = Swift.max(y2, point.y)
        }
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

private final class StudioCanvas {
    let face: StudioFace
    let rect: CGRect
    let g: CGContext
    let side: CGFloat
    let scale: CGFloat
    let pad: CGFloat = 0.2

    init?(face: StudioFace, rect: CGRect) {
        self.face = face
        self.rect = rect
        let side = min(1440, max(256, ceil(max(rect.width, rect.height) * 1.4)))
        self.side = side
        scale = side / 1.4
        guard let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g = context
        g.scaleBy(x: scale, y: scale)
        g.translateBy(x: pad, y: pad)
        g.setLineCap(.round)
        g.setLineJoin(.round)
    }

    private var canvasBounds: CGRect {
        CGRect(x: -pad, y: -pad, width: 1.4, height: 1.4)
    }

    private func picture(_ blur: CGFloat) -> CIImage? {
        guard let cg = g.makeImage() else { return nil }
        let scaled = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: rect.width / scale, y: rect.height / scale))
        let moved = scaled.transformed(by: CGAffineTransform(translationX: rect.minX - rect.width * pad,
                                                             y: rect.minY - rect.height * pad))
        return moved.applyingGaussianBlur(sigma: max(0.55, rect.width * blur))
    }

    private func contour(_ points: [CGPoint], closed: Bool = true) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        if closed, let last = points.last {
            path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        } else {
            path.move(to: first)
        }
        for (i, point) in points.enumerated() {
            let next = i + 1 < points.count ? points[i + 1] : closed ? first : point
            let mid = CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2)
            path.addQuadCurve(to: mid, control: point)
        }
        if closed { path.closeSubpath() }
        return path
    }

    private func head() {
        if face.jaw.count > 6 {
            var outline = face.jaw
            let reverse = (outline.first?.x ?? 0) > (outline.last?.x ?? 1)
            let forehead = [CGPoint(x: 0.85, y: 0.90), CGPoint(x: 0.50, y: 1.03), CGPoint(x: 0.15, y: 0.90)]
            outline += reverse ? Array(forehead.reversed()) : forehead
            g.addPath(contour(outline))
        } else {
            g.addEllipse(in: CGRect(x: 0.055, y: 0, width: 0.89, height: 0.97))
        }
    }

    private func cutFeatures() {
        g.setBlendMode(.clear)
        for points in face.eyes + face.brows + [face.outer] where !points.isEmpty {
            g.addPath(contour(points))
            g.setLineWidth(0.037)
            g.drawPath(using: .fillStroke)
        }
        g.setBlendMode(.normal)
    }

    func complexionMask() -> CIImage? {
        g.clear(canvasBounds)
        g.setFillColor(UIColor.white.cgColor)
        head()
        g.fillPath()
        cutFeatures()
        return picture(0.025)
    }

    func eyeMask() -> CIImage? {
        g.clear(canvasBounds)
        g.setFillColor(UIColor.white.cgColor)
        for eye in face.eyes {
            g.addPath(contour(eye))
            g.fillPath()
        }
        return picture(0.012)
    }

    private func color(_ code: Int, _ alpha: Double) -> CGColor {
        UIColor(red: CGFloat((code >> 16) & 255) / 255, green: CGFloat((code >> 8) & 255) / 255,
                blue: CGFloat(code & 255) / 255, alpha: min(1, max(0, alpha))).cgColor
    }

    private func feather(_ center: CGPoint, _ w: CGFloat, _ h: CGFloat, _ angle: CGFloat,
                         _ code: Int, _ alpha: Double) {
        guard alpha > 0, w > 0, h > 0 else { return }
        let colors = [color(code, alpha), color(code, alpha * 0.52), color(code, 0)]
        let stops: [CGFloat] = [0, 0.52, 1]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray, locations: stops) else { return }
        g.saveGState()
        g.translateBy(x: center.x, y: center.y)
        g.rotate(by: angle)
        g.scaleBy(x: w, y: h)
        g.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero,
                             endRadius: 1, options: [])
        g.restoreGState()
    }

    private func adjusted(_ layer: StudioPigment, near point: CGPoint, _ draw: () -> Void) {
        g.saveGState()
        g.translateBy(x: point.x + layer.x / 1200, y: point.y - layer.y / 1200)
        let size = 1 + layer.size / 250
        g.scaleBy(x: size, y: size)
        g.translateBy(x: -point.x, y: -point.y)
        draw()
        g.restoreGState()
    }

    private func line(_ points: [CGPoint], width: CGFloat, code: Int, alpha: Double) {
        guard points.count > 1 && alpha > 0 else { return }
        g.setStrokeColor(color(code, alpha))
        g.setLineWidth(width)
        g.addPath(contour(points, closed: false))
        g.strokePath()
    }

    private func colorEyes(_ s: StudioSettings, _ skin: [Double], _ i: Int) {
        let eye = face.eyes[i]
        let p = eye.studioMid
        let bounds = eye.studioBounds
        let w = max(0.09, bounds.width)
        let direction: CGFloat = i == 0 ? -1 : 1
        let left = face.eyes[0].studioMid
        let right = face.eyes[1].studioMid
        let angle = atan2(right.y - left.y, right.x - left.x)
        let upper = eye.filter { ($0.y - p.y) * cos(angle) >= ($0.x - p.x) * sin(angle) - 0.003 }
            .sorted { $0.x < $1.x }
        let lid = CGPoint(x: p.x - sin(angle) * 0.05, y: p.y + cos(angle) * 0.05)
        let under = CGPoint(x: p.x + sin(angle) * 0.049, y: p.y - cos(angle) * 0.049)
        let cheek = CGPoint(x: p.x + direction * 0.05 + sin(angle) * 0.17, y: p.y - cos(angle) * 0.17)
        let levels = s.makeup
        let amounts = levels.map { $0.amount * s.faceAmount / 10000 }
        let shadow = levels[1]
        adjusted(shadow, near: p) {
            g.addRect(canvasBounds)
            g.addPath(contour(eye))
            g.clip(using: .evenOdd)
            feather(lid, w * 0.80, w * 0.42, angle, shadow.rgb, amounts[1] * (shadow.finish == 2 ? 0.93 : 0.72))
            line(upper, width: 0.021, code: shadow.rgb, alpha: 0.26 * amounts[1])
            if shadow.finish == 1 { feather(lid, 0.063, 0.027, angle, 0xFFF4E3, amounts[1] * 0.32) }
        }
        adjusted(levels[2], near: cheek) {
            feather(cheek, 0.205, 0.118, angle + direction * 0.26, levels[2].rgb, amounts[2] * (levels[2].finish == 2 ? 0.77 : 0.57))
            if levels[2].finish == 1 { feather(cheek, 0.096, 0.06, angle, 0xFFF5DA, amounts[2] * 0.16) }
        }
        feather(cheek, 0.17, 0.125, angle, 0xF27E89, skin[8] * 0.35)
        feather(under, w * 0.70, 0.067, angle, 0xFFE3C6, skin[6] * 0.33)
        adjusted(levels[3], near: p) {
            var edges = upper
            if let outer = (i == 0 ? edges.first : edges.last) {
                let end = CGPoint(x: outer.x + direction * 0.039, y: outer.y + 0.012)
                if i == 0 { edges.insert(end, at: 0) } else { edges.append(end) }
            }
            line(edges, width: 0.010, code: levels[3].rgb, alpha: amounts[3] * 0.88)
        }
        let brow = face.brows[i].sorted { $0.x < $1.x }
        adjusted(levels[4], near: brow.studioMid) {
            line(brow, width: 0.022, code: levels[4].rgb, alpha: amounts[4] * 0.49)
            line(brow, width: 0.012, code: levels[4].rgb, alpha: amounts[4] * 0.27)
        }
        adjusted(levels[5], near: p) {
            line(upper, width: 0.012, code: levels[5].rgb, alpha: amounts[5] * 0.72)
            for (a, b) in zip(upper, upper.dropFirst()) {
                for t: CGFloat in [0, 0.35, 0.70] {
                    let x = a.x * (1 - t) + b.x * t
                    let y = a.y * (1 - t) + b.y * t
                    let tip = CGPoint(x: x + (x - p.x) * 0.09, y: y + (t == 0 ? 0.021 : 0.014))
                    line([CGPoint(x: x, y: y), tip], width: 0.004, code: levels[5].rgb, alpha: amounts[5] * 0.60)
                }
            }
        }
        adjusted(levels[6], near: under) {
            feather(under, w * 0.53, w * 0.105, angle, levels[6].rgb, amounts[6] * 0.56)
        }
        let high = CGPoint(x: cheek.x + direction * 0.026, y: cheek.y + 0.053)
        adjusted(levels[8], near: high) {
            feather(high, 0.136, 0.045, angle + direction * 0.26, levels[8].rgb, amounts[8] * 0.45)
        }
        feather(high, 0.15, 0.066, angle, 0xFFF1DF, skin[4] * 0.30 + skin[10] * 0.26)
        let low = CGPoint(x: cheek.x + direction * 0.066, y: cheek.y - 0.12)
        adjusted(levels[9], near: low) {
            feather(low, 0.16, 0.099, angle + direction * 0.52, levels[9].rgb, amounts[9] * 0.42)
        }
        feather(low, 0.17, 0.14, angle + direction * 0.63, 0x744431, skin[11] * 0.25)
    }

    func paint(_ s: StudioSettings, skin: [Double]) -> CIImage? {
        guard s.makeup.contains(where: { $0.amount > 0 }) || skin[4] > 0 || skin[6] > 0 ||
                skin[8...11].contains(where: { $0 > 0 }) else { return nil }
        g.clear(canvasBounds)
        let base = s.makeup[7]
        if base.amount > 0 {
            adjusted(base, near: CGPoint(x: 0.5, y: 0.5)) {
                head()
                g.clip()
                feather(CGPoint(x: 0.5, y: 0.47), 0.57, 0.58, 0, base.rgb, base.amount * s.faceAmount / 34000)
            }
            cutFeatures()
        }
        for i in 0..<2 { colorEyes(s, skin, i) }
        if !face.nose.isEmpty {
            let mid = face.nose.studioMid
            feather(mid, 0.045, 0.13, 0, s.makeup[8].rgb, s.makeup[8].amount * s.faceAmount / 32500)
            feather(mid, 0.047, 0.115, 0, 0xFFF5E9, skin[10] * 0.22)
        }
        let lips = s.makeup[0]
        let strength = lips.amount * s.faceAmount / 10000
        if face.outer.count > 3, strength > 0 || skin[9] > 0 {
            let bounds = face.outer.studioBounds
            adjusted(lips, near: face.outer.studioMid) {
                g.addPath(contour(face.outer))
                if face.inner.count > 3 { g.addPath(contour(face.inner)) }
                g.clip(using: .evenOdd)
                g.setFillColor(color(0xC85166, skin[9] * 0.39))
                g.fill(bounds)
                g.setFillColor(color(lips.rgb, strength * (lips.finish == 2 ? 0.85 : 0.67)))
                g.fill(bounds)
                if lips.finish == 1 {
                    let c = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.24)
                    feather(c, bounds.width * 0.26, bounds.height * 0.14, 0, 0xFFF2E8, strength * 0.46)
                }
            }
        }
        return picture(0.0034)
    }
}
