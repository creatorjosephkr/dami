import AppKit
import CoreImage

enum CanvasRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let watermarkCacheLock = NSLock()
    private static var watermarkImageCache: (path: String, modified: Date?, image: NSImage)?

    private static func cachedWatermarkImage(at path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        let modDate = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        watermarkCacheLock.lock()
        defer { watermarkCacheLock.unlock() }
        if let cached = watermarkImageCache, cached.path == path, cached.modified == modDate {
            return cached.image
        }
        guard let img = NSImage(contentsOfFile: path), img.size.width > 0, img.size.height > 0 else {
            return nil
        }
        watermarkImageCache = (path, modDate, img)
        return img
    }

    /// Renders the entire CanvasDocument into an NSImage preserving transparency (alpha channel).
    /// Uses top-left logical coordinates matching the editor canvas.
    static func renderDocument(
        _ doc: CanvasDocument,
        watermark: WatermarkConfig,
        scale: CGFloat = 1.0,
        includeWatermark: Bool = true,
        backgroundColor: NSColor? = nil
    ) -> NSImage {
        let size = doc.canvasSize
        let pixelW = max(1, Int(ceil(size.width * scale)))
        let pixelH = max(1, Int(ceil(size.height * scale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return NSImage(size: size)
        }
        NSGraphicsContext.current = nsContext
        let cg = nsContext.cgContext

        // Clear to fully transparent (or optional opaque background for JPG)
        cg.clear(CGRect(origin: .zero, size: size))
        if let bg = backgroundColor {
            cg.setFillColor(bg.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }
        if doc.canvasExpansion.isExpanded {
            cg.setFillColor(doc.canvasExpansion.backgroundColor.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }

        // Flip to top-left coordinate space to match editor
        cg.saveGState()
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)

        // Draw base image with shadow & border
        if let baseImage = doc.baseImage {
            drawStyledImage(
                baseImage,
                in: doc.baseContentRect,
                border: doc.baseBorder,
                shadow: doc.baseShadow,
                cg: cg
            )
        }

        for layer in doc.layers {
            if case .mosaic = layer.content {
                // Flush & capture exact current rendered pixels (base + all layers below this mosaic)
                cg.flush()
                let snapshot = cg.makeImage()
                drawLayer(layer, cg: cg, canvasSize: size, snapshotProvider: { snapshot })
            } else {
                drawLayer(layer, cg: cg, canvasSize: size)
            }
        }

        // Watermark
        if includeWatermark && doc.showWatermark {
            drawWatermark(watermark, in: CGRect(origin: .zero, size: size), cg: cg)
        }

        cg.restoreGState()
        NSGraphicsContext.restoreGraphicsState()

        let output = NSImage(size: size)
        output.addRepresentation(rep)
        return output
    }

    /// Renders only the specified layers (preserving z-order) tightly cropped to their visible alpha bounds.
    static func renderSelectedLayers(
        _ layerIDs: Set<UUID>,
        in doc: CanvasDocument,
        scale: CGFloat = 1.0
    ) -> NSImage? {
        let selectedLayers = doc.layers.filter { layerIDs.contains($0.id) }
        guard !selectedLayers.isEmpty else { return nil }

        let paddedBounds = selectedLayers.map { estimatedBounds(for: $0) }
        let rawUnion = paddedBounds.dropFirst().reduce(paddedBounds[0]) { $0.union($1) }
        let renderRect = CGRect(
            x: floor(rawUnion.minX),
            y: floor(rawUnion.minY),
            width: max(1, ceil(rawUnion.maxX) - floor(rawUnion.minX)),
            height: max(1, ceil(rawUnion.maxY) - floor(rawUnion.minY))
        )
        let renderSize = renderRect.size
        let safeScale = max(0.1, scale)
        let pixelW = max(1, Int(ceil(renderSize.width * safeScale)))
        let pixelH = max(1, Int(ceil(renderSize.height * safeScale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = renderSize

        NSGraphicsContext.saveGraphicsState()
        guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = nsContext
        let cg = nsContext.cgContext

        cg.clear(CGRect(origin: .zero, size: renderSize))
        cg.saveGState()
        cg.translateBy(x: 0, y: renderSize.height)
        cg.scaleBy(x: 1, y: -1)
        cg.translateBy(x: -renderRect.minX, y: -renderRect.minY)

        for layer in selectedLayers {
            if case .mosaic = layer.content {
                let snapshot = renderMosaicBackgroundSnapshot(for: layer.id, in: doc, scale: safeScale)
                drawLayer(layer, cg: cg, canvasSize: doc.canvasSize, snapshotProvider: { snapshot })
            } else {
                drawLayer(layer, cg: cg, canvasSize: doc.canvasSize)
            }
        }

        cg.restoreGState()
        cg.flush()
        NSGraphicsContext.restoreGraphicsState()

        guard let fullCG = rep.cgImage else {
            let output = NSImage(size: renderSize)
            output.addRepresentation(rep)
            return output
        }

        let cropRect: CGRect
        if let trimmed = alphaBoundingRect(in: rep) {
            cropRect = trimmed
        } else {
            let fallbackUnion = selectedLayers.dropFirst().reduce(selectedLayers[0].frame) { $0.union($1.frame) }
            let fx = (fallbackUnion.minX - renderRect.minX) * safeScale
            let fy = (fallbackUnion.minY - renderRect.minY) * safeScale
            let fw = max(1, fallbackUnion.width * safeScale)
            let fh = max(1, fallbackUnion.height * safeScale)
            let candidate = CGRect(x: floor(fx), y: floor(fy), width: ceil(fw), height: ceil(fh))
                .intersection(CGRect(x: 0, y: 0, width: fullCG.width, height: fullCG.height))
            cropRect = candidate.isEmpty ? CGRect(x: 0, y: 0, width: fullCG.width, height: fullCG.height) : candidate
        }

        guard let croppedCG = fullCG.cropping(to: cropRect) else {
            let output = NSImage(size: renderSize)
            output.addRepresentation(rep)
            return output
        }
        let croppedRep = NSBitmapImageRep(cgImage: croppedCG)
        let outSize = CGSize(width: CGFloat(croppedCG.width) / safeScale, height: CGFloat(croppedCG.height) / safeScale)
        croppedRep.size = outSize
        let output = NSImage(size: outSize)
        output.addRepresentation(croppedRep)
        return output
    }

    private static func renderMosaicBackgroundSnapshot(
        for targetLayerID: UUID,
        in doc: CanvasDocument,
        scale: CGFloat
    ) -> CGImage? {
        let size = doc.canvasSize
        guard size.width > 0, size.height > 0 else { return nil }
        let pixelW = max(1, Int(ceil(size.width * scale)))
        let pixelH = max(1, Int(ceil(size.height * scale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = nsContext
        let cg = nsContext.cgContext

        cg.clear(CGRect(origin: .zero, size: size))
        if doc.canvasExpansion.isExpanded {
            cg.setFillColor(doc.canvasExpansion.backgroundColor.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
        }

        cg.saveGState()
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)

        if let baseImage = doc.baseImage {
            drawStyledImage(
                baseImage,
                in: doc.baseContentRect,
                border: doc.baseBorder,
                shadow: doc.baseShadow,
                cg: cg
            )
        }

        for layer in doc.layers {
            if layer.id == targetLayerID { break }
            if case .mosaic = layer.content {
                cg.flush()
                let snapshot = cg.makeImage()
                drawLayer(layer, cg: cg, canvasSize: size, snapshotProvider: { snapshot })
            } else {
                drawLayer(layer, cg: cg, canvasSize: size)
            }
        }

        cg.restoreGState()
        cg.flush()
        let result = cg.makeImage()
        NSGraphicsContext.restoreGraphicsState()
        return result
    }

    private static func estimatedBounds(for layer: CanvasLayer) -> CGRect {
        var rect = layer.frame
        if let s = layer.startPoint {
            rect = rect.union(CGRect(origin: s, size: .zero))
        }
        if let e = layer.endPoint {
            rect = rect.union(CGRect(origin: e, size: .zero))
        }
        if let pts = layer.controlPoints, !pts.isEmpty {
            for pt in pts {
                rect = rect.union(CGRect(origin: pt, size: .zero))
            }
            if pts.count >= 2 {
                for i in 0..<(pts.count - 1) {
                    let (cp1, cp2) = segmentControlPoints(points: pts, handles: layer.handleOffsets, segmentIndex: i)
                    rect = rect.union(CGRect(origin: cp1, size: .zero))
                    rect = rect.union(CGRect(origin: cp2, size: .zero))
                }
            }
        }

        if layer.rotation != 0 {
            let diag = hypot(rect.width, rect.height)
            let dx = max(0, (diag - rect.width) / 2)
            let dy = max(0, (diag - rect.height) / 2)
            rect = rect.insetBy(dx: -dx, dy: -dy)
        }

        func shadowPad(_ style: ShadowStyle) -> CGFloat {
            guard style.isEnabled else { return 0 }
            let distPad: CGFloat = style.mode == .directional ? CGFloat(abs(style.distance)) : 0
            return ceil(CGFloat(style.radius) * 3.0 + distPad) + 8
        }

        var extraPad: CGFloat = 16
        switch layer.content {
        case .image(_, let border, let shadow):
            let borderPad = border.isEnabled ? CGFloat(border.width) : 0
            extraPad += max(borderPad, shadowPad(shadow))
        case .shape(let props):
            let strokePad = max(CGFloat(props.strokeWidth) * 4.0, 24)
            extraPad += strokePad + shadowPad(props.shadow)
        case .text(let props):
            let strokePad = props.strokeEnabled ? CGFloat(abs(props.strokeWidth)) * 2.5 : 8
            extraPad += strokePad + shadowPad(props.shadow)
        case .stamp(let props):
            let minSide = min(layer.frame.width, layer.frame.height)
            extraPad += max(8, minSide * 0.2) + shadowPad(props.shadow)
        case .customIcon(let props):
            extraPad += 8 + shadowPad(props.shadow)
        case .mosaic:
            extraPad += 8
        }

        return rect.insetBy(dx: -extraPad, dy: -extraPad)
    }

    private static func alphaBoundingRect(in rep: NSBitmapImageRep) -> CGRect? {
        guard let data = rep.bitmapData else { return nil }
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        let bytesPerRow = rep.bytesPerRow
        let spp = rep.samplesPerPixel
        guard width > 0, height > 0, spp >= 4 else { return nil }

        let alphaOffset = rep.bitmapFormat.contains(.alphaFirst) ? 0 : 3
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        for y in 0..<height {
            let row = data.advanced(by: y * bytesPerRow)
            for x in 0..<width {
                if row[x * spp + alphaOffset] > 0 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func drawLayer(
        _ layer: CanvasLayer,
        cg: CGContext,
        canvasSize: CGSize? = nil,
        snapshotProvider: (() -> CGImage?)? = nil
    ) {
        cg.saveGState()
        let needsTransparencyLayer = layer.opacity < 0.999
        cg.setAlpha(CGFloat(layer.opacity))
        if needsTransparencyLayer {
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
        if layer.rotation != 0 {
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: CGFloat(layer.rotation) * .pi / 180.0)
            cg.translateBy(x: -center.x, y: -center.y)
        }

        switch layer.content {
        case .image(let img, let border, let shadow):
            drawStyledImage(img, in: layer.frame, border: border, shadow: shadow, cg: cg)

        case .shape(let props):
            drawShape(props, layer: layer, cg: cg)

        case .text(let props):
            drawText(props, in: layer.frame, cg: cg)

        case .stamp(let props):
            drawStamp(props, in: layer.frame, cg: cg)

        case .customIcon(let props):
            drawCustomIcon(props, in: layer.frame, cg: cg)

        case .mosaic(let props):
            if let snapshot = snapshotProvider?() {
                drawMosaic(props, in: layer.frame, controlPoints: layer.controlPoints, sourceCG: snapshot, canvasSize: canvasSize ?? CGSize(width: snapshot.width, height: snapshot.height), cg: cg)
            } else {
                // Lightweight preview placeholder if no snapshot available
                cg.setFillColor(NSColor.systemGray.withAlphaComponent(0.35).cgColor)
                if let pts = layer.controlPoints, pts.count >= 3 {
                    cg.move(to: pts[0])
                    for p in pts.dropFirst() {
                        cg.addLine(to: p)
                    }
                    cg.closePath()
                    cg.fillPath()
                } else if props.isEllipse {
                    cg.fillEllipse(in: layer.frame)
                } else {
                    cg.fill(layer.frame)
                }
            }
        }

        if needsTransparencyLayer {
            cg.endTransparencyLayer()
        }
        cg.restoreGState()
    }

    static func drawStyledImage(
        _ image: NSImage,
        in rect: CGRect,
        border: BorderStyle,
        shadow: ShadowStyle,
        cg: CGContext
    ) {
        let radius = border.isEnabled ? CGFloat(border.cornerRadius) : 0
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Draw shadow outside clipped image
        if shadow.isEnabled {
            cg.saveGState()
            let shadowColor = shadow.color.nsColor.withAlphaComponent(CGFloat(shadow.opacity)).cgColor
            cg.setShadow(
                offset: CGSize(width: shadow.offsetX, height: shadow.offsetY),
                blur: CGFloat(shadow.radius),
                color: shadowColor
            )
            // Fill only under the image path to cast a clean soft shadow while keeping outside transparent
            cg.addPath(path)
            cg.setFillColor(NSColor.black.withAlphaComponent(0.01).cgColor)
            // Use the image itself if available for natural transparent-window shadows
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.addPath(path)
            cg.clip()
            drawFlippedImage(image, in: rect, cg: cg)
            cg.endTransparencyLayer()
            cg.restoreGState()
            cg.beginPath()
        }

        // Draw crisp clipped image
        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        drawFlippedImage(image, in: rect, cg: cg)
        cg.restoreGState()

        // Draw border
        if border.isEnabled && border.width > 0 {
            cg.saveGState()
            cg.addPath(path)
            cg.setStrokeColor(border.color.cgColor)
            cg.setLineWidth(CGFloat(border.width))
            if border.isDashed {
                cg.setLineDash(phase: 0, lengths: [CGFloat(border.width * 3), CGFloat(border.width * 2)])
            }
            cg.strokePath()
            cg.restoreGState()
        }
    }

    private static func drawFlippedImage(_ image: NSImage, in rect: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: rect.minX, y: rect.maxY)
        cg.scaleBy(x: 1, y: -1)
        let drawRect = CGRect(origin: .zero, size: rect.size)
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            cg.draw(cgImage, in: drawRect)
        } else {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        }
        cg.restoreGState()
    }

    private static func drawExteriorOnlyShadow(
        for path: CGPath,
        bounds: CGRect,
        shadow: ShadowStyle,
        cg: CGContext
    ) {
        let pad = CGFloat(shadow.radius * 3 + abs(shadow.distance)) + 64
        let clipRect = bounds.insetBy(dx: -pad, dy: -pad)

        cg.saveGState()
        cg.addRect(clipRect)
        cg.addPath(path)
        cg.clip(using: .evenOdd)

        let sc = shadow.color.nsColor.withAlphaComponent(CGFloat(shadow.opacity)).cgColor
        cg.setShadow(
            offset: CGSize(width: shadow.offsetX, height: shadow.offsetY),
            blur: CGFloat(shadow.radius),
            color: sc
        )
        cg.addPath(path)
        cg.setFillColor(NSColor.black.cgColor)
        cg.fillPath()
        cg.restoreGState()
    }

    private static func drawShape(_ props: ShapeProperties, layer: CanvasLayer, cg: CGContext) {
        cg.saveGState()
        let useExteriorOnlyShadow = (props.kind == .rectangle || props.kind == .ellipse) && props.fillEnabled && props.shadow.isEnabled
        if props.shadow.isEnabled && !useExteriorOnlyShadow {
            let sc = props.shadow.color.nsColor.withAlphaComponent(CGFloat(props.shadow.opacity)).cgColor
            cg.setShadow(
                offset: CGSize(width: props.shadow.offsetX, height: props.shadow.offsetY),
                blur: CGFloat(props.shadow.radius),
                color: sc
            )
        }
        if props.isDashed {
            cg.setLineDash(phase: 0, lengths: [CGFloat(max(4, props.strokeWidth * 2.5)), CGFloat(max(3, props.strokeWidth * 1.5))])
        }
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        // Wrap multi-part strokes (line/arrow/curvedArrow) with semi-transparent color
        // in a transparency layer so overlapping cap/shaft/head do NOT double-darken.
        let isStrokeOnly = props.kind == .line || props.kind == .polyline || props.kind == .arrow || props.kind == .curvedArrow
        let strokeAlpha = CGFloat(props.strokeColor.alpha)
        let useStrokeGroup = isStrokeOnly && strokeAlpha < 0.999
        let effectiveStrokeCG: CGColor
        if useStrokeGroup {
            cg.setAlpha(strokeAlpha)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            effectiveStrokeCG = props.strokeColor.nsColor.withAlphaComponent(1.0).cgColor
        } else {
            effectiveStrokeCG = props.strokeColor.cgColor
        }

        switch props.kind {
        case .rectangle:
            let maxR = min(layer.frame.width, layer.frame.height) / 2
            let cornerR = min(CGFloat(props.cornerRadius), maxR)
            let path = CGPath(
                roundedRect: layer.frame,
                cornerWidth: cornerR,
                cornerHeight: cornerR,
                transform: nil
            )
            if useExteriorOnlyShadow {
                let halfStroke = (props.strokeEnabled && !props.isDashed && props.strokeWidth > 0) ? CGFloat(props.strokeWidth) / 2.0 : 0
                let outerRect = layer.frame.insetBy(dx: -halfStroke, dy: -halfStroke)
                let outerR = min(min(outerRect.width, outerRect.height) / 2, cornerR + halfStroke)
                let outerPath = CGPath(
                    roundedRect: outerRect,
                    cornerWidth: outerR,
                    cornerHeight: outerR,
                    transform: nil
                )
                drawExteriorOnlyShadow(for: outerPath, bounds: outerRect, shadow: props.shadow, cg: cg)
            }
            let fillAlpha = CGFloat(props.fillColor.alpha * props.fillOpacity)
            if props.fillEnabled && fillAlpha > 0 {
                let effectiveFillCG = props.fillColor.nsColor.withAlphaComponent(fillAlpha).cgColor
                cg.addPath(path)
                cg.setFillColor(effectiveFillCG)
                cg.fillPath()
            }
            if props.strokeEnabled && props.strokeWidth > 0 {
                cg.addPath(path)
                cg.setStrokeColor(props.strokeColor.cgColor)
                cg.setLineWidth(CGFloat(props.strokeWidth))
                cg.strokePath()
            }

        case .ellipse:
            if useExteriorOnlyShadow {
                let halfStroke = (props.strokeEnabled && !props.isDashed && props.strokeWidth > 0) ? CGFloat(props.strokeWidth) / 2.0 : 0
                let outerRect = layer.frame.insetBy(dx: -halfStroke, dy: -halfStroke)
                let outerPath = CGPath(ellipseIn: outerRect, transform: nil)
                drawExteriorOnlyShadow(for: outerPath, bounds: outerRect, shadow: props.shadow, cg: cg)
            }
            let fillAlpha = CGFloat(props.fillColor.alpha * props.fillOpacity)
            if props.fillEnabled && fillAlpha > 0 {
                let effectiveFillCG = props.fillColor.nsColor.withAlphaComponent(fillAlpha).cgColor
                cg.setFillColor(effectiveFillCG)
                cg.fillEllipse(in: layer.frame)
            }
            if props.strokeEnabled && props.strokeWidth > 0 {
                cg.setStrokeColor(props.strokeColor.cgColor)
                cg.setLineWidth(CGFloat(props.strokeWidth))
                cg.strokeEllipse(in: layer.frame)
            }

        case .line:
            let start = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
            let end = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
            cg.setLineCap(props.arrowStartStyle == .round ? .round : .butt)
            cg.setStrokeColor(effectiveStrokeCG)
            cg.setLineWidth(CGFloat(max(1, props.strokeWidth)))
            cg.move(to: start)
            cg.addLine(to: end)
            cg.strokePath()
            if props.arrowStartStyle == .dot {
                drawStartDot(at: start, lineWidth: CGFloat(max(1, props.strokeWidth)), color: effectiveStrokeCG, cg: cg)
            }

        case .polyline:
            guard var pts = layer.controlPoints, pts.count >= 2 else { break }
            let lineWidth = CGFloat(max(1, props.strokeWidth))
            let arrowPos = props.polylineArrowPosition
            let arrowStyle = props.polylineArrowStyle
            let hasStartArrow = (arrowPos == .start || arrowPos == .both) && arrowStyle != .none
            let hasEndArrow = (arrowPos == .end || arrowPos == .both) && arrowStyle != .none
            let headLength = max(14, lineWidth * 3.2)
            let trimAmount = arrowShaftTrim(endStyle: arrowStyle, headLength: headLength, lineWidth: lineWidth)

            let rawStart = pts[0]
            let rawEnd = pts[pts.count - 1]
            let startAngle = atan2(rawStart.y - pts[1].y, rawStart.x - pts[1].x)
            let endAngle = atan2(rawEnd.y - pts[pts.count - 2].y, rawEnd.x - pts[pts.count - 2].x)

            if hasStartArrow {
                let segLen = hypot(pts[1].x - rawStart.x, pts[1].y - rawStart.y)
                let trim = min(trimAmount, segLen * 0.85)
                pts[0] = CGPoint(x: rawStart.x - cos(startAngle) * trim, y: rawStart.y - sin(startAngle) * trim)
            }
            if hasEndArrow {
                let lastIdx = pts.count - 1
                let segLen = hypot(rawEnd.x - pts[lastIdx - 1].x, rawEnd.y - pts[lastIdx - 1].y)
                let trim = min(trimAmount, segLen * 0.85)
                pts[lastIdx] = CGPoint(x: rawEnd.x - cos(endAngle) * trim, y: rawEnd.y - sin(endAngle) * trim)
            }

            let useButtCap = hasStartArrow || hasEndArrow || props.arrowStartStyle != .round
            cg.setLineCap(useButtCap ? .butt : .round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(effectiveStrokeCG)
            cg.setLineWidth(lineWidth)
            cg.move(to: pts[0])
            for i in 1..<pts.count {
                cg.addLine(to: pts[i])
            }
            cg.strokePath()

            cg.setLineDash(phase: 0, lengths: [])
            if hasStartArrow {
                drawArrowEnd(style: arrowStyle, tip: rawStart, angle: startAngle, headLength: headLength, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
            } else if props.arrowStartStyle == .dot {
                drawStartDot(at: rawStart, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
            }
            if hasEndArrow {
                drawArrowEnd(style: arrowStyle, tip: rawEnd, angle: endAngle, headLength: headLength, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
            }

        case .arrow:
            let start = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
            let end = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
            let lineWidth = CGFloat(max(2, props.strokeWidth))
            let totalLen = hypot(end.x - start.x, end.y - start.y)
            guard totalLen > 0.5 else { break }
            let angle = atan2(end.y - start.y, end.x - start.x)

            let headLength = max(14, lineWidth * 3.2)
            let trimEnd = arrowShaftTrim(endStyle: props.arrowEndStyle, headLength: headLength, lineWidth: lineWidth)
            let effectiveLen = max(0, totalLen - trimEnd)
            let shaftEnd = CGPoint(x: start.x + cos(angle) * effectiveLen, y: start.y + sin(angle) * effectiveLen)

            // Draw shaft with flat butt cap when an arrowhead is present so it NEVER pokes past the tip
            cg.setLineCap(props.arrowEndStyle == .none && props.arrowStartStyle == .round ? .round : .butt)
            cg.setStrokeColor(effectiveStrokeCG)
            cg.setLineWidth(lineWidth)
            if effectiveLen > 0.5 {
                cg.move(to: start)
                cg.addLine(to: shaftEnd)
                cg.strokePath()
            }

            cg.setLineDash(phase: 0, lengths: [])
            if props.arrowStartStyle == .round {
                cg.setFillColor(effectiveStrokeCG)
                let r = lineWidth / 2
                cg.fillEllipse(in: CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2))
            } else if props.arrowStartStyle == .dot {
                drawStartDot(at: start, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
            }

            drawArrowEnd(style: props.arrowEndStyle, tip: end, angle: angle, headLength: headLength, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)

        case .curvedArrow:
            guard let pts = layer.controlPoints, pts.count >= 2 else { break }
            let lineWidth = CGFloat(max(2, props.strokeWidth))
            let headLength = max(14, lineWidth * 3.2)
            let trimEnd = arrowShaftTrim(endStyle: props.arrowEndStyle, headLength: headLength, lineWidth: lineWidth)

            let n = pts.count
            let p2 = pts[n - 1]
            let (path, cutPt) = buildSmoothCurvePathWithEnd(points: pts, handles: layer.handleOffsets, trimEndLength: trimEnd)

            // Aim arrowhead directly along the vector from the trimmed shaft end to the tip.
            // On tight curves this keeps the shaft entering the exact dead center of the arrowhead base!
            let endAngle: CGFloat
            if hypot(p2.x - cutPt.x, p2.y - cutPt.y) > 0.5 {
                endAngle = atan2(p2.y - cutPt.y, p2.x - cutPt.x)
            } else {
                let p1 = pts[n - 2]
                endAngle = atan2(p2.y - p1.y, p2.x - p1.x)
            }

            cg.setLineCap(props.arrowEndStyle == .none && props.arrowStartStyle == .round ? .round : .butt)
            cg.setStrokeColor(effectiveStrokeCG)
            cg.setLineWidth(lineWidth)
            cg.addPath(path)
            cg.strokePath()

            cg.setLineDash(phase: 0, lengths: [])
            if let first = pts.first {
                if props.arrowStartStyle == .round {
                    cg.setFillColor(effectiveStrokeCG)
                    let r = lineWidth / 2
                    cg.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
                } else if props.arrowStartStyle == .dot {
                    drawStartDot(at: first, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
                }
            }

            drawArrowEnd(style: props.arrowEndStyle, tip: p2, angle: endAngle, headLength: headLength, lineWidth: lineWidth, color: effectiveStrokeCG, cg: cg)
        }

        if useStrokeGroup {
            cg.endTransparencyLayer()
        }
        cg.restoreGState()
    }

    private static func arrowShaftTrim(endStyle: ArrowEndStyle, headLength: CGFloat, lineWidth: CGFloat) -> CGFloat {
        switch endStyle {
        case .triangle:
            return headLength * 0.62
        case .diamond:
            return headLength * 0.9
        case .dot:
            return max(5, lineWidth * 0.9)
        case .open:
            return lineWidth * 0.5
        case .none:
            return 0
        }
    }

    private static func drawStartDot(at point: CGPoint, lineWidth: CGFloat, color: CGColor, cg: CGContext) {
        let r = max(5, lineWidth * 1.15)
        cg.setFillColor(color)
        cg.fillEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
    }

    private static func drawArrowEnd(
        style: ArrowEndStyle,
        tip: CGPoint,
        angle: CGFloat,
        headLength: CGFloat,
        lineWidth: CGFloat,
        color: CGColor,
        cg: CGContext
    ) {
        let headAngle: CGFloat = .pi / 6.0
        switch style {
        case .triangle:
            let p1 = CGPoint(x: tip.x - headLength * cos(angle - headAngle), y: tip.y - headLength * sin(angle - headAngle))
            let p2 = CGPoint(x: tip.x - headLength * cos(angle + headAngle), y: tip.y - headLength * sin(angle + headAngle))
            cg.setFillColor(color)
            cg.move(to: tip)
            cg.addLine(to: p1)
            cg.addLine(to: p2)
            cg.closePath()
            cg.fillPath()

        case .open:
            let p1 = CGPoint(x: tip.x - headLength * cos(angle - headAngle), y: tip.y - headLength * sin(angle - headAngle))
            let p2 = CGPoint(x: tip.x - headLength * cos(angle + headAngle), y: tip.y - headLength * sin(angle + headAngle))
            cg.setStrokeColor(color)
            cg.setLineWidth(max(2, lineWidth * 0.85))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: p1)
            cg.addLine(to: tip)
            cg.addLine(to: p2)
            cg.strokePath()

        case .diamond:
            let halfLen = headLength * 0.55
            let halfWid = headLength * 0.38
            let back = CGPoint(x: tip.x - halfLen * 2 * cos(angle), y: tip.y - halfLen * 2 * sin(angle))
            let mid = CGPoint(x: tip.x - halfLen * cos(angle), y: tip.y - halfLen * sin(angle))
            let left = CGPoint(x: mid.x + halfWid * sin(angle), y: mid.y - halfWid * cos(angle))
            let right = CGPoint(x: mid.x - halfWid * sin(angle), y: mid.y + halfWid * cos(angle))
            cg.setFillColor(color)
            cg.move(to: tip)
            cg.addLine(to: left)
            cg.addLine(to: back)
            cg.addLine(to: right)
            cg.closePath()
            cg.fillPath()

        case .dot:
            let r = max(6, lineWidth * 1.25)
            cg.setFillColor(color)
            cg.fillEllipse(in: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2))

        case .none:
            break
        }
    }

    /// Computes the cubic Bezier control points (cp1, cp2) for segment [i -> i+1],
    /// honoring custom Bezier tangent handle offsets if set, otherwise falling back to smooth Catmull-Rom.
    static func segmentControlPoints(
        points: [CGPoint],
        handles: [BezierHandleOffset]?,
        segmentIndex i: Int
    ) -> (cp1: CGPoint, cp2: CGPoint) {
        let p0 = i > 0 ? points[i - 1] : points[i]
        let p1 = points[i]
        let p2 = points[i + 1]
        let p3 = (i + 2 < points.count) ? points[i + 2] : p2

        let autoCp1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6.0, y: p1.y + (p2.y - p0.y) / 6.0)
        let autoCp2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6.0, y: p2.y - (p3.y - p1.y) / 6.0)

        let cp1: CGPoint
        if let h = handles, i < h.count, h[i].hasCustomOut {
            cp1 = CGPoint(x: p1.x + h[i].outOffset.x, y: p1.y + h[i].outOffset.y)
        } else {
            cp1 = autoCp1
        }

        let cp2: CGPoint
        if let h = handles, (i + 1) < h.count, h[i + 1].hasCustomIn {
            cp2 = CGPoint(x: p2.x + h[i + 1].inOffset.x, y: p2.y + h[i + 1].inOffset.y)
        } else {
            cp2 = autoCp2
        }

        return (cp1, cp2)
    }

    private static func buildSmoothCurvePathWithEnd(points: [CGPoint], handles: [BezierHandleOffset]? = nil, trimEndLength: CGFloat = 0) -> (CGPath, CGPoint) {
        let path = CGMutablePath()
        guard let first = points.first else { return (path, .zero) }
        path.move(to: first)
        if points.count == 2 {
            let p1 = points[0]
            let p2 = points[1]
            let hasCustom = (handles?.first?.hasCustomOut == true) || ((handles?.count ?? 0) > 1 && handles?[1].hasCustomIn == true)
            if hasCustom {
                let (cp1, cp2) = segmentControlPoints(points: points, handles: handles, segmentIndex: 0)
                if trimEndLength > 0 {
                    let tCut = cubicTrimParameter(p0: p1, p1: cp1, p2: cp2, p3: p2, trimLength: trimEndLength)
                    let (ncp1, ncp2, np3) = cubicPrefix(p0: p1, p1: cp1, p2: cp2, p3: p2, t: tCut)
                    path.addCurve(to: np3, control1: ncp1, control2: ncp2)
                    return (path, np3)
                } else {
                    path.addCurve(to: p2, control1: cp1, control2: cp2)
                    return (path, cp2)
                }
            }
            let len = hypot(p2.x - p1.x, p2.y - p1.y)
            if trimEndLength > 0 && len > trimEndLength {
                let ratio = (len - trimEndLength) / len
                let endPt = CGPoint(x: p1.x + (p2.x - p1.x) * ratio, y: p1.y + (p2.y - p1.y) * ratio)
                path.addLine(to: endPt)
                return (path, endPt)
            } else {
                path.addLine(to: p2)
                return (path, p1)
            }
        }
        var lastCutPoint = points[points.count - 2]
        // Catmull-Rom / custom Bezier cubic conversion for smooth pen-like curves
        for i in 0..<(points.count - 1) {
            let p1 = points[i]
            let p2 = points[i + 1]
            let (cp1, cp2) = segmentControlPoints(points: points, handles: handles, segmentIndex: i)

            let isLast = (i == points.count - 2)
            if isLast && trimEndLength > 0 {
                // Find t along final cubic Bezier that is trimEndLength before p2, then split via de Casteljau
                let tCut = cubicTrimParameter(p0: p1, p1: cp1, p2: cp2, p3: p2, trimLength: trimEndLength)
                let (ncp1, ncp2, np3) = cubicPrefix(p0: p1, p1: cp1, p2: cp2, p3: p2, t: tCut)
                path.addCurve(to: np3, control1: ncp1, control2: ncp2)
                lastCutPoint = np3
            } else {
                path.addCurve(to: p2, control1: cp1, control2: cp2)
                lastCutPoint = p1
            }
        }
        return (path, lastCutPoint)
    }

    private static func cubicTrimParameter(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, trimLength: CGFloat) -> CGFloat {
        let steps = 128
        var accum: CGFloat = 0
        var prev = p3
        var prevT: CGFloat = 1.0
        for s in 1...steps {
            let t = 1.0 - CGFloat(s) / CGFloat(steps)
            let pt = cubicPoint(p0: p0, p1: p1, p2: p2, p3: p3, t: t)
            let d = hypot(prev.x - pt.x, prev.y - pt.y)
            if accum + d >= trimLength && d > 0.0001 {
                let frac = (trimLength - accum) / d
                return max(0.02, prevT + (t - prevT) * frac)
            }
            accum += d
            prev = pt
            prevT = t
        }
        return 0.02
    }

    private static func cubicPoint(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        return CGPoint(
            x: mt*mt*mt*p0.x + 3*mt*mt*t*p1.x + 3*mt*t*t*p2.x + t*t*t*p3.x,
            y: mt*mt*mt*p0.y + 3*mt*mt*t*p1.y + 3*mt*t*t*p2.y + t*t*t*p3.y
        )
    }

    private static func cubicPrefix(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, t: CGFloat) -> (CGPoint, CGPoint, CGPoint) {
        let q0 = CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
        let q1 = CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
        let q2 = CGPoint(x: p2.x + (p3.x - p2.x) * t, y: p2.y + (p3.y - p2.y) * t)
        let r0 = CGPoint(x: q0.x + (q1.x - q0.x) * t, y: q0.y + (q1.y - q0.y) * t)
        let r1 = CGPoint(x: q1.x + (q2.x - q1.x) * t, y: q1.y + (q2.y - q1.y) * t)
        let s0 = CGPoint(x: r0.x + (r1.x - r0.x) * t, y: r0.y + (r1.y - r0.y) * t)
        return (q0, r0, s0)
    }

    private static func resolveFont(name: String, size: CGFloat, isBold: Bool, isItalic: Bool) -> NSFont {
        var font = EmbeddedFontManager.shared.nsFont(for: name, size: size)
        let isMultiWeight = (EmbeddedFontManager.shared.family(for: name)?.weights.count ?? 0) > 1
        var traits: NSFontTraitMask = []
        // Don't override explicit weight selection on multi-weight embedded fonts
        if isBold && !isMultiWeight { traits.insert(.boldFontMask) }
        if isItalic { traits.insert(.italicFontMask) }
        if !traits.isEmpty {
            font = NSFontManager.shared.convert(font, toHaveTrait: traits)
        }
        return font
    }

    /// Computes a snug bounding rect for a text layer based on its current text, font, size, and padding,
    /// keeping the box centered around `center`.
    static func idealTextFrame(for props: TextProperties, centeredAt center: CGPoint) -> CGRect {
        let font = resolveFont(name: props.fontName, size: CGFloat(props.fontSize), isBold: props.isBold, isItalic: props.isItalic)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = props.alignment.nsTextAlignment
        paragraph.lineBreakMode = .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph
        ]
        let sample = props.text.isEmpty ? " " : props.text
        let measured = (sample as NSString).boundingRect(
            with: CGSize(width: 2400, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let pad = props.backgroundEnabled ? CGFloat(props.backgroundPadding) : 6
        let strokePad: CGFloat = props.strokeEnabled ? CGFloat(abs(props.strokeWidth)) : 0
        let w = max(28, ceil(measured.width) + (pad + strokePad) * 2 + 4)
        let h = max(24, ceil(measured.height) + (pad + strokePad) * 2)
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }

    private static func drawText(_ props: TextProperties, in rect: CGRect, cg: CGContext) {
        cg.saveGState()

        if props.backgroundEnabled {
            let inset = props.backgroundBorderEnabled ? CGFloat(props.backgroundBorderWidth) / 2.0 : 0
            let bgRect = rect.insetBy(dx: inset, dy: inset)
            let bgPath = CGPath(
                roundedRect: bgRect,
                cornerWidth: CGFloat(props.backgroundCornerRadius),
                cornerHeight: CGFloat(props.backgroundCornerRadius),
                transform: nil
            )
            let bgAlpha = CGFloat(props.backgroundColor.alpha * props.backgroundOpacity)
            if bgAlpha > 0 {
                cg.saveGState()
                if props.backgroundShadow.isEnabled {
                    let s = props.backgroundShadow
                    let shadowColor = s.color.nsColor.withAlphaComponent(CGFloat(s.opacity)).cgColor
                    cg.setShadow(
                        offset: CGSize(width: s.offsetX, height: s.offsetY),
                        blur: CGFloat(s.radius),
                        color: shadowColor
                    )
                }
                cg.addPath(bgPath)
                let bgFillCG = props.backgroundColor.nsColor.withAlphaComponent(bgAlpha).cgColor
                cg.setFillColor(bgFillCG)
                cg.fillPath()
                cg.restoreGState()
            }

            if props.backgroundBorderEnabled && props.backgroundBorderWidth > 0 {
                cg.addPath(bgPath)
                let borderCG = props.backgroundBorderColor.nsColor
                    .withAlphaComponent(CGFloat(props.backgroundBorderColor.alpha * props.backgroundBorderOpacity))
                    .cgColor
                cg.setStrokeColor(borderCG)
                cg.setLineWidth(CGFloat(props.backgroundBorderWidth))
                cg.strokePath()
            }
        }

        let font = resolveFont(name: props.fontName, size: CGFloat(props.fontSize), isBold: props.isBold, isItalic: props.isItalic)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = props.alignment.nsTextAlignment
        paragraph.lineBreakMode = .byWordWrapping

        var fillAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: props.textColor.nsColor,
            .paragraphStyle: paragraph
        ]

        if props.shadow.isEnabled {
            let nsShadow = NSShadow()
            nsShadow.shadowColor = props.shadow.color.nsColor.withAlphaComponent(CGFloat(props.shadow.opacity))
            nsShadow.shadowBlurRadius = CGFloat(props.shadow.radius)
            nsShadow.shadowOffset = NSSize(width: props.shadow.offsetX, height: -props.shadow.offsetY)
            fillAttributes[.shadow] = nsShadow
        }

        let padding = props.backgroundEnabled ? CGFloat(props.backgroundPadding) : 4
        let innerRect = rect.insetBy(dx: padding, dy: padding)
        let nsText = props.text as NSString
        let measured = nsText.boundingRect(
            with: CGSize(width: max(1, innerRect.width), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: fillAttributes
        )
        let drawY = innerRect.minY + (innerRect.height - measured.height) / 2.0
        let textRect = CGRect(x: innerRect.minX, y: drawY, width: max(1, innerRect.width), height: max(measured.height, 1))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        // True outer stroke: draw doubled stroke-only pass behind, then crisp fill pass on top
        if props.strokeEnabled && props.strokeWidth > 0 {
            var strokeAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.clear,
                .strokeColor: props.strokeColor.nsColor,
                .strokeWidth: abs(props.strokeWidth) * 2.0,
                .paragraphStyle: paragraph
            ]
            if let sh = fillAttributes[.shadow] {
                strokeAttributes[.shadow] = sh
                fillAttributes.removeValue(forKey: .shadow)
            }
            nsText.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: strokeAttributes)
        }

        nsText.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: fillAttributes)
        NSGraphicsContext.restoreGraphicsState()

        cg.restoreGState()
    }

    private static func drawStamp(_ props: StampProperties, in rect: CGRect, cg: CGContext) {
        cg.saveGState()
        if props.shadow.isEnabled {
            let sc = props.shadow.color.nsColor.withAlphaComponent(CGFloat(props.shadow.opacity)).cgColor
            cg.setShadow(
                offset: CGSize(width: props.shadow.offsetX, height: props.shadow.offsetY),
                blur: CGFloat(props.shadow.radius),
                color: sc
            )
        }

        let minSide = min(rect.width, rect.height)
        switch props.kind {
        case .circleNumber:
            if props.backgroundEnabled {
                cg.setFillColor(props.color.cgColor)
                cg.fillEllipse(in: rect)
            }
            drawCenteredString("\(props.number)", color: props.textColor.nsColor, size: minSide * (props.backgroundEnabled ? 0.56 : 0.72), in: rect, cg: cg)

        case .squareNumber:
            if props.backgroundEnabled {
                let path = CGPath(roundedRect: rect, cornerWidth: minSide * 0.22, cornerHeight: minSide * 0.22, transform: nil)
                cg.addPath(path)
                cg.setFillColor(props.color.cgColor)
                cg.fillPath()
            }
            drawCenteredString("\(props.number)", color: props.textColor.nsColor, size: minSide * (props.backgroundEnabled ? 0.56 : 0.72), in: rect, cg: cg)

        case .checkMark:
            if props.backgroundEnabled {
                cg.setFillColor(props.color.cgColor)
                cg.fillEllipse(in: rect)
            }
            cg.setStrokeColor(props.textColor.cgColor)
            cg.setLineWidth(max(2.5, minSide * 0.12))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: CGPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.52))
            cg.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.70))
            cg.addLine(to: CGPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.34))
            cg.strokePath()

        case .arrowRight:
            drawArrowStamp(props, in: rect, cg: cg)

        case .pin:
            cg.setFillColor(props.color.cgColor)
            let circleRect = CGRect(x: rect.minX + rect.width * 0.12, y: rect.minY, width: rect.width * 0.76, height: rect.height * 0.72)
            cg.fillEllipse(in: circleRect)
            cg.move(to: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.minY + rect.height * 0.55))
            cg.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            cg.addLine(to: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.minY + rect.height * 0.55))
            cg.closePath()
            cg.fillPath()
            cg.setFillColor(props.textColor.cgColor)
            let inner = circleRect.insetBy(dx: circleRect.width * 0.28, dy: circleRect.height * 0.28)
            cg.fillEllipse(in: inner)

        case .exclamation:
            if props.backgroundEnabled {
                cg.setFillColor(props.color.cgColor)
                cg.fillEllipse(in: rect)
            }
            drawCenteredString("!", color: props.textColor.nsColor, size: minSide * (props.backgroundEnabled ? 0.62 : 0.78), in: rect, cg: cg)

        case .settings:
            drawSymbolBadge("gearshape.fill", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .folder:
            drawSymbolBadge("folder.fill", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .search:
            drawSymbolBadge("magnifyingglass", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .copy:
            drawSymbolBadge("doc.on.doc.fill", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .thumbsUp:
            drawSymbolBadge("hand.thumbsup.fill", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .thumbsDown:
            drawSymbolBadge("hand.thumbsdown.fill", bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.nsColor, in: rect, cg: cg)
        case .plus, .minus, .multiply, .divide, .plusMinus, .equal:
            drawMathSymbolStamp(props.kind, bgEnabled: props.backgroundEnabled, bgColor: props.color.cgColor, fgColor: props.textColor.cgColor, in: rect, cg: cg)
        }

        cg.restoreGState()
    }

    private static func drawMathSymbolStamp(
        _ kind: StampKind,
        bgEnabled: Bool,
        bgColor: CGColor,
        fgColor: CGColor,
        in rect: CGRect,
        cg: CGContext
    ) {
        let minSide = min(rect.width, rect.height)
        let cx = rect.midX
        let cy = rect.midY
        let strokeW = max(2.2, minSide * 0.115)
        let halfLen = minSide * (bgEnabled ? 0.23 : 0.30)

        if bgEnabled {
            cg.setFillColor(bgColor)
            cg.fillEllipse(in: rect)
        }

        cg.setStrokeColor(fgColor)
        cg.setFillColor(fgColor)
        cg.setLineWidth(strokeW)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        switch kind {
        case .plus:
            cg.move(to: CGPoint(x: cx - halfLen, y: cy))
            cg.addLine(to: CGPoint(x: cx + halfLen, y: cy))
            cg.move(to: CGPoint(x: cx, y: cy - halfLen))
            cg.addLine(to: CGPoint(x: cx, y: cy + halfLen))
            cg.strokePath()

        case .minus:
            cg.move(to: CGPoint(x: cx - halfLen, y: cy))
            cg.addLine(to: CGPoint(x: cx + halfLen, y: cy))
            cg.strokePath()

        case .multiply:
            let d = halfLen * 0.78
            cg.move(to: CGPoint(x: cx - d, y: cy - d))
            cg.addLine(to: CGPoint(x: cx + d, y: cy + d))
            cg.move(to: CGPoint(x: cx - d, y: cy + d))
            cg.addLine(to: CGPoint(x: cx + d, y: cy - d))
            cg.strokePath()

        case .divide:
            cg.move(to: CGPoint(x: cx - halfLen, y: cy))
            cg.addLine(to: CGPoint(x: cx + halfLen, y: cy))
            cg.strokePath()
            let dotR = max(1.6, minSide * 0.068)
            let dotOffset = minSide * 0.175
            cg.fillEllipse(in: CGRect(x: cx - dotR, y: cy - dotOffset - dotR, width: dotR * 2, height: dotR * 2))
            cg.fillEllipse(in: CGRect(x: cx - dotR, y: cy + dotOffset - dotR, width: dotR * 2, height: dotR * 2))

        case .plusMinus:
            let pmHalf = halfLen * 0.85
            let plusCenterY = cy - minSide * 0.065
            let minusY = cy + minSide * 0.185
            cg.move(to: CGPoint(x: cx - pmHalf, y: plusCenterY))
            cg.addLine(to: CGPoint(x: cx + pmHalf, y: plusCenterY))
            cg.move(to: CGPoint(x: cx, y: plusCenterY - pmHalf * 0.88))
            cg.addLine(to: CGPoint(x: cx, y: plusCenterY + pmHalf * 0.88))
            cg.move(to: CGPoint(x: cx - pmHalf, y: minusY))
            cg.addLine(to: CGPoint(x: cx + pmHalf, y: minusY))
            cg.strokePath()

        case .equal:
            let gap = minSide * 0.095
            cg.move(to: CGPoint(x: cx - halfLen, y: cy - gap))
            cg.addLine(to: CGPoint(x: cx + halfLen, y: cy - gap))
            cg.move(to: CGPoint(x: cx - halfLen, y: cy + gap))
            cg.addLine(to: CGPoint(x: cx + halfLen, y: cy + gap))
            cg.strokePath()

        default:
            break
        }
    }

    private static func drawArrowStamp(_ props: StampProperties, in rect: CGRect, cg: CGContext) {
        let minSide = min(rect.width, rect.height)
        let x0 = rect.minX
        let y0 = rect.minY
        let w = rect.width
        let h = rect.height

        switch props.arrowStyle {
        case .classic:
            cg.setFillColor(props.color.cgColor)
            cg.move(to: CGPoint(x: x0, y: y0 + h * 0.32))
            cg.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.32))
            cg.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.12))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.58, y: rect.maxY - h * 0.12))
            cg.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.68))
            cg.addLine(to: CGPoint(x: x0, y: y0 + h * 0.68))
            cg.closePath()
            cg.fillPath()

        case .notched:
            cg.setFillColor(props.color.cgColor)
            cg.move(to: CGPoint(x: x0 + w * 0.04, y: y0 + h * 0.24))
            cg.addLine(to: CGPoint(x: x0 + w * 0.56, y: y0 + h * 0.24))
            cg.addLine(to: CGPoint(x: x0 + w * 0.48, y: y0 + h * 0.08))
            cg.addLine(to: CGPoint(x: x0 + w * 0.98, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.48, y: y0 + h * 0.92))
            cg.addLine(to: CGPoint(x: x0 + w * 0.56, y: y0 + h * 0.76))
            cg.addLine(to: CGPoint(x: x0 + w * 0.04, y: y0 + h * 0.76))
            cg.addLine(to: CGPoint(x: x0 + w * 0.22, y: rect.midY))
            cg.closePath()
            cg.fillPath()

        case .chevron:
            cg.setStrokeColor(props.color.cgColor)
            cg.setLineWidth(max(3, minSide * 0.18))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: CGPoint(x: x0 + w * 0.28, y: y0 + h * 0.14))
            cg.addLine(to: CGPoint(x: x0 + w * 0.74, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.28, y: y0 + h * 0.86))
            cg.strokePath()

        case .doubleChevron:
            cg.setStrokeColor(props.color.cgColor)
            cg.setLineWidth(max(2.5, minSide * 0.14))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            // Left chevron
            cg.move(to: CGPoint(x: x0 + w * 0.14, y: y0 + h * 0.18))
            cg.addLine(to: CGPoint(x: x0 + w * 0.48, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.14, y: y0 + h * 0.82))
            // Right chevron
            cg.move(to: CGPoint(x: x0 + w * 0.50, y: y0 + h * 0.18))
            cg.addLine(to: CGPoint(x: x0 + w * 0.84, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.50, y: y0 + h * 0.82))
            cg.strokePath()

        case .doubleHeaded:
            cg.setFillColor(props.color.cgColor)
            cg.move(to: CGPoint(x: x0, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.30, y: y0 + h * 0.16))
            cg.addLine(to: CGPoint(x: x0 + w * 0.30, y: y0 + h * 0.35))
            cg.addLine(to: CGPoint(x: x0 + w * 0.70, y: y0 + h * 0.35))
            cg.addLine(to: CGPoint(x: x0 + w * 0.70, y: y0 + h * 0.16))
            cg.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.70, y: y0 + h * 0.84))
            cg.addLine(to: CGPoint(x: x0 + w * 0.70, y: y0 + h * 0.65))
            cg.addLine(to: CGPoint(x: x0 + w * 0.30, y: y0 + h * 0.65))
            cg.addLine(to: CGPoint(x: x0 + w * 0.30, y: y0 + h * 0.84))
            cg.closePath()
            cg.fillPath()

        case .slim:
            cg.setStrokeColor(props.color.cgColor)
            cg.setLineWidth(max(2.5, minSide * 0.11))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: CGPoint(x: x0 + w * 0.10, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.86, y: rect.midY))
            cg.move(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.22))
            cg.addLine(to: CGPoint(x: x0 + w * 0.88, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.78))
            cg.strokePath()

        case .circleBadge:
            if props.backgroundEnabled {
                cg.setFillColor(props.color.cgColor)
                cg.fillEllipse(in: rect)
            }
            cg.setStrokeColor(props.textColor.cgColor)
            cg.setLineWidth(max(2.5, minSide * 0.10))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: CGPoint(x: x0 + w * 0.26, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.72, y: rect.midY))
            cg.move(to: CGPoint(x: x0 + w * 0.52, y: y0 + h * 0.30))
            cg.addLine(to: CGPoint(x: x0 + w * 0.74, y: rect.midY))
            cg.addLine(to: CGPoint(x: x0 + w * 0.52, y: y0 + h * 0.70))
            cg.strokePath()

        case .curved:
            cg.setFillColor(props.color.cgColor)
            // Sweeping curved right-turn arrow
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x0 + w * 0.08, y: y0 + h * 0.86))
            path.addQuadCurve(
                to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.26),
                control: CGPoint(x: x0 + w * 0.10, y: y0 + h * 0.26)
            )
            path.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.08))
            path.addLine(to: CGPoint(x: x0 + w * 0.96, y: y0 + h * 0.40))
            path.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.72))
            path.addLine(to: CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.54))
            path.addQuadCurve(
                to: CGPoint(x: x0 + w * 0.08, y: y0 + h * 0.86),
                control: CGPoint(x: x0 + w * 0.26, y: y0 + h * 0.54)
            )
            path.closeSubpath()
            cg.addPath(path)
            cg.fillPath()
        }
    }

    private static func drawSymbolBadge(_ symbolName: String, bgEnabled: Bool, bgColor: CGColor, fgColor: NSColor, in rect: CGRect, cg: CGContext) {
        if bgEnabled {
            cg.setFillColor(bgColor)
            cg.fillEllipse(in: rect)
        }

        let minSide = min(rect.width, rect.height)
        let config = NSImage.SymbolConfiguration(pointSize: max(10, minSide * (bgEnabled ? 0.48 : 0.64)), weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [fgColor]))
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }

        let symSize = symbol.size
        let target = CGRect(
            x: -symSize.width / 2,
            y: -symSize.height / 2,
            width: symSize.width,
            height: symSize.height
        )
        cg.saveGState()
        cg.translateBy(x: rect.midX, y: rect.midY)
        cg.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
    }

    private static func drawCenteredString(_ text: String, color: NSColor, size: CGFloat, in rect: CGRect, cg: CGContext) {
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let str = text as NSString
        let strSize = str.size(withAttributes: attrs)
        let target = CGRect(
            x: rect.midX - strSize.width / 2,
            y: rect.midY - strSize.height / 2,
            width: strSize.width,
            height: strSize.height
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        str.draw(in: target, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawCustomIcon(_ props: CustomIconProperties, in rect: CGRect, cg: CGContext) {
        guard let rawImage = CustomIconStore.shared.image(for: props.iconID) else {
            cg.setStrokeColor(NSColor.systemRed.cgColor)
            cg.setLineWidth(1.5)
            cg.stroke(rect)
            return
        }

        let imageToDraw: NSImage
        if props.tintEnabled {
            imageToDraw = tintedImage(rawImage, color: props.tintColor.nsColor, targetSize: rect.size)
        } else {
            imageToDraw = rawImage
        }

        cg.saveGState()
        if props.shadow.isEnabled {
            let sc = props.shadow.color.nsColor.withAlphaComponent(CGFloat(props.shadow.opacity)).cgColor
            cg.setShadow(
                offset: CGSize(width: props.shadow.offsetX, height: props.shadow.offsetY),
                blur: CGFloat(props.shadow.radius),
                color: sc
            )
        }
        drawFlippedImage(imageToDraw, in: rect, cg: cg)
        cg.restoreGState()
    }

    private static func tintedImage(_ image: NSImage, color: NSColor, targetSize: CGSize) -> NSImage {
        let size = targetSize.width > 0 && targetSize.height > 0 ? targetSize : image.size
        let result = NSImage(size: size)
        result.lockFocus()
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
        color.set()
        CGRect(origin: .zero, size: size).fill(using: .sourceAtop)
        result.unlockFocus()
        return result
    }

    private static func drawMosaic(_ props: MosaicProperties, in rect: CGRect, controlPoints: [CGPoint]? = nil, sourceCG: CGImage, canvasSize: CGSize, cg: CGContext) {
        guard rect.width > 1, rect.height > 1 else { return }

        let imgW = CGFloat(sourceCG.width)
        let imgH = CGFloat(sourceCG.height)
        guard imgW > 0, imgH > 0, canvasSize.width > 0, canvasSize.height > 0 else { return }

        let ciInput = CIImage(cgImage: sourceCG)
        let scaleX = imgW / canvasSize.width
        let scaleY = imgH / canvasSize.height
        let maxScale = max(scaleX, scaleY)

        // Convert top-left logical rect to CoreImage bottom-left pixel rect
        let pixelRect = CGRect(
            x: rect.minX * scaleX,
            y: (canvasSize.height - rect.maxY) * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        )
        let clampedPixelRect = pixelRect.intersection(ciInput.extent)
        guard !clampedPixelRect.isEmpty else { return }

        let blurRadius = max(6.0, props.intensity * 2.2) * Double(maxScale)
        let pad: CGFloat = props.mode == .blur
            ? max(32, CGFloat(blurRadius) * 3.0)
            : max(24, CGFloat(props.intensity) * 3.0 * maxScale)
        let regionExtent = clampedPixelRect.insetBy(dx: -pad, dy: -pad).intersection(ciInput.extent)
        guard !regionExtent.isEmpty else { return }

        let croppedInput = ciInput.cropped(to: regionExtent)
        let filtered: CIImage?

        switch props.mode {
        case .pixelate:
            if let filter = CIFilter(name: "CIPixellate") {
                filter.setValue(croppedInput, forKey: kCIInputImageKey)
                filter.setValue(max(4, props.intensity * Double(maxScale)), forKey: kCIInputScaleKey)
                filtered = filter.outputImage?.cropped(to: clampedPixelRect)
            } else {
                filtered = nil
            }
        case .blur:
            if let filter = CIFilter(name: "CIGaussianBlur") {
                filter.setValue(croppedInput.clampedToExtent(), forKey: kCIInputImageKey)
                filter.setValue(blurRadius, forKey: kCIInputRadiusKey)
                filtered = filter.outputImage?.cropped(to: clampedPixelRect)
            } else {
                filtered = nil
            }
        }

        guard let outputCI = filtered,
              let outputCG = ciContext.createCGImage(outputCI, from: outputCI.extent) else { return }

        let drawRect = CGRect(
            x: clampedPixelRect.minX / scaleX,
            y: canvasSize.height - clampedPixelRect.maxY / scaleY,
            width: clampedPixelRect.width / scaleX,
            height: clampedPixelRect.height / scaleY
        )

        cg.saveGState()
        if let pts = controlPoints, pts.count >= 3 {
            cg.move(to: pts[0])
            for p in pts.dropFirst() {
                cg.addLine(to: p)
            }
            cg.closePath()
        } else if props.isEllipse {
            cg.addEllipse(in: rect)
        } else if props.cornerRadiusEnabled && props.cornerRadius > 0 {
            let maxR = min(rect.width, rect.height) / 2.0
            let r = min(CGFloat(props.cornerRadius), maxR)
            let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
            cg.addPath(path)
        } else {
            cg.addRect(rect)
        }
        cg.clip()

        // Replace underlying unblurred pixels cleanly so sharp text never bleeds through
        cg.setBlendMode(.copy)
        // Draw filtered region straight into logical top-left rect (unflipping CGImage vertically)
        cg.translateBy(x: drawRect.minX, y: drawRect.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(outputCG, in: CGRect(origin: .zero, size: drawRect.size))

        cg.restoreGState()
    }

    private static func drawWatermark(_ config: WatermarkConfig, in bounds: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.setAlpha(CGFloat(config.opacity))

        switch config.type {
        case .text:
            guard !config.text.isEmpty else {
                cg.restoreGState()
                return
            }
            let font = EmbeddedFontManager.shared.nsFont(for: config.fontName, size: CGFloat(config.fontSize))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: config.textColor.nsColor
            ]
            let size = (config.text as NSString).size(withAttributes: attrs)
            let origin = watermarkOrigin(size: size, in: bounds, position: config.position, marginX: CGFloat(config.marginX), marginY: CGFloat(config.marginY))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            (config.text as NSString).draw(at: origin, withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()

        case .image:
            guard let img = cachedWatermarkImage(at: config.imagePath) else {
                cg.restoreGState()
                return
            }
            let targetW = max(24, bounds.width * CGFloat(config.imageScale))
            let ratio = img.size.height / img.size.width
            let size = CGSize(width: targetW, height: targetW * ratio)
            let origin = watermarkOrigin(size: size, in: bounds, position: config.position, marginX: CGFloat(config.marginX), marginY: CGFloat(config.marginY))
            drawFlippedImage(img, in: CGRect(origin: origin, size: size), cg: cg)
        }

        cg.restoreGState()
    }

    private static func watermarkOrigin(size: CGSize, in bounds: CGRect, position: WatermarkPosition, marginX: CGFloat, marginY: CGFloat) -> CGPoint {
        let x: CGFloat
        switch position {
        case .topLeft, .middleLeft, .bottomLeft:
            x = bounds.minX + marginX
        case .topCenter, .center, .bottomCenter:
            x = bounds.midX - size.width / 2
        case .topRight, .middleRight, .bottomRight:
            x = bounds.maxX - size.width - marginX
        }

        let y: CGFloat
        switch position {
        case .topLeft, .topCenter, .topRight:
            y = bounds.minY + marginY
        case .middleLeft, .center, .middleRight:
            y = bounds.midY - size.height / 2
        case .bottomLeft, .bottomCenter, .bottomRight:
            y = bounds.maxY - size.height - marginY
        }

        return CGPoint(x: x, y: y)
    }

    static func encodeImage(_ image: NSImage, format: ExportImageFormat, jpgQuality: Double = 0.9) -> Data? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else { return nil }
        switch format {
        case .png:
            return bitmap.representation(using: .png, properties: [:])
        case .jpg:
            return bitmap.representation(using: .jpeg, properties: [.compressionFactor: jpgQuality])
        }
    }
}
