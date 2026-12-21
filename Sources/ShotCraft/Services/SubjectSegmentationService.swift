import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

enum SubjectEditMode: String, CaseIterable, Identifiable {
    case select
    case erase
    case restore
    case roi

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .select: return "개체 선택"
        case .erase: return "지우개"
        case .restore: return "복원"
        case .roi: return "범위 지정"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow.click.2"
        case .erase: return "eraser"
        case .restore: return "paintbrush"
        case .roi: return "rectangle.dashed"
        }
    }
}

struct SubjectMaskRefinement: Equatable {
    /// Alpha cutoff threshold (0.05...0.95). Higher values trim faint background remnants more strongly.
    var threshold: Double = 0.5
    /// Edge morphology shift in pixels (-12...12). Negative contracts/erodes fringe; positive expands.
    var edgeShift: Double = 0.0
    /// Edge feather blur radius in pixels (0...10).
    var feather: Double = 0.0

    var isDefault: Bool {
        abs(threshold - 0.5) < 0.005 && abs(edgeShift) < 0.05 && feather < 0.05
    }

    static let `default` = SubjectMaskRefinement()
}

struct SubjectBrushStroke: Equatable {
    /// true = erase to transparent, false = restore to opaque foreground
    var isErase: Bool
    /// Brush radius normalized to target image width
    var radiusNormalized: CGFloat
    /// Stroke points in normalized top-left image coordinates (0...1)
    var points: [CGPoint]
}

struct SubjectSegmentationResult {
    let sourceImage: NSImage
    let sourceCGImage: CGImage
    let targetLayerID: UUID?
    /// Optional ROI rect in normalized top-left coordinates (0...1) of sourceImage
    let regionOfInterest: CGRect?
    /// Pixel rect inside sourceCGImage that Vision actually analyzed
    let analyzedPixelRect: CGRect
    let observation: VNInstanceMaskObservation
    let handler: VNImageRequestHandler
    let instanceIDs: [Int]
    /// Normalized bounding box in top-left origin coordinate space (0...1) of full sourceImage
    let instanceBounds: [Int: CGRect]
    /// Small cutout preview thumbnails for each detected instance
    let instanceThumbnails: [Int: NSImage]
    let maskWidth: Int
    let maskHeight: Int
    /// Flattened row-major (top-to-bottom) 8-bit instance IDs (0 = background, 1...N = instance) for analyzed ROI
    let maskData: [UInt8]

    /// Hit-tests a normalized top-left point (0...1, 0...1) relative to full sourceImage.
    func instanceID(atNormalizedPoint pt: CGPoint) -> Int? {
        guard maskWidth > 0, maskHeight > 0 else { return nil }
        guard pt.x >= 0, pt.x <= 1, pt.y >= 0, pt.y <= 1 else { return nil }

        let localPt: CGPoint
        if let roi = regionOfInterest, roi.width > 0, roi.height > 0 {
            guard roi.contains(pt) else { return nil }
            localPt = CGPoint(
                x: (pt.x - roi.minX) / roi.width,
                y: (pt.y - roi.minY) / roi.height
            )
        } else {
            localPt = pt
        }

        let px = min(maskWidth - 1, max(0, Int((localPt.x * CGFloat(maskWidth)).rounded(.down))))
        let py = min(maskHeight - 1, max(0, Int((localPt.y * CGFloat(maskHeight)).rounded(.down))))
        let val = Int(maskData[py * maskWidth + px])
        return val > 0 ? val : nil
    }
}

struct ExtractedSubjectImage {
    let image: NSImage
    /// Normalized crop rect in top-left origin space (0...1) relative to the original image
    let normalizedCropRect: CGRect
}

enum SubjectSegmentationError: LocalizedError {
    case invalidImage
    case noSubjectFound
    case extractionFailed

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "이미지를 분석할 수 없습니다."
        case .noSubjectFound:
            return "이미지에서 분리할 개체를 찾지 못했습니다."
        case .extractionFailed:
            return "개체 추출에 실패했습니다."
        }
    }
}

