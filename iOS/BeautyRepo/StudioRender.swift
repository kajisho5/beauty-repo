import UIKit
import CoreImage
import ImageIO

struct StudioPigment: Equatable, Codable {
    var rgb: Int
    var amount: Double = 0
    var finish: Int = 0
    var x: Double = 0
    var y: Double = 0
    var size: Double = 0
}

struct StudioSettings: Equatable, Codable {
    var filter = 0
    var amount = 90.0
    // Light, temperature, contrast, saturation, sharpness, shadows, highlights, vignette.
    var tuning = Array(repeating: 0.0, count: 8)
    var skin = Array(repeating: 0.0, count: 12)
    var shapes = Array(repeating: 0.0, count: 3)
    var makeup = StudioPalette.shades.indices.map { i in
        StudioPigment(rgb: StudioPalette.shades[i][0].rgb, finish: [6, 8].contains(i) ? 1 : 0)
    }
    var selectedFace = 0
    var faceAmount = 100.0
    var crop = 0
    var turns = 0
    var mirror = false
    var cropX = 0.0
    var cropY = 0.0
    var zoom = 1.0

    var hasPortrait: Bool {
        faceAmount > 0 && (skin.contains { $0 > 0 } || makeup.contains { $0.amount > 0 } || shapes.contains { $0 > 0 })
    }

    mutating func applyLook(_ index: Int) {
        let set = StudioPalette.recipes[index]
        for i in makeup.indices {
            let finish = i == 0 ? set.lip : i == 1 ? set.shadow : [6, 8].contains(i) ? 1 : 0
            makeup[i] = StudioPigment(rgb: StudioPalette.shades[i][set.shade[i]].rgb,
                                      amount: set.mix[i], finish: finish)
        }
    }
}

enum StudioRender {
    static let filterNames = StudioPalette.names
    static let filterGroups = StudioPalette.groups
    static let context = CIContext(options: [.cacheIntermediates: false])

    // A broad, luminance-independent skin gate. The spatial portrait mask further
    // limits this to the subject in the editor. Black and white pixels are excluded.
    private static let skinCube: Data = {
        var lut = [Float]()
        let n = 32
        lut.reserveCapacity(n * n * n * 4)
        func ramp(_ x: Double) -> Double {
            let c = min(1, max(0, x))
            return c * c * (3 - 2 * c)
        }
        let channels = (0..<n).map { pow(Double($0) / Double(n - 1), 1 / 2.2) }
        for b in channels {
            for g in channels {
                for r in channels {
                    let l = 0.30 * r + 0.59 * g + 0.11 * b
                    let red = (r - g) / (l + 0.06)
                    let yellow = (r - b) / (l + 0.06)
                    var weight = ramp((red + 0.06) / 0.15) * ramp((0.75 - red) / 0.23)
                    weight *= ramp((yellow + 0.06) / 0.18) * ramp((1.12 - yellow) / 0.30)
                    weight *= ramp((l - 0.04) / 0.14) * ramp((1 - l) / 0.10)
                    let value = Float(weight)
                    lut.append(contentsOf: [value, value, value, 1])
                }
            }
        }
        return lut.withUnsafeBytes { Data($0) }
    }()

    static func skinGate(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": skinCube])
    }

    static func balance(_ image: CIImage, red: Double, green: Double, blue: Double) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + red, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 + green, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 + blue, w: 0)
        ])
    }

    static func soften(_ image: CIImage, amount: Double) -> CIImage {
        let n = amount / 100
        let radius = max(0.55, min(3, image.extent.width / 630))
        let noise = image.clampedToExtent().applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.008 + n * 0.056, "inputSharpness": 0.32 - n * 0.21
        ])
        let diffuse = noise.applyingGaussianBlur(sigma: radius * n)
        return diffuse.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": image, "inputTime": 1 - 0.72 * n
        ]).cropped(to: image.extent)
    }

    static func live(_ input: CIImage, filter: Int, amount: Double, warmth: Double, light: Double, skin: Double) -> CIImage {
        let values = StudioPalette.filters[filterNames.indices.contains(filter) ? filter : 0]
        let mix = min(1, max(0, amount / 100))
        let rect = input.extent
        var image = input
        if skin > 0 {
            image = soften(input, amount: min(100, skin)).applyingFilter("CIBlendWithMask", parameters: [
                "inputBackgroundImage": input, "inputMaskImage": skinGate(input)
            ])
        }
        let ev = light * 0.015 + values[0] * mix * 0.026
        if ev != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": ev])
        }
        if filter != 0 && mix > 0 {
            let saturation = (1 + values[2] * mix / 100) * (1 - values[5] * mix / 100)
            image = image.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + values[1] * mix / 115, "inputSaturation": saturation
            ])
            if values[3] != 0 {
                image = image.applyingFilter("CIHueAdjust", parameters: ["inputAngle": values[3] * mix * Double.pi / 180])
            }
            if values[4] > 0 {
                image = image.applyingFilter("CISepiaTone", parameters: ["inputIntensity": values[4] * mix / 100])
            }
            if values[6] > 0 {
                image = image.clampedToExtent().applyingFilter("CIBloom", parameters: [
                    "inputRadius": rect.width * 0.009, "inputIntensity": values[6] * mix * 0.18
                ]).cropped(to: rect)
            }
        }
        let tint = values[7] * mix / 100
        if warmth != 0 || tint > 0 {
            let angle = (180 - values[8]) * Double.pi / 180
            let warm = warmth / 100
            image = balance(image,
                            red: warm * 0.27 + tint * (sin(angle) * 0.17 - 0.12),
                            green: warm * 0.025 + tint * (0.08 - sin(angle) * 0.24),
                            blue: -warm * 0.32 + tint * cos(angle) * 0.52)
        }
        return image.cropped(to: rect)
    }

    static func photo(_ original: CIImage, settings s: StudioSettings, face: StudioFace?) -> CIImage {
        let v = s.tuning
        var image = original
        if s.hasPortrait, let face {
            image = face.render(image, settings: s)
        }
        image = live(image, filter: s.filter, amount: s.amount, warmth: v[1], light: v[0], skin: 0)
        if v[2] != 0 || v[3] != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + v[2] / 220, "inputSaturation": 1 + v[3] / 100
            ])
        }
        if v[4] > 0 {
            image = image.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": v[4] / 90])
        }
        if v[5] != 0 || v[6] != 0 {
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": v[5] / 150, "inputHighlightAmount": 1 - v[6] / 100
            ])
        }
        image = crop(image, s)
        if v[7] > 0 {
            image = image.applyingFilter("CIVignette", parameters: ["inputIntensity": v[7] / 40, "inputRadius": 1.6])
        }
        return image
    }

    static func crop(_ input: CIImage, _ s: StudioSettings) -> CIImage {
        var image = input
        if s.turns > 0 {
            let rotation: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
            image = image.oriented(rotation[s.turns % 4])
        }
        if s.mirror { image = image.oriented(.upMirrored) }
        let rect = image.extent
        let ratios: [CGFloat] = [rect.width / rect.height, 1, 4.0 / 5, 3.0 / 4, 9.0 / 16, 16.0 / 9]
        let target = ratios[s.crop]
        let width = min(rect.width, rect.height * target) / CGFloat(s.zoom)
        let height = width / target
        let x = rect.minX + (rect.width - width) * (s.cropX + 100) / 200
        let y = rect.minY + (rect.height - height) * (100 - s.cropY) / 200
        let cropped = CGRect(x: x, y: y, width: width, height: height).integral.intersection(rect)
        return image.cropped(to: cropped)
    }
}
