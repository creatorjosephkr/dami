import AppKit
import CoreGraphics
import CoreImage
import Foundation

enum ImageResizeUnit: String, CaseIterable, Identifiable {
    case pixels
    case percent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pixels: return "픽셀 (px)"
        case .percent: return "퍼센트 (%)"
        }
    }
}

enum ImageResizeQuality: String, CaseIterable, Identifiable {
    case smooth
    case balanced
    case crisp
    case pixelArt

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smooth: return "고품질 (Lanczos)"
        case .balanced: return "균형 (Bicubic)"
        case .crisp: return "선명하게 (Lanczos + 샤프닝)"
        case .pixelArt: return "픽셀 보존 (Nearest)"
        }
    }

    var description: String {
        switch self {
        case .smooth: return "사진과 일반 스크린샷에 적합한 가장 부드러운 보간 방식입니다."
        case .balanced: return "속도와 선명도의 균형이 좋은 표준 리사이징 방식입니다."
        case .crisp: return "축소/확대 시 흐려지는 글자와 UI 경계를 또렷하게 보정합니다."
        case .pixelArt: return "흐림 없이 원본 픽셀을 유지합니다. 도트/아이콘/UI 확대에 적합합니다."
        }
    }
}

enum ImageUpscaleMode: String, CaseIterable, Identifiable {
    case natural
    case sharpen
    case smoothEdge
    case nearestPixel

    var id: String { rawValue }

    var label: String {
        switch self {
        case .natural: return "자연스럽게 (디테일 보존)"
        case .sharpen: return "엣지 선명화 (텍스트/UI)"
        case .smoothEdge: return "매끄럽게 (계단/노이즈 억제)"
        case .nearestPixel: return "원본 픽셀 유지 (계단형)"
        }
    }

    var description: String {
        switch self {
        case .natural: return "Lanczos 보간으로 과도한 샤프닝 없이 자연스럽게 확대합니다."
        case .sharpen: return "경계와 글자를 강조하는 추가 샤프닝으로 선명도를 높입니다."
        case .smoothEdge: return "확대 시 생기는 노이즈와 거친 경계를 부드럽게 완화합니다."
        case .nearestPixel: return "보간 없이 픽셀을 정수배처럼 또렷하게 확장합니다."
        }
    }
}

struct ImageResizeOptions {
    var targetPixelWidth: Int
    var targetPixelHeight: Int
    var quality: ImageResizeQuality = .smooth
    var sharpness: Double = 0.25 // 0.0 ... 1.0
    var upscaleMode: ImageUpscaleMode = .natural

    func isUpscaling(originalWidth: Int, originalHeight: Int) -> Bool {
        targetPixelWidth > originalWidth || targetPixelHeight > originalHeight
    }
}

enum ImageResizeService {
    private static let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any
    ])

    static func resize(cgImage: CGImage, options: ImageResizeOptions) -> CGImage? {
        let srcW = max(1, cgImage.width)
        let srcH = max(1, cgImage.height)
        let dstW = max(1, options.targetPixelWidth)
        let dstH = max(1, options.targetPixelHeight)

        if srcW == dstW && srcH == dstH && options.sharpness <= 0.001 {
            return cgImage
        }

        let isUpscaling = options.isUpscaling(originalWidth: srcW, originalHeight: srcH)

        // Nearest-neighbor path for pixel-art preservation
        if options.quality == .pixelArt || (isUpscaling && options.upscaleMode == .nearestPixel) {
            return resizeWithCGContext(cgImage: cgImage, width: dstW, height: dstH, interpolation: .none)
        }

        let scaleX = CGFloat(dstW) / CGFloat(srcW)
        let scaleY = CGFloat(dstH) / CGFloat(srcH)
        var ciImage = CIImage(cgImage: cgImage)

        // Apply base scaling filter
        let useBicubic = (options.quality == .balanced) || (isUpscaling && options.upscaleMode == .smoothEdge)
        if useBicubic, let bicubic = CIFilter(name: "CIBicubicScaleTransform") {
            bicubic.setValue(ciImage, forKey: kCIInputImageKey)
            bicubic.setValue(scaleY, forKey: kCIInputScaleKey)
            bicubic.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
            if let out = bicubic.outputImage {
                ciImage = out
            }
        } else if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
            lanczos.setValue(ciImage, forKey: kCIInputImageKey)
            lanczos.setValue(scaleY, forKey: kCIInputScaleKey)
            lanczos.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
            if let out = lanczos.outputImage {
                ciImage = out
            }
        } else {
            return resizeWithCGContext(cgImage: cgImage, width: dstW, height: dstH, interpolation: .high)
        }

        // Upscaling noise reduction for smooth edge mode
        if isUpscaling && options.upscaleMode == .smoothEdge,
           let nr = CIFilter(name: "CINoiseReduction") {
            nr.setValue(ciImage, forKey: kCIInputImageKey)
            nr.setValue(0.015, forKey: "inputNoiseLevel")
            nr.setValue(0.35, forKey: "inputSharpness")
            if let out = nr.outputImage {
                ciImage = out
            }
        }

        // Calculate combined sharpening intensity
        var totalSharpness = options.sharpness
        if options.quality == .crisp {
            totalSharpness += 0.25
        }
        if isUpscaling && options.upscaleMode == .sharpen {
            totalSharpness += 0.35
        }
        totalSharpness = min(max(totalSharpness, 0.0), 1.5)

        if totalSharpness > 0.01, let unsharp = CIFilter(name: "CIUnsharpMask") {
            unsharp.setValue(ciImage, forKey: kCIInputImageKey)
            unsharp.setValue(isUpscaling ? 1.8 : 1.2, forKey: kCIInputRadiusKey)
            unsharp.setValue(totalSharpness * 0.9, forKey: kCIInputIntensityKey)
            if let out = unsharp.outputImage {
                ciImage = out
            }
        }

        let targetRect = CGRect(x: 0, y: 0, width: dstW, height: dstH)
        return ciContext.createCGImage(ciImage, from: targetRect)
    }

    private static func resizeWithCGContext(
        cgImage: CGImage,
        width: Int,
        height: Int,
        interpolation: CGInterpolationQuality
    ) -> CGImage? {
        let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = interpolation
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}