enum SubjectSegmentationService {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Runs Vision foreground instance mask detection on a background thread.
    /// If `regionOfInterest` (normalized top-left 0...1) is provided, crops to that region for higher-precision detection.
    static func analyzeSubjects(
        in image: NSImage,
        targetLayerID: UUID?,
        regionOfInterest: CGRect? = nil
    ) async throws -> SubjectSegmentationResult {
        guard let fullCG = makeNormalizedCGImage(from: image) else {
            throw SubjectSegmentationError.invalidImage
        }
        let logicalSize = image.size.width > 0 && image.size.height > 0
            ? image.size
            : CGSize(width: fullCG.width, height: fullCG.height)

        let fullW = CGFloat(fullCG.width)
        let fullH = CGFloat(fullCG.height)

        let effectiveROI: CGRect?
        let analyzedPixelRect: CGRect
        let cgToAnalyze: CGImage

        if let roi = regionOfInterest {
            let clamped = roi.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if clamped.width >= 0.02, clamped.height >= 0.02 {
                let pxX = floor(clamped.minX * fullW)
                let pxY = floor(clamped.minY * fullH)
                let pxW = max(8, min(fullW - pxX, ceil(clamped.width * fullW)))
                let pxH = max(8, min(fullH - pxY, ceil(clamped.height * fullH)))
                let cropRect = CGRect(x: pxX, y: pxY, width: pxW, height: pxH)
                if let cropped = fullCG.cropping(to: cropRect) {
                    cgToAnalyze = cropped
                    analyzedPixelRect = cropRect
                    effectiveROI = CGRect(
                        x: cropRect.minX / max(1, fullW),
                        y: cropRect.minY / max(1, fullH),
                        width: cropRect.width / max(1, fullW),
                        height: cropRect.height / max(1, fullH)
                    )
                } else {
                    cgToAnalyze = fullCG
                    analyzedPixelRect = CGRect(x: 0, y: 0, width: fullW, height: fullH)
                    effectiveROI = nil
                }
            } else {
                cgToAnalyze = fullCG
                analyzedPixelRect = CGRect(x: 0, y: 0, width: fullW, height: fullH)
                effectiveROI = nil
            }
        } else {
            cgToAnalyze = fullCG
            analyzedPixelRect = CGRect(x: 0, y: 0, width: fullW, height: fullH)
            effectiveROI = nil
        }

        return try await Task.detached(priority: .userInitiated) {
            let handler = VNImageRequestHandler(cgImage: cgToAnalyze, orientation: .up, options: [:])
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])

            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty else {
                throw SubjectSegmentationError.noSubjectFound
            }

            let instanceIDs = Array(observation.allInstances).sorted()
            let maskBuffer = observation.instanceMask
            CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }

            let maskW = CVPixelBufferGetWidth(maskBuffer)
            let maskH = CVPixelBufferGetHeight(maskBuffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(maskBuffer)
            guard let baseAddress = CVPixelBufferGetBaseAddress(maskBuffer),
                  maskW > 0, maskH > 0 else {
                throw SubjectSegmentationError.extractionFailed
            }

            let rawPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
            var maskData = [UInt8](repeating: 0, count: maskW * maskH)

            var minX: [Int: Int] = [:]
            var minY: [Int: Int] = [:]
            var maxX: [Int: Int] = [:]
            var maxY: [Int: Int] = [:]

            for y in 0..<maskH {
                let rowOffset = y * bytesPerRow
                let dstOffset = y * maskW
                for x in 0..<maskW {
                    let v = rawPtr[rowOffset + x]
                    maskData[dstOffset + x] = v
                    if v > 0 {
                        let id = Int(v)
                        if let curMinX = minX[id] {
                            if x < curMinX { minX[id] = x }
                            if x > (maxX[id] ?? x) { maxX[id] = x }
                            if y < (minY[id] ?? y) { minY[id] = y }
                            if y > (maxY[id] ?? y) { maxY[id] = y }
                        } else {
                            minX[id] = x
                            maxX[id] = x
                            minY[id] = y
                            maxY[id] = y
                        }
                    }
                }
            }

            let roiNorm = effectiveROI ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            var boundsMap: [Int: CGRect] = [:]
            for id in instanceIDs {
                if let x0 = minX[id], let x1 = maxX[id], let y0 = minY[id], let y1 = maxY[id] {
                    let localNorm = CGRect(
                        x: CGFloat(x0) / CGFloat(maskW),
                        y: CGFloat(y0) / CGFloat(maskH),
                        width: CGFloat(x1 - x0 + 1) / CGFloat(maskW),
                        height: CGFloat(y1 - y0 + 1) / CGFloat(maskH)
                    )
                    boundsMap[id] = CGRect(
                        x: roiNorm.minX + localNorm.minX * roiNorm.width,
                        y: roiNorm.minY + localNorm.minY * roiNorm.height,
                        width: localNorm.width * roiNorm.width,
                        height: localNorm.height * roiNorm.height
                    )
                }
            }

            let tempResult = SubjectSegmentationResult(
                sourceImage: image,
                sourceCGImage: fullCG,
                targetLayerID: targetLayerID,
                regionOfInterest: effectiveROI,
                analyzedPixelRect: analyzedPixelRect,
                observation: observation,
                handler: handler,
                instanceIDs: instanceIDs,
                instanceBounds: boundsMap,
                instanceThumbnails: [:],
                maskWidth: maskW,
                maskHeight: maskH,
                maskData: maskData
            )

            var thumbnails: [Int: NSImage] = [:]
            for id in instanceIDs {
                if let extracted = extractImageSync(
                    result: tempResult,
                    logicalSize: logicalSize,
                    instances: [id],
                    refinement: .default,
                    brushStrokes: [],
                    trimToBounds: true,
                    maxOutputSide: 96
                ) {
                    thumbnails[id] = extracted.image
                }
            }

            return SubjectSegmentationResult(
                sourceImage: image,
                sourceCGImage: fullCG,
                targetLayerID: targetLayerID,
                regionOfInterest: effectiveROI,
                analyzedPixelRect: analyzedPixelRect,
                observation: observation,
                handler: handler,
                instanceIDs: instanceIDs,
                instanceBounds: boundsMap,
                instanceThumbnails: thumbnails,
                maskWidth: maskW,
                maskHeight: maskH,
                maskData: maskData
            )
        }.value
    }

    /// Generates a full-resolution extracted RGBA image containing only the selected instances with refinement & brush strokes.
    static func extractImage(
        from result: SubjectSegmentationResult,
        instances: Set<Int>,
        refinement: SubjectMaskRefinement = .default,
        brushStrokes: [SubjectBrushStroke] = [],
        trimToBounds: Bool
    ) -> ExtractedSubjectImage? {
        let logicalSize = result.sourceImage.size.width > 0 && result.sourceImage.size.height > 0
            ? result.sourceImage.size
            : CGSize(width: result.sourceCGImage.width, height: result.sourceCGImage.height)

        return extractImageSync(
            result: result,
            logicalSize: logicalSize,
            instances: instances,
            refinement: refinement,
            brushStrokes: brushStrokes,
            trimToBounds: trimToBounds,
            maxOutputSide: nil
        )
    }

    /// Generates a fast downsampled transparent cutout preview CGImage for live interactive canvas preview.
    static func buildLiveCutoutPreview(
        from result: SubjectSegmentationResult,
        instances: Set<Int>,
        refinement: SubjectMaskRefinement,
        brushStrokes: [SubjectBrushStroke],
        maxSide: CGFloat = 1280
    ) -> CGImage? {
        guard let outputCI = buildBlendedCI(
            result: result,
            instances: instances,
            refinement: refinement,
            brushStrokes: brushStrokes
        ) else { return nil }

        let fullExtent = CGRect(x: 0, y: 0, width: result.sourceCGImage.width, height: result.sourceCGImage.height)
        var previewCI = outputCI.cropped(to: fullExtent)
        var renderExtent = fullExtent

        let longest = max(fullExtent.width, fullExtent.height)
        if longest > maxSide {
            let scale = maxSide / longest
            previewCI = previewCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            renderExtent = previewCI.extent.integral
        }
        return ciContext.createCGImage(previewCI, from: renderExtent)
    }

    /// Builds a fast RGBA overlay image showing dimmed background, highlighted selected instances, and hover outline.
    static func buildOverlayImage(
        for result: SubjectSegmentationResult,
        selectedInstances: Set<Int>,
        hoveredInstance: Int?
    ) -> CGImage? {
        let w = result.maskWidth
        let h = result.maskHeight
        guard w > 0, h > 0, result.maskData.count == w * h else { return nil }

        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let data = result.maskData

        for y in 0..<h {
            let row = y * w
            for x in 0..<w {
                let idx = row + x
                let id = Int(data[idx])
                let out = idx * 4

                let isSelected = id > 0 && selectedInstances.contains(id)
                let isHovered = id > 0 && hoveredInstance == id

                var isEdge = false
                if id > 0 {
                    let left = x > 0 ? Int(data[idx - 1]) : 0
                    let right = x + 1 < w ? Int(data[idx + 1]) : 0
                    let up = y > 0 ? Int(data[idx - w]) : 0
                    let down = y + 1 < h ? Int(data[idx + w]) : 0
                    if left != id || right != id || up != id || down != id {
                        isEdge = true
                    }
                }

                if isSelected {
                    if isEdge {
                        rgba[out] = 45
                        rgba[out + 1] = 175
                        rgba[out + 2] = 255
                        rgba[out + 3] = 250
                    } else if isHovered {
                        rgba[out] = 20
                        rgba[out + 1] = 80
                        rgba[out + 2] = 120
                        rgba[out + 3] = 110
                    } else {
                        rgba[out] = 10
                        rgba[out + 1] = 42
                        rgba[out + 2] = 68
                        rgba[out + 3] = 62
                    }
                } else if isHovered {
                    if isEdge {
                        rgba[out] = 255
                        rgba[out + 1] = 220
                        rgba[out + 2] = 90
                        rgba[out + 3] = 245
                    } else {
                        rgba[out] = 75
                        rgba[out + 1] = 65
                        rgba[out + 2] = 25
                        rgba[out + 3] = 95
                    }
                } else if id > 0 && isEdge {
                    rgba[out] = 180
                    rgba[out + 1] = 180
                    rgba[out + 2] = 180
                    rgba[out + 3] = 185
                } else {
                    rgba[out] = 0
                    rgba[out + 1] = 0
                    rgba[out + 2] = 0
                    rgba[out + 3] = id > 0 ? 105 : 138
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // MARK: - Internal Pipeline

    private static func buildRefinedMaskCI(
        result: SubjectSegmentationResult,
        instances: Set<Int>,
        refinement: SubjectMaskRefinement,
        brushStrokes: [SubjectBrushStroke]
    ) -> CIImage? {
        let fullW = CGFloat(result.sourceCGImage.width)
        let fullH = CGFloat(result.sourceCGImage.height)
        let fullExtent = CGRect(x: 0, y: 0, width: fullW, height: fullH)

        let validIDs = instances.filter { result.instanceIDs.contains($0) }
        var maskCI: CIImage

        if !validIDs.isEmpty {
            do {
                let maskBuffer = try result.observation.generateScaledMaskForImage(
                    forInstances: IndexSet(validIDs),
                    from: result.handler
                )
                var rawMask = CIImage(cvPixelBuffer: maskBuffer)

                // If analyzed on a sub-ROI, position mask into full image coordinates (CoreImage bottom-left origin)
                if result.regionOfInterest != nil {
                    let roiPx = result.analyzedPixelRect
                    let ciOriginX = roiPx.minX
                    let ciOriginY = fullH - roiPx.maxY
                    let scaleX = roiPx.width / max(1, rawMask.extent.width)
                    let scaleY = roiPx.height / max(1, rawMask.extent.height)
                    rawMask = rawMask
                        .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                        .transformed(by: CGAffineTransform(translationX: ciOriginX, y: ciOriginY))
                    let blackBG = CIImage(color: .black).cropped(to: fullExtent)
                    rawMask = rawMask.composited(over: blackBG)
                }
                maskCI = rawMask.cropped(to: fullExtent)
            } catch {
                return nil
            }
        } else {
            // If no Vision instances selected, still allow manual restore brush strokes
            guard brushStrokes.contains(where: { !$0.isErase }) else { return nil }
            maskCI = CIImage(color: .black).cropped(to: fullExtent)
        }

        // 1. Edge expand / contract (morphology)
        if refinement.edgeShift < -0.05 {
            let erode = CIFilter.morphologyMinimum()
            erode.inputImage = maskCI.clampedToExtent()
            erode.radius = Float(abs(refinement.edgeShift))
            if let out = erode.outputImage {
                maskCI = out.cropped(to: fullExtent)
            }
        } else if refinement.edgeShift > 0.05 {
            let dilate = CIFilter.morphologyMaximum()
            dilate.inputImage = maskCI.clampedToExtent()
            dilate.radius = Float(refinement.edgeShift)
            if let out = dilate.outputImage {
                maskCI = out.cropped(to: fullExtent)
            }
        }

        // 2. Threshold / sensitivity contrast adjustment
        if abs(refinement.threshold - 0.5) >= 0.005 {
            let slope: CGFloat = 5.5
            let bias = 0.5 - CGFloat(refinement.threshold) * slope
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = maskCI
            matrix.rVector = CIVector(x: slope, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: slope, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: slope, w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
            if let matOut = matrix.outputImage {
                let clamp = CIFilter.colorClamp()
                clamp.inputImage = matOut
                clamp.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
                clamp.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
                if let clamped = clamp.outputImage {
                    maskCI = clamped.cropped(to: fullExtent)
                }
            }
        }

        // 3. Edge feathering
        if refinement.feather > 0.05 {
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = maskCI.clampedToExtent()
            blur.radius = Float(refinement.feather)
            if let out = blur.outputImage {
                maskCI = out.cropped(to: fullExtent)
            }
        }

        // 4. Manual brush strokes (chronological erase / restore composited on top)
        if !brushStrokes.isEmpty,
           let brushCG = renderBrushOverlayMask(strokes: brushStrokes, pixelSize: fullExtent.size) {
            let brushCI = CIImage(cgImage: brushCG)
            maskCI = brushCI.composited(over: maskCI).cropped(to: fullExtent)
        }

        return maskCI
    }

    private static func buildBlendedCI(
        result: SubjectSegmentationResult,
        instances: Set<Int>,
        refinement: SubjectMaskRefinement,
        brushStrokes: [SubjectBrushStroke]
    ) -> CIImage? {
        guard let maskCI = buildRefinedMaskCI(
            result: result,
            instances: instances,
            refinement: refinement,
            brushStrokes: brushStrokes
        ) else { return nil }

        let originalCI = CIImage(cgImage: result.sourceCGImage)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = originalCI
        blend.maskImage = maskCI
        blend.backgroundImage = CIImage.empty()
        return blend.outputImage
    }

    private static func renderBrushOverlayMask(
        strokes: [SubjectBrushStroke],
        pixelSize: CGSize
    ) -> CGImage? {
        let w = max(1, Int(pixelSize.width))
        let h = max(1, Int(pixelSize.height))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setShouldAntialias(true)

        for stroke in strokes where !stroke.points.isEmpty {
            let radiusPx = max(1.5, stroke.radiusNormalized * CGFloat(w))
            // Erase paints opaque black (0) over mask; Restore paints opaque white (1) over mask
            let color: CGColor = stroke.isErase
                ? CGColor(red: 0, green: 0, blue: 0, alpha: 1)
                : CGColor(red: 1, green: 1, blue: 1, alpha: 1)

            // Convert top-left normalized coordinates to CGContext bottom-left pixel coordinates
            func toPx(_ p: CGPoint) -> CGPoint {
                CGPoint(x: p.x * CGFloat(w), y: (1.0 - p.y) * CGFloat(h))
            }

            if stroke.points.count == 1 {
                let c = toPx(stroke.points[0])
                ctx.setFillColor(color)
                ctx.fillEllipse(in: CGRect(x: c.x - radiusPx, y: c.y - radiusPx, width: radiusPx * 2, height: radiusPx * 2))
            } else {
                ctx.setStrokeColor(color)
                ctx.setLineWidth(radiusPx * 2)
                ctx.beginPath()
                ctx.move(to: toPx(stroke.points[0]))
                for pt in stroke.points.dropFirst() {
                    ctx.addLine(to: toPx(pt))
                }
                ctx.strokePath()
            }
        }

        return ctx.makeImage()
    }

    private static func extractImageSync(
        result: SubjectSegmentationResult,
        logicalSize: CGSize,
        instances: Set<Int>,
        refinement: SubjectMaskRefinement,
        brushStrokes: [SubjectBrushStroke],
        trimToBounds: Bool,
        maxOutputSide: CGFloat?
    ) -> ExtractedSubjectImage? {
        guard var outputCI = buildBlendedCI(
            result: result,
            instances: instances,
            refinement: refinement,
            brushStrokes: brushStrokes
        ) else { return nil }

        let fullExtent = CGRect(x: 0, y: 0, width: result.sourceCGImage.width, height: result.sourceCGImage.height)
        outputCI = outputCI.cropped(to: fullExtent)

        var normalizedCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
        var renderExtent = fullExtent

        if trimToBounds {
            // Compute union bounds of selected instances + any restore brush strokes + edgeShift/feather padding
            let validIDs = instances.filter { result.instanceIDs.contains($0) }
            var unionNorm = validIDs.compactMap { result.instanceBounds[$0] }.reduce(CGRect.null) { $0.union($1) }

            for stroke in brushStrokes where !stroke.isErase {
                let rX = stroke.radiusNormalized
                let rY = stroke.radiusNormalized * (fullExtent.width / max(1, fullExtent.height))
                for p in stroke.points {
                    let sRect = CGRect(x: p.x - rX, y: p.y - rY, width: rX * 2, height: rY * 2)
                    unionNorm = unionNorm.isNull ? sRect : unionNorm.union(sRect)
                }
            }

            if !unionNorm.isNull, !unionNorm.isEmpty {
                let extraPad = CGFloat(max(0, refinement.edgeShift) + refinement.feather * 2.0 + 3.0)
                let pxX = max(0, floor(unionNorm.minX * fullExtent.width) - extraPad)
                let pxW = min(fullExtent.width - pxX, ceil(unionNorm.width * fullExtent.width) + extraPad * 2)
                let topY = max(0, floor(unionNorm.minY * fullExtent.height) - extraPad)
                let pxH = min(fullExtent.height - topY, ceil(unionNorm.height * fullExtent.height) + extraPad * 2)

                if pxW >= 2, pxH >= 2 {
                    let ciY = fullExtent.height - topY - pxH
                    renderExtent = CGRect(x: pxX, y: ciY, width: pxW, height: pxH).intersection(fullExtent)
                    normalizedCrop = CGRect(
                        x: renderExtent.minX / max(1, fullExtent.width),
                        y: (fullExtent.height - renderExtent.maxY) / max(1, fullExtent.height),
                        width: renderExtent.width / max(1, fullExtent.width),
                        height: renderExtent.height / max(1, fullExtent.height)
                    )
                }
            }
        }

        outputCI = outputCI.cropped(to: renderExtent)

        if let maxSide = maxOutputSide, max(renderExtent.width, renderExtent.height) > maxSide {
            let scale = maxSide / max(renderExtent.width, renderExtent.height)
            outputCI = outputCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            renderExtent = outputCI.extent.integral
        }

        guard let cgOut = ciContext.createCGImage(outputCI, from: renderExtent) else {
            return nil
        }

        let outLogicalSize: CGSize
        if maxOutputSide != nil {
            outLogicalSize = CGSize(width: cgOut.width, height: cgOut.height)
        } else {
            outLogicalSize = CGSize(
                width: max(1, logicalSize.width * normalizedCrop.width),
                height: max(1, logicalSize.height * normalizedCrop.height)
            )
        }

        let nsImage = NSImage(cgImage: cgOut, size: outLogicalSize)
        return ExtractedSubjectImage(image: nsImage, normalizedCropRect: normalizedCrop)
    }

    private static func makeNormalizedCGImage(from image: NSImage) -> CGImage? {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg
        }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let width = Int(ceil(size.width))
        let height = Int(ceil(size.height))
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
