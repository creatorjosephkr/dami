import AppKit
import SwiftUI

struct CanvasEditorView: NSViewRepresentable {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        let clipView = CenteredClipView()
        clipView.backgroundMode = settings.model.canvasBackground
        clipView.drawsBackground = true
        scrollView.contentView = clipView

        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        let accentNS = NSColor(AppThemePalette.current(settings.model.appTheme).accent)
        let hScroller = AccentScroller()
        hScroller.knobTintColor = accentNS
        let vScroller = AccentScroller()
        vScroller.knobTintColor = accentNS
        scrollView.horizontalScroller = hScroller
        scrollView.verticalScroller = vScroller
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 4.0
        scrollView.drawsBackground = false

        let canvasView = EditorCanvasNSView(viewModel: viewModel)
        scrollView.documentView = canvasView
        context.coordinator.canvasView = canvasView
        viewModel.visibleDocumentRectProvider = { [weak canvasView] in
            guard let canvasView else { return nil }
            let visible = canvasView.visibleRect
            let z = max(0.05, canvasView.effectiveZoom)
            guard visible.width > 1, visible.height > 1 else { return nil }
            return CGRect(
                x: visible.minX / z,
                y: visible.minY / z,
                width: visible.width / z,
                height: visible.height / z
            )
        }
        viewModel.activeCanvasCaptureContextProvider = { [weak canvasView, weak scrollView] in
            guard let canvasView,
                  let window = canvasView.window,
                  window.isVisible else {
                return nil
            }
            let visibleInView = canvasView.visibleRect
            guard visibleInView.width > 1, visibleInView.height > 1 else { return nil }
            let rectInWindow = canvasView.convert(visibleInView, to: nil)
            let rectInScreenAppKit = window.convertToScreen(rectInWindow)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? window.screen?.frame.height ?? 0
            let cgRect = CGRect(
                x: rectInScreenAppKit.minX,
                y: primaryHeight - rectInScreenAppKit.maxY,
                width: rectInScreenAppKit.width,
                height: rectInScreenAppKit.height
            )
            let magnification = scrollView?.magnification ?? 1.0
            let effectiveZoom = max(0.1, canvasView.effectiveZoom * magnification)
            return ActiveCanvasCaptureContext(
                windowNumber: window.windowNumber,
                canvasScreenRectCG: cgRect,
                effectiveZoom: effectiveZoom
            )
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let canvasView = context.coordinator.canvasView else { return }
        _ = settings.model.watermark
        _ = settings.model.appTheme
        _ = viewModel.document.layers
        _ = viewModel.document.canvasExpansion
        let accentNS = NSColor(AppThemePalette.current(settings.model.appTheme).accent)
        if let hs = scrollView.horizontalScroller as? AccentScroller, hs.knobTintColor != accentNS {
            hs.knobTintColor = accentNS
            hs.needsDisplay = true
        }
        if let vs = scrollView.verticalScroller as? AccentScroller, vs.knobTintColor != accentNS {
            vs.knobTintColor = accentNS
            vs.needsDisplay = true
        }
        _ = viewModel.curvedArrowEditMode
        _ = viewModel.activeMarqueeRect
        _ = viewModel.activeMarqueeFreehandPoints
        _ = viewModel.activeMarqueeMode
        _ = viewModel.activeMarqueeCornerRadiusEnabled
        _ = viewModel.activeMarqueeCornerRadius
        _ = (viewModel.cropTop, viewModel.cropBottom, viewModel.cropLeft, viewModel.cropRight)
        let bgMode = settings.model.canvasBackground
        if let clipView = scrollView.contentView as? CenteredClipView,
           clipView.backgroundMode != bgMode {
            clipView.backgroundMode = bgMode
            clipView.needsDisplay = true
        }
        let docSize = viewModel.document.canvasSize
        let scaled = NSSize(width: docSize.width * viewModel.zoom, height: docSize.height * viewModel.zoom)
        let shouldForceCenter = context.coordinator.lastCenterTrigger != viewModel.centerCanvasTrigger
        if shouldForceCenter {
            context.coordinator.lastCenterTrigger = viewModel.centerCanvasTrigger
        }

        if canvasView.frame.size != scaled || shouldForceCenter {
            let clipView = scrollView.contentView
            let oldSize = canvasView.frame.size
            let centerRatioX: CGFloat = shouldForceCenter ? 0.5 : (oldSize.width > 0 ? clipView.bounds.midX / oldSize.width : 0.5)
            let centerRatioY: CGFloat = shouldForceCenter ? 0.5 : (oldSize.height > 0 ? clipView.bounds.midY / oldSize.height : 0.5)

            canvasView.setFrameSize(scaled)

            let newOrigin = NSPoint(
                x: centerRatioX * scaled.width - clipView.bounds.width / 2,
                y: centerRatioY * scaled.height - clipView.bounds.height / 2
            )
            clipView.scroll(to: newOrigin)
            scrollView.reflectScrolledClipView(clipView)
        }
        if context.coordinator.lastSelectedTool != viewModel.selectedTool {
            let previousTool = context.coordinator.lastSelectedTool
            context.coordinator.lastSelectedTool = viewModel.selectedTool
            if viewModel.selectedTool != .mosaic {
                canvasView.cancelDraftLasso()
            }
            if previousTool == .removeBackground && viewModel.selectedTool != .removeBackground {
                viewModel.cancelSubjectSegmentation(returnToSelect: false)
            }
            canvasView.window?.invalidateCursorRects(for: canvasView)
            canvasView.syncToolCursorIfHovered()
        }
        if context.coordinator.lastMosaicSelectionMode != viewModel.activeMosaicSelectionMode {
            context.coordinator.lastMosaicSelectionMode = viewModel.activeMosaicSelectionMode
            canvasView.cancelDraftLasso()
        }
        canvasView.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        weak var canvasView: EditorCanvasNSView?
        var lastCenterTrigger: Int = 0
        var lastSelectedTool: ToolKind = .select
        var lastMosaicSelectionMode: MosaicSelectionMode = .rectangle
    }
}

final class EditorCanvasNSView: NSView {
    private let viewModel: EditorViewModel
    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?
    private var activeResizeHandle: ResizeHandle?
    private var isRotatingSelection = false
    private var rotationStartAngle: Double = 0
    private var rotationInitialValue: Double = 0
    private var isSubjectBrushing = false
    private var isSubjectROIDragging = false
    private var subjectROICurrentRect: CGRect?
    private var subjectBrushHoverDocPoint: CGPoint?
    private var isDraggingSelection = false
    private var isOptionDragDuplicate = false
    private var isCreatingLayer = false
    private var isMarqueeSelecting = false
    private enum MarqueeToolHandle {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move
    }
    private var activeMarqueeToolHandle: MarqueeToolHandle?
    private var initialMarqueeRect: CGRect?
    private var isPanning = false
    private var isSpacePressed = false
    private var pushedOpenHandCursor = false
    private var pushedClosedHandCursor = false
    private var panStartScreenPoint: NSPoint?
    private var panStartOrigin: NSPoint?
    private var initialLayerFrames: [UUID: CGRect] = [:]
    private var initialLinePoints: [UUID: (CGPoint, CGPoint)] = [:]
    private var initialControlPoints: [UUID: [CGPoint]] = [:]
    private var pushedUndoForDrag = false
    private var activeCropEdge: CropEdge?
    private var initialCropInsets: (top: CGFloat, bottom: CGFloat, left: CGFloat, right: CGFloat) = (0, 0, 0, 0)
    private var activeExpandEdge: CropEdge?
    private var expandDragStartScreen: NSPoint?
    private var initialExpandState: CanvasExpansion = .none
    private var pushedUndoForExpandDrag = false

    // Curved arrow pen creation & anchor editing
    private var draftCurvedPoints: [CGPoint] = []
    private var draftPolylinePoints: [CGPoint] = []
    private var isCommandPolylineDrawing = false
    private var draftFreehandLassoPoints: [CGPoint] = []
    private var isFreehandLassoDrawing = false
    private var draftPolyLassoPoints: [CGPoint] = []
    private var isPolyLassoDrawing = false
    private var hoverDocPoint: CGPoint?
    private var activeAnchorIndex: Int?
    private var selectedAnchorIndex: Int?
    private var activeBezierHandle: (anchorIndex: Int, isOut: Bool)?
    private var activeEndpointIndex: Int? // 0 = startPoint, 1 = endPoint for line/arrow
    private var contextMenuAnchorIndex: Int?
    private var contextMenuDocPoint: CGPoint?
    private var curvedToolbarHost: NSHostingView<CurvedArrowFloatingBar>?

    private enum CropEdge {
        case top, bottom, left, right
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private enum ResizeHandle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    init(viewModel: EditorViewModel) {
        self.viewModel = viewModel
        super.init(frame: NSRect(origin: .zero, size: viewModel.document.canvasSize))
        wantsLayer = true
        registerForDraggedTypes([.string, .damiCustomIconID, .fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    private var zoom: CGFloat { max(0.1, viewModel.zoom) }
    var effectiveZoom: CGFloat { zoom }

    private func docPoint(from event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x / zoom, y: p.y / zoom)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if extractCustomIconID(from: sender.draggingPasteboard) != nil ||
           extractProjectFileURL(from: sender.draggingPasteboard) != nil ||
           extractImageFileURL(from: sender.draggingPasteboard) != nil {
            return .copy
        }
        return []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if extractCustomIconID(from: sender.draggingPasteboard) != nil ||
           extractProjectFileURL(from: sender.draggingPasteboard) != nil ||
           extractImageFileURL(from: sender.draggingPasteboard) != nil {
            return .copy
        }
        return []
    }

    private func extractProjectFileURL(from pb: NSPasteboard) -> URL? {
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return nil
        }
        return urls.first { $0.pathExtension.lowercased() == ProjectService.fileExtension }
    }

    private func extractImageFileURL(from pb: NSPasteboard) -> URL? {
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return nil
        }
        let exts: Set<String> = ["png", "jpg", "jpeg", "tiff", "tif", "gif", "heic", "webp", "svg"]
        return urls.first { exts.contains($0.pathExtension.lowercased()) }
    }

    private func extractCustomIconID(from pb: NSPasteboard) -> UUID? {
        if let str = pb.string(forType: .string), str.hasPrefix("DAMI_ICON:") {
            let uuidStr = String(str.dropFirst("DAMI_ICON:".count))
            return UUID(uuidString: uuidStr)
        }
        if let data = pb.data(forType: .damiCustomIconID),
           let idString = String(data: data, encoding: .utf8) {
            return UUID(uuidString: idString)
        }
        return nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let projectURL = extractProjectFileURL(from: sender.draggingPasteboard) {
            viewModel.openProject(from: projectURL)
            needsDisplay = true
            return true
        }
        if let fileURL = extractImageFileURL(from: sender.draggingPasteboard) {
            viewModel.importImage(from: fileURL)
            needsDisplay = true
            return true
        }
        guard let iconID = extractCustomIconID(from: sender.draggingPasteboard) else {
            return false
        }
        let localPt = convert(sender.draggingLocation, from: nil)
        let docPt = CGPoint(x: localPt.x / zoom, y: localPt.y / zoom)

        let iconSize = defaultCustomIconSize(for: iconID, maxSide: 64)
        let frame = CGRect(
            x: docPt.x - iconSize.width / 2,
            y: docPt.y - iconSize.height / 2,
            width: iconSize.width,
            height: iconSize.height
        )
        let props = CustomIconProperties(
            iconID: iconID,
            tintEnabled: false,
            tintColor: .red,
            shadow: .none
        )
        let layer = CanvasLayer(frame: frame, content: .customIcon(props))
        viewModel.addLayer(layer)
        viewModel.selectedTool = .select
        needsDisplay = true
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let docSize = viewModel.document.canvasSize

        cg.saveGState()
        cg.scaleBy(x: zoom, y: zoom)

        // Render document image (non-destructive, preserving alpha + shadow + mosaic + watermark)
        let backingScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let desiredScale = max(1.0, min(backingScale, zoom * backingScale))
        let maxPreviewDim: CGFloat = 4096
        let maxSide = max(docSize.width, docSize.height)
        let renderScale = maxSide > 0 ? min(desiredScale, max(1.0, maxPreviewDim / maxSide)) : desiredScale
        let rendered = CanvasRenderer.renderDocument(
            viewModel.document,
            watermark: viewModel.settings.model.watermark,
            scale: renderScale,
            includeWatermark: true,
            backgroundColor: nil
        )
        rendered.draw(in: CGRect(origin: .zero, size: docSize))

        // Show subtle canvas boundary outline when canvas is expanded or on transparent background (editor-only, not exported)
        if viewModel.document.canvasExpansion.isExpanded || viewModel.settings.model.canvasBackground == .darkTransparent {
            cg.saveGState()
            let inset = 0.5 / zoom
            let borderRect = CGRect(origin: .zero, size: docSize).insetBy(dx: inset, dy: inset)
            if viewModel.settings.model.canvasBackground == .darkTransparent {
                cg.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
                cg.setLineWidth(2.0 / zoom)
                cg.stroke(borderRect)
                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
            } else {
                cg.setStrokeColor(NSColor.systemGray.withAlphaComponent(0.55).cgColor)
            }
            cg.setLineWidth(1.0 / zoom)
            cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
            cg.stroke(borderRect)
            cg.restoreGState()
        }

        // Draw live active marquee selection overlay (when user has defined a marquee region)
        if viewModel.selectedTool == .marquee && viewModel.hasActiveMarqueeSelection {
            cg.saveGState()
            let strokeW = 1.6 / zoom
            if let pts = viewModel.activeMarqueeFreehandPoints, pts.count >= 3 {
                let path = CGMutablePath()
                path.move(to: pts[0])
                for pt in pts.dropFirst() {
                    path.addLine(to: pt)
                }
                path.closeSubpath()
                cg.addPath(path)
                cg.setFillColor(NSColor.systemBlue.withAlphaComponent(0.12).cgColor)
                cg.fillPath()
                cg.addPath(path)
                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
                cg.setLineWidth(strokeW + 1.0 / zoom)
                cg.strokePath()
                cg.addPath(path)
                cg.setStrokeColor(NSColor.systemBlue.cgColor)
                cg.setLineWidth(strokeW)
                cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
                cg.strokePath()
            } else if let r = viewModel.activeMarqueeRect {
                let path: CGPath
                if viewModel.activeMarqueeMode == .ellipse {
                    path = CGPath(ellipseIn: r, transform: nil)
                } else if viewModel.activeMarqueeMode == .rectangle && viewModel.activeMarqueeCornerRadiusEnabled && viewModel.activeMarqueeCornerRadius > 0 {
                    let maxR = min(r.width, r.height) / 2.0
                    let cr = min(CGFloat(viewModel.activeMarqueeCornerRadius), maxR)
                    path = CGPath(roundedRect: r, cornerWidth: cr, cornerHeight: cr, transform: nil)
                } else {
                    path = CGPath(rect: r, transform: nil)
                }
                cg.addPath(path)
                cg.setFillColor(NSColor.systemBlue.withAlphaComponent(0.12).cgColor)
                cg.fillPath()
                cg.addPath(path)
                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
                cg.setLineWidth(strokeW + 1.0 / zoom)
                cg.strokePath()
                cg.addPath(path)
                cg.setStrokeColor(NSColor.systemBlue.cgColor)
                cg.setLineWidth(strokeW)
                cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
                cg.strokePath()

                // Draw 8 interactive resize handles directly on the marquee outline
                let hs = 8.0 / zoom
                cg.setLineDash(phase: 0, lengths: [])
                for (_, pt) in marqueeHandlePoints(for: r) {
                    let hRect = CGRect(x: pt.x - hs / 2, y: pt.y - hs / 2, width: hs, height: hs)
                    cg.setFillColor(NSColor.white.cgColor)
                    cg.fill(hRect)
                    cg.setStrokeColor(NSColor.systemBlue.cgColor)
                    cg.setLineWidth(1.5 / zoom)
                    cg.stroke(hRect)
                }
            }
            cg.restoreGState()
        }

        // Draw selection outlines & resize handles
        for id in viewModel.selectedLayerIDs {
            if let layer = viewModel.document.layers.first(where: { $0.id == id }) {
                drawSelectionOverlay(for: layer, cg: cg)
            }
        }
        if viewModel.selectedLayerIDs.count >= 2, let unionRect = selectionUnionRect {
            cg.saveGState()
            let padded = unionRect.insetBy(dx: -4 / zoom, dy: -4 / zoom)
            cg.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.75).cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.setLineDash(phase: 0, lengths: [5 / zoom, 4 / zoom])
            cg.stroke(padded)
            cg.restoreGState()
        }

        // Draw creation preview (real-time arrow/line/curvedArrow/rectangle/ellipse!)
        if isCreatingLayer, let s = dragStart, let c = dragCurrent {
            let tool = viewModel.selectedTool
            if tool == .line || tool == .arrow {
                let kind: ShapeKind = tool == .line ? .line : .arrow
                let props = viewModel.defaultShapeProperties(for: kind)
                let rect = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y)).insetBy(dx: -12, dy: -12)
                let previewLayer = CanvasLayer(frame: rect, startPoint: s, endPoint: c, content: .shape(props))
                CanvasRenderer.drawLayer(previewLayer, cg: cg)
            } else if tool == .polyline {
                let props = viewModel.defaultShapeProperties(for: .polyline)
                let pts = [s, c]
                let frame = boundingRect(for: pts).insetBy(dx: -12, dy: -12)
                let previewLayer = CanvasLayer(frame: frame, controlPoints: pts, content: .shape(props))
                CanvasRenderer.drawLayer(previewLayer, cg: cg)
                drawAnchorHandles(points: pts, cg: cg)
            } else if tool == .curvedArrow {
                let props = viewModel.defaultShapeProperties(for: .curvedArrow)
                let pts = [s, c]
                let frame = boundingRect(for: pts).insetBy(dx: -16, dy: -16)
                let previewLayer = CanvasLayer(frame: frame, controlPoints: pts, content: .shape(props))
                CanvasRenderer.drawLayer(previewLayer, cg: cg)
                drawAnchorHandles(points: pts, cg: cg)
            } else if tool == .rectangle || tool == .ellipse {
                let kind: ShapeKind = tool == .rectangle ? .rectangle : .ellipse
                let props = viewModel.defaultShapeProperties(for: kind)
                let rect = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
                let previewLayer = CanvasLayer(frame: rect, content: .shape(props))
                CanvasRenderer.drawLayer(previewLayer, cg: cg)
            } else {
                let previewRect = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
                cg.setStrokeColor(NSColor.systemBlue.cgColor)
                cg.setLineWidth(1.5 / zoom)
                cg.setLineDash(phase: 0, lengths: [4, 4])
                if (tool == .mosaic && viewModel.activeMosaicSelectionMode == .ellipse) || (tool == .marquee && viewModel.activeMarqueeMode == .ellipse) {
                    cg.strokeEllipse(in: previewRect)
                } else if tool == .mosaic && viewModel.activeMosaicSelectionMode == .rectangle && viewModel.activeMosaicCornerRadiusEnabled && viewModel.activeMosaicCornerRadius > 0 {
                    let maxR = min(previewRect.width, previewRect.height) / 2.0
                    let r = min(CGFloat(viewModel.activeMosaicCornerRadius), maxR)
                    let path = CGPath(roundedRect: previewRect, cornerWidth: r, cornerHeight: r, transform: nil)
                    cg.addPath(path)
                    cg.strokePath()
                } else if tool == .marquee && viewModel.activeMarqueeMode == .rectangle && viewModel.activeMarqueeCornerRadiusEnabled && viewModel.activeMarqueeCornerRadius > 0 {
                    let maxR = min(previewRect.width, previewRect.height) / 2.0
                    let r = min(CGFloat(viewModel.activeMarqueeCornerRadius), maxR)
                    let path = CGPath(roundedRect: previewRect, cornerWidth: r, cornerHeight: r, transform: nil)
                    cg.addPath(path)
                    cg.strokePath()
                } else {
                    cg.stroke(previewRect)
                }
            }
        }

        // Draw live Command-key polyline draft preview
        if !draftPolylinePoints.isEmpty {
            var previewPts = draftPolylinePoints
            if let hover = hoverDocPoint,
               let last = draftPolylinePoints.last,
               hypot(hover.x - last.x, hover.y - last.y) > 2 {
                previewPts.append(hover)
            }
            if previewPts.count >= 2 {
                let props = viewModel.defaultShapeProperties(for: .polyline)
                let frame = boundingRect(for: previewPts).insetBy(dx: -12, dy: -12)
                let previewLayer = CanvasLayer(frame: frame, controlPoints: previewPts, content: .shape(props))
                CanvasRenderer.drawLayer(previewLayer, cg: cg)
            }
            drawAnchorHandles(points: draftPolylinePoints, highlightedIndex: draftPolylinePoints.count - 1, cg: cg)
        }

        // Draw live Freehand Lasso mosaic draft preview
        if isFreehandLassoDrawing && draftFreehandLassoPoints.count >= 2 {
            cg.saveGState()
            cg.beginPath()
            cg.move(to: draftFreehandLassoPoints[0])
            for pt in draftFreehandLassoPoints.dropFirst() {
                cg.addLine(to: pt)
            }
            cg.closePath()
            cg.setFillColor(NSColor.systemBlue.withAlphaComponent(0.14).cgColor)
            cg.fillPath()

            cg.beginPath()
            cg.move(to: draftFreehandLassoPoints[0])
            for pt in draftFreehandLassoPoints.dropFirst() {
                cg.addLine(to: pt)
            }
            cg.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
            cg.setLineWidth(2.4 / zoom)
            cg.strokePath()

            cg.beginPath()
            cg.move(to: draftFreehandLassoPoints[0])
            for pt in draftFreehandLassoPoints.dropFirst() {
                cg.addLine(to: pt)
            }
            cg.closePath()
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
            cg.strokePath()
            cg.restoreGState()
        }

        // Draw live Polygonal Lasso mosaic draft preview
        if isPolyLassoDrawing && !draftPolyLassoPoints.isEmpty {
            var previewPts = draftPolyLassoPoints
            var isClosingHover = false
            if let hover = hoverDocPoint {
                if draftPolyLassoPoints.count >= 3,
                   let first = draftPolyLassoPoints.first,
                   hypot(hover.x - first.x, hover.y - first.y) <= 12 / zoom {
                    isClosingHover = true
                } else if let last = draftPolyLassoPoints.last,
                          hypot(hover.x - last.x, hover.y - last.y) > 2 {
                    previewPts.append(hover)
                }
            }

            cg.saveGState()
            if previewPts.count >= 3 {
                cg.beginPath()
                cg.move(to: previewPts[0])
                for pt in previewPts.dropFirst() {
                    cg.addLine(to: pt)
                }
                cg.closePath()
                cg.setFillColor(NSColor.systemBlue.withAlphaComponent(0.14).cgColor)
                cg.fillPath()
            }

            if previewPts.count >= 2 {
                cg.beginPath()
                cg.move(to: previewPts[0])
                for pt in previewPts.dropFirst() {
                    cg.addLine(to: pt)
                }
                if isClosingHover {
                    cg.closePath()
                }
                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
                cg.setLineWidth(2.4 / zoom)
                cg.strokePath()

                cg.beginPath()
                cg.move(to: previewPts[0])
                for pt in previewPts.dropFirst() {
                    cg.addLine(to: pt)
                }
                if isClosingHover {
                    cg.closePath()
                }
                cg.setStrokeColor(NSColor.systemBlue.cgColor)
                cg.setLineWidth(1.5 / zoom)
                cg.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
                cg.strokePath()
            }
            cg.restoreGState()

            drawAnchorHandles(
                points: draftPolyLassoPoints,
                highlightedIndex: isClosingHover ? 0 : draftPolyLassoPoints.count - 1,
                cg: cg
            )

            if isClosingHover, let first = draftPolyLassoPoints.first {
                let ringR: CGFloat = 10 / zoom
                let ringRect = CGRect(x: first.x - ringR, y: first.y - ringR, width: ringR * 2, height: ringR * 2)
                cg.saveGState()
                cg.setStrokeColor(NSColor.systemGreen.cgColor)
                cg.setLineWidth(2.0 / zoom)
                cg.strokeEllipse(in: ringRect)
                cg.restoreGState()
            }
        }

        // Draw crop overlay when crop tool is active
        if viewModel.selectedTool == .crop && (viewModel.isCroppingLayer || viewModel.document.baseImage != nil) {
            drawCropOverlay(cg: cg)
        }

        // Draw canvas expand overlay when expand tool is active
        if viewModel.selectedTool == .expand && viewModel.hasContent {
            drawExpandOverlay(cg: cg)
        }

        // Draw subject segmentation overlay when removeBackground tool is active
        if viewModel.selectedTool == .removeBackground {
            drawSubjectSegmentationOverlay(cg: cg)
        }

        // Draw marquee selection box
        if isMarqueeSelecting, let s = dragStart, let c = dragCurrent {
            let rect = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
            cg.setFillColor(NSColor.systemBlue.withAlphaComponent(0.12).cgColor)
            cg.fill(rect)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1 / zoom)
            cg.stroke(rect)
        }

        cg.restoreGState()
        updateCurvedArrowFloatingBar()
    }

    private func updateCurvedArrowFloatingBar() {
        guard viewModel.selectedLayerIDs.count == 1,
              let layer = viewModel.primarySelectedLayer,
              case .shape(let p) = layer.content,
              p.kind == .curvedArrow else {
            curvedToolbarHost?.isHidden = true
            return
        }

        if curvedToolbarHost == nil {
            let bar = CurvedArrowFloatingBar(viewModel: viewModel)
            let host = NSHostingView(rootView: bar)
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            addSubview(host)
            curvedToolbarHost = host
        }

        guard let host = curvedToolbarHost else { return }
        host.isHidden = false
        let barSize = host.fittingSize
        let x = max(6, min(bounds.width - barSize.width - 6, layer.frame.midX * zoom - barSize.width / 2))
        let y = max(6, layer.frame.minY * zoom - barSize.height - 10)
        host.frame = NSRect(origin: NSPoint(x: x, y: y), size: barSize)
    }

    private var selectionUnionRect: CGRect? {
        let selected = viewModel.document.layers.filter { viewModel.selectedLayerIDs.contains($0.id) }
        guard let first = selected.first else { return nil }
        return selected.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    private func beginDraggingCurrentSelection() {
        guard !viewModel.selectedLayerIDs.isEmpty else { return }
        isDraggingSelection = true
        initialLayerFrames = [:]
        initialLinePoints = [:]
        initialControlPoints = [:]
        for id in viewModel.selectedLayerIDs {
            if let l = viewModel.document.layers.first(where: { $0.id == id }) {
                initialLayerFrames[id] = l.frame
                if let sp = l.startPoint, let ep = l.endPoint {
                    initialLinePoints[id] = (sp, ep)
                }
                if let pts = l.controlPoints {
                    initialControlPoints[id] = pts
                }
            }
        }
    }

    private func marqueeHandlePoints(for r: CGRect) -> [(MarqueeToolHandle, CGPoint)] {
        [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.right, CGPoint(x: r.maxX, y: r.midY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.left, CGPoint(x: r.minX, y: r.midY))
        ]
    }

    private func hitTestMarqueeHandle(at pt: CGPoint, in r: CGRect) -> MarqueeToolHandle? {
        let tol = 10.0 / zoom
        for (handle, hPt) in marqueeHandlePoints(for: r) {
            if hypot(pt.x - hPt.x, pt.y - hPt.y) <= tol {
                return handle
            }
        }
        if r.contains(pt) {
            return .move
        }
        return nil
    }

    private func handleRects(for frame: CGRect) -> [ResizeHandle: CGRect] {
        let s: CGFloat = 8 / zoom
        return [
            .topLeft: CGRect(x: frame.minX - s / 2, y: frame.minY - s / 2, width: s, height: s),
            .topRight: CGRect(x: frame.maxX - s / 2, y: frame.minY - s / 2, width: s, height: s),
            .bottomLeft: CGRect(x: frame.minX - s / 2, y: frame.maxY - s / 2, width: s, height: s),
            .bottomRight: CGRect(x: frame.maxX - s / 2, y: frame.maxY - s / 2, width: s, height: s)
        ]
    }

    private func drawSelectionOverlay(for layer: CanvasLayer, cg: CGContext) {
        if case .mosaic = layer.content, let pts = layer.controlPoints, pts.count >= 3 {
            cg.saveGState()
            cg.beginPath()
            cg.move(to: pts[0])
            for pt in pts.dropFirst() {
                cg.addLine(to: pt)
            }
            cg.closePath()
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
            cg.strokePath()
            cg.restoreGState()
            drawAnchorHandles(points: pts, highlightedIndex: selectedAnchorIndex, cg: cg)
            return
        }
        if case .shape(let p) = layer.content {
            if p.kind == .curvedArrow, let pts = layer.controlPoints {
                // Draw Bezier curvature handles for the currently clicked anchor
                if viewModel.selectedLayerIDs.count == 1,
                   let selIdx = selectedAnchorIndex,
                   selIdx < pts.count {
                    drawBezierHandles(for: layer, anchorIndex: selIdx, cg: cg)
                }
                drawAnchorHandles(points: pts, highlightedIndex: selectedAnchorIndex, cg: cg)
                return
            }
            if p.kind == .polyline, let pts = layer.controlPoints {
                drawAnchorHandles(points: pts, highlightedIndex: selectedAnchorIndex, cg: cg)
                return
            }
            if p.kind == .line || p.kind == .arrow {
                let s = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
                let e = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
                drawAnchorHandles(points: [s, e], cg: cg)
                return
            }
        }
        cg.saveGState()
        if layer.rotation != 0 {
            let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
            cg.translateBy(x: center.x, y: center.y)
            cg.rotate(by: CGFloat(layer.rotation) * .pi / 180.0)
            cg.translateBy(x: -center.x, y: -center.y)
        }
        cg.setStrokeColor(NSColor.systemBlue.cgColor)
        cg.setLineWidth(1.5 / zoom)
        cg.stroke(layer.frame)

        let handles = handleRects(for: layer.frame)
        for (_, hr) in handles {
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(hr)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.2 / zoom)
            cg.stroke(hr)
        }
        cg.restoreGState()
    }

    private func drawAnchorHandles(points: [CGPoint], highlightedIndex: Int? = nil, cg: CGContext) {
        let r: CGFloat = 5.5 / zoom
        cg.saveGState()
        for (idx, pt) in points.enumerated() {
            let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
            let isHighlighted = highlightedIndex == idx
            cg.setFillColor(isHighlighted ? NSColor.systemBlue.cgColor : NSColor.white.cgColor)
            cg.fillEllipse(in: rect)
            cg.setStrokeColor(isHighlighted ? NSColor.white.cgColor : NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.8 / zoom)
            cg.strokeEllipse(in: rect)
        }
        cg.restoreGState()
    }

    private func bezierHandlePositions(for layer: CanvasLayer, anchorIndex i: Int) -> (inPt: CGPoint?, outPt: CGPoint?) {
        guard let pts = layer.controlPoints, i >= 0, i < pts.count else { return (nil, nil) }
        var inPt: CGPoint?
        var outPt: CGPoint?
        if i > 0 {
            let (_, cp2) = CanvasRenderer.segmentControlPoints(points: pts, handles: layer.handleOffsets, segmentIndex: i - 1)
            inPt = cp2
        }
        if i < pts.count - 1 {
            let (cp1, _) = CanvasRenderer.segmentControlPoints(points: pts, handles: layer.handleOffsets, segmentIndex: i)
            outPt = cp1
        }
        return (inPt, outPt)
    }

    private func drawBezierHandles(for layer: CanvasLayer, anchorIndex i: Int, cg: CGContext) {
        guard let pts = layer.controlPoints, i < pts.count else { return }
        let anchor = pts[i]
        let (inPt, outPt) = bezierHandlePositions(for: layer, anchorIndex: i)
        let kr: CGFloat = 4.5 / zoom

        cg.saveGState()
        cg.setStrokeColor(NSColor.systemCyan.cgColor)
        cg.setLineWidth(1.2 / zoom)

        for maybePt in [inPt, outPt] {
            guard let pt = maybePt else { continue }
            cg.move(to: anchor)
            cg.addLine(to: pt)
            cg.strokePath()

            let rect = CGRect(x: pt.x - kr, y: pt.y - kr, width: kr * 2, height: kr * 2)
            cg.setFillColor(NSColor.systemCyan.cgColor)
            cg.fillEllipse(in: rect)
            cg.setStrokeColor(NSColor.white.cgColor)
            cg.setLineWidth(1.0 / zoom)
            cg.strokeEllipse(in: rect)
            cg.setStrokeColor(NSColor.systemCyan.cgColor)
            cg.setLineWidth(1.2 / zoom)
        }
        cg.restoreGState()
    }

    private func hitTestBezierHandle(at point: CGPoint, in layer: CanvasLayer, anchorIndex i: Int) -> (anchorIndex: Int, isOut: Bool)? {
        let (inPt, outPt) = bezierHandlePositions(for: layer, anchorIndex: i)
        let tol: CGFloat = 11 / zoom
        if let outPt, hypot(point.x - outPt.x, point.y - outPt.y) <= tol {
            return (i, true)
        }
        if let inPt, hypot(point.x - inPt.x, point.y - inPt.y) <= tol {
            return (i, false)
        }
        return nil
    }

    private func boundingRect(for points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(8, maxX - minX), height: max(8, maxY - minY))
    }

    private func hitTestAnchorIndex(at point: CGPoint, in layer: CanvasLayer) -> Int? {
        guard let pts = layer.controlPoints else { return nil }
        let tol: CGFloat = 14 / zoom
        for (idx, pt) in pts.enumerated() {
            if hypot(point.x - pt.x, point.y - pt.y) <= tol {
                return idx
            }
        }
        return nil
    }

    private func hitTestEndpointIndex(at point: CGPoint, in layer: CanvasLayer) -> Int? {
        guard case .shape(let p) = layer.content, p.kind == .line || p.kind == .arrow else { return nil }
        let s = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
        let e = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
        let tol: CGFloat = 12 / zoom
        if hypot(point.x - s.x, point.y - s.y) <= tol { return 0 }
        if hypot(point.x - e.x, point.y - e.y) <= tol { return 1 }
        return nil
    }

    private func shapeKind(for tool: ToolKind) -> ShapeKind? {
        switch tool {
        case .rectangle: return .rectangle
        case .ellipse: return .ellipse
        case .line: return .line
        case .polyline: return .polyline
        case .arrow: return .arrow
        case .curvedArrow: return .curvedArrow
        default: return nil
        }
    }

    private func hitTestSameToolShape(at point: CGPoint, in layer: CanvasLayer) -> Bool {
        guard case .shape(let p) = layer.content else { return false }
        if hitTestShapeBorder(at: point, in: layer) {
            return true
        }
        if p.fillEnabled {
            let localPt = unrotatedPoint(point, for: layer)
            switch p.kind {
            case .rectangle:
                return layer.frame.contains(localPt)
            case .ellipse:
                let f = layer.frame
                let rx = max(1, f.width / 2), ry = max(1, f.height / 2)
                let dx = (localPt.x - f.midX) / rx
                let dy = (localPt.y - f.midY) / ry
                return hypot(dx, dy) <= 1.0
            default:
                break
            }
        }
        return false
    }

    private func hitTestShapeBorder(at point: CGPoint, in layer: CanvasLayer) -> Bool {
        guard case .shape(let p) = layer.content else { return false }
        let tol = max(8 / zoom, CGFloat(p.strokeWidth) * 0.85)
        switch p.kind {
        case .rectangle:
            let localPt = unrotatedPoint(point, for: layer)
            let f = layer.frame
            let outer = f.insetBy(dx: -tol, dy: -tol)
            let inner = f.insetBy(dx: tol, dy: tol)
            return outer.contains(localPt) && (inner.isNull || !inner.contains(localPt))
        case .ellipse:
            let localPt = unrotatedPoint(point, for: layer)
            let f = layer.frame
            let rx = max(1, f.width / 2), ry = max(1, f.height / 2)
            let dx = (localPt.x - f.midX) / rx
            let dy = (localPt.y - f.midY) / ry
            let dist = hypot(dx, dy)
            let relTol = Double(tol / min(rx, ry))
            return abs(Double(dist) - 1.0) <= relTol
        case .line, .arrow:
            let s = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
            let e = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
            return distanceToSegment(pt: point, a: s, b: e) <= tol
        case .polyline:
            guard let pts = layer.controlPoints, pts.count >= 2 else { return false }
            return distanceToPolyline(pt: point, points: pts) <= tol
        case .curvedArrow:
            guard let pts = layer.controlPoints, pts.count >= 2 else { return false }
            return closestCurveSegment(to: point, controlPoints: pts, handles: layer.handleOffsets).distance <= tol
        }
    }

    private func hitTestLayer(at point: CGPoint) -> CanvasLayer? {
        for layer in viewModel.document.layers.reversed() {
            if case .shape(let p) = layer.content {
                if p.kind == .line || p.kind == .arrow {
                    let s = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
                    let e = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
                    let tol = max(10 / zoom, CGFloat(p.strokeWidth) * 0.7)
                    if distanceToSegment(pt: point, a: s, b: e) <= tol {
                        return layer
                    }
                    continue
                }
                if p.kind == .polyline, let pts = layer.controlPoints, pts.count >= 2 {
                    let tol = max(12 / zoom, CGFloat(p.strokeWidth) * 0.9)
                    if distanceToPolyline(pt: point, points: pts) <= tol {
                        return layer
                    }
                    continue
                }
                if p.kind == .curvedArrow, let pts = layer.controlPoints, pts.count >= 2 {
                    let tol = max(14 / zoom, CGFloat(p.strokeWidth) * 1.1)
                    if closestCurveSegment(to: point, controlPoints: pts, handles: layer.handleOffsets).distance <= tol {
                        return layer
                    }
                    continue
                }
            }
            if case .mosaic = layer.content, let pts = layer.controlPoints, pts.count >= 3 {
                if pointInPolygon(point, polygon: pts) || distanceToClosedPolygon(pt: point, points: pts) <= 10 / zoom {
                    return layer
                }
                continue
            }
            let localPt = unrotatedPoint(point, for: layer)
            if layer.frame.insetBy(dx: -6, dy: -6).contains(localPt) {
                return layer
            }
        }
        return nil
    }

    private func unrotatedPoint(_ point: CGPoint, for layer: CanvasLayer) -> CGPoint {
        guard layer.rotation != 0 else { return point }
        let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
        let rad = -CGFloat(layer.rotation) * .pi / 180.0
        let cosA = cos(rad)
        let sinA = sin(rad)
        let dx = point.x - center.x
        let dy = point.y - center.y
        return CGPoint(
            x: center.x + dx * cosA - dy * sinA,
            y: center.y + dx * sinA + dy * cosA
        )
    }

    private func hitTestHandle(at point: CGPoint, in layer: CanvasLayer) -> ResizeHandle? {
        if case .mosaic = layer.content, let pts = layer.controlPoints, pts.count >= 3 {
            return nil
        }
        let localPt = unrotatedPoint(point, for: layer)
        let pad: CGFloat = 4 / zoom
        for (handle, rect) in handleRects(for: layer.frame) {
            if rect.insetBy(dx: -pad, dy: -pad).contains(localPt) {
                return handle
            }
        }
        return nil
    }

    private var currentCropRect: CGRect {
        let base = viewModel.cropTargetRect
        return CGRect(
            x: base.minX + viewModel.cropLeft,
            y: base.minY + viewModel.cropTop,
            width: max(16, base.width - viewModel.cropLeft - viewModel.cropRight),
            height: max(16, base.height - viewModel.cropTop - viewModel.cropBottom)
        )
    }

    private func drawCropOverlay(cg: CGContext) {
        let base = viewModel.cropTargetRect
        let crop = currentCropRect

        cg.saveGState()
        // Darken cropped-out margins
        cg.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        cg.fill(CGRect(x: base.minX, y: base.minY, width: base.width, height: max(0, crop.minY - base.minY))) // top
        cg.fill(CGRect(x: base.minX, y: crop.maxY, width: base.width, height: max(0, base.maxY - crop.maxY))) // bottom
        cg.fill(CGRect(x: base.minX, y: crop.minY, width: max(0, crop.minX - base.minX), height: crop.height)) // left
        cg.fill(CGRect(x: crop.maxX, y: crop.minY, width: max(0, base.maxX - crop.maxX), height: crop.height)) // right

        // Crop border
        cg.setStrokeColor(NSColor.systemBlue.cgColor)
        cg.setLineWidth(2 / zoom)
        cg.stroke(crop)

        // Edge drag bars (kept inside crop rect so they never clip at canvas edges)
        let barThick: CGFloat = 6 / zoom
        let barLenH: CGFloat = min(56 / zoom, max(12 / zoom, crop.width * 0.35))
        let barLenV: CGFloat = min(56 / zoom, max(12 / zoom, crop.height * 0.35))
        let edgeBars: [CGRect] = [
            CGRect(x: crop.midX - barLenH / 2, y: crop.minY, width: barLenH, height: barThick),
            CGRect(x: crop.midX - barLenH / 2, y: crop.maxY - barThick, width: barLenH, height: barThick),
            CGRect(x: crop.minX, y: crop.midY - barLenV / 2, width: barThick, height: barLenV),
            CGRect(x: crop.maxX - barThick, y: crop.midY - barLenV / 2, width: barThick, height: barLenV)
        ]
        for r in edgeBars {
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(r)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.2 / zoom)
            cg.stroke(r)
        }

        // Corner handles (kept inside crop rect)
        let cs: CGFloat = 11 / zoom
        let cornerRects: [CGRect] = [
            CGRect(x: crop.minX, y: crop.minY, width: cs, height: cs),
            CGRect(x: crop.maxX - cs, y: crop.minY, width: cs, height: cs),
            CGRect(x: crop.minX, y: crop.maxY - cs, width: cs, height: cs),
            CGRect(x: crop.maxX - cs, y: crop.maxY - cs, width: cs, height: cs)
        ]
        for hr in cornerRects {
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(hr)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.stroke(hr)
        }
        cg.restoreGState()
    }

    private func hitTestCropEdge(at point: CGPoint) -> CropEdge? {
        let r = currentCropRect
        let edgeTol: CGFloat = 18 / zoom
        let cornerTol: CGFloat = min(14 / zoom, min(r.width, r.height) * 0.25)

        // 1) Check corners first (using bounded corner tolerance so edge handles remain easy to grab)
        let corners: [(CropEdge, CGPoint)] = [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))
        ]
        var bestCorner: (edge: CropEdge, dist: CGFloat)?
        for (edge, pt) in corners {
            let dx = abs(point.x - pt.x)
            let dy = abs(point.y - pt.y)
            if dx <= cornerTol && dy <= cornerTol {
                let d = hypot(dx, dy)
                if bestCorner == nil || d < bestCorner!.dist {
                    bestCorner = (edge, d)
                }
            }
        }
        if let hit = bestCorner { return hit.edge }

        // 2) Check top / bottom / left / right edges and pick the closest one
        var candidates: [(edge: CropEdge, dist: CGFloat)] = []
        if point.x >= r.minX - edgeTol && point.x <= r.maxX + edgeTol {
            let dTop = abs(point.y - r.minY)
            if dTop <= edgeTol { candidates.append((.top, dTop)) }
            let dBottom = abs(point.y - r.maxY)
            if dBottom <= edgeTol { candidates.append((.bottom, dBottom)) }
        }
        if point.y >= r.minY - edgeTol && point.y <= r.maxY + edgeTol {
            let dLeft = abs(point.x - r.minX)
            if dLeft <= edgeTol { candidates.append((.left, dLeft)) }
            let dRight = abs(point.x - r.maxX)
            if dRight <= edgeTol { candidates.append((.right, dRight)) }
        }
        return candidates.min(by: { $0.dist < $1.dist })?.edge
    }

    private func drawExpandOverlay(cg: CGContext) {
        let docSize = viewModel.document.canvasSize
        let inset = 1.5 / zoom
        let rect = CGRect(origin: .zero, size: docSize).insetBy(dx: inset, dy: inset)
        let exp = viewModel.document.canvasExpansion

        cg.saveGState()

        // Dashed original content guide when expanded
        if exp.isExpanded {
            let origSize = viewModel.document.originalCanvasSize
            let origRect = CGRect(x: exp.left, y: exp.top, width: origSize.width, height: origSize.height)
            cg.saveGState()
            cg.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.45).cgColor)
            cg.setLineWidth(1.2 / zoom)
            cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
            cg.stroke(origRect)
            cg.restoreGState()
        }

        // Outer expand border
        cg.setStrokeColor(NSColor.systemBlue.cgColor)
        cg.setLineWidth(2 / zoom)
        cg.stroke(rect)

        // Edge drag bars (kept inside bounds so they never clip)
        let barThick: CGFloat = 6 / zoom
        let barLen: CGFloat = min(56 / zoom, min(rect.width, rect.height) * 0.35)
        let edgeBars: [CGRect] = [
            CGRect(x: rect.midX - barLen / 2, y: rect.minY, width: barLen, height: barThick),
            CGRect(x: rect.midX - barLen / 2, y: rect.maxY - barThick, width: barLen, height: barThick),
            CGRect(x: rect.minX, y: rect.midY - barLen / 2, width: barThick, height: barLen),
            CGRect(x: rect.maxX - barThick, y: rect.midY - barLen / 2, width: barThick, height: barLen)
        ]
        for r in edgeBars {
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(r)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.2 / zoom)
            cg.stroke(r)
        }

        // Corner handles (kept inside bounds)
        let cs: CGFloat = 11 / zoom
        let cornerRects: [CGRect] = [
            CGRect(x: rect.minX, y: rect.minY, width: cs, height: cs),
            CGRect(x: rect.maxX - cs, y: rect.minY, width: cs, height: cs),
            CGRect(x: rect.minX, y: rect.maxY - cs, width: cs, height: cs),
            CGRect(x: rect.maxX - cs, y: rect.maxY - cs, width: cs, height: cs)
        ]
        for hr in cornerRects {
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(hr)
            cg.setStrokeColor(NSColor.systemBlue.cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.stroke(hr)
        }

        // Live size badge at top-center
        let orig = viewModel.document.originalCanvasSize
        let pctW = Int((docSize.width / max(1, orig.width) * 100).rounded())
        let pctH = Int((docSize.height / max(1, orig.height) * 100).rounded())
        let badgeText = "\(Int(docSize.width.rounded())) × \(Int(docSize.height.rounded())) px (\(pctW)% × \(pctH)%)" as NSString
        let fontSize = max(10, 12 / zoom)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = badgeText.size(withAttributes: attrs)
        let padX = 10 / zoom
        let padY = 4 / zoom
        let badgeRect = CGRect(
            x: rect.midX - (textSize.width + padX * 2) / 2,
            y: rect.minY + 14 / zoom,
            width: textSize.width + padX * 2,
            height: textSize.height + padY * 2
        )
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 6 / zoom, cornerHeight: 6 / zoom, transform: nil)
        cg.addPath(badgePath)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        cg.fillPath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        badgeText.draw(at: NSPoint(x: badgeRect.minX + padX, y: badgeRect.minY + padY), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        cg.restoreGState()
    }

    private func normalizedSubjectPoint(from point: CGPoint, clamp: Bool = false) -> CGPoint? {
        let targetRect = viewModel.subjectTargetRect
        guard targetRect.width > 0, targetRect.height > 0 else { return nil }
        if !clamp && !targetRect.contains(point) { return nil }
        let nx = (point.x - targetRect.minX) / targetRect.width
        let ny = (point.y - targetRect.minY) / targetRect.height
        return CGPoint(x: min(1, max(0, nx)), y: min(1, max(0, ny)))
    }

    private func hitTestSubjectInstance(at point: CGPoint) -> Int? {
        guard let result = viewModel.subjectResult else { return nil }
        guard let norm = normalizedSubjectPoint(from: point, clamp: false) else { return nil }
        return result.instanceID(atNormalizedPoint: norm)
    }

    private func drawTransparencyCheckerboard(in rect: CGRect, cg: CGContext) {
        cg.saveGState()
        cg.clip(to: rect)
        let tile: CGFloat = max(6, 10 / zoom)
        cg.setFillColor(NSColor(white: 0.22, alpha: 1.0).cgColor)
        cg.fill(rect)
        cg.setFillColor(NSColor(white: 0.30, alpha: 1.0).cgColor)

        let startCol = Int(floor(rect.minX / tile))
        let endCol = Int(ceil(rect.maxX / tile))
        let startRow = Int(floor(rect.minY / tile))
        let endRow = Int(ceil(rect.maxY / tile))

        for row in startRow..<endRow {
            for col in startCol..<endCol where (row + col) % 2 == 0 {
                let r = CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile)
                cg.fill(r)
            }
        }
        cg.restoreGState()
    }

    private func drawSubjectSegmentationOverlay(cg: CGContext) {
        let targetRect = viewModel.subjectTargetRect
        guard targetRect.width > 0, targetRect.height > 0 else { return }

        cg.saveGState()

        if viewModel.subjectShowCutoutPreview, let previewCG = viewModel.subjectLivePreviewImage {
            drawTransparencyCheckerboard(in: targetRect, cg: cg)
            let previewNS = NSImage(cgImage: previewCG, size: targetRect.size)
            previewNS.draw(
                in: targetRect,
                from: CGRect(origin: .zero, size: targetRect.size),
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
            )
            // Subtle hover highlight outline when hovering objects in select mode
            if viewModel.subjectEditMode == .select,
               let hoveredID = viewModel.hoveredSubjectInstance,
               let result = viewModel.subjectResult,
               let normBox = result.instanceBounds[hoveredID] {
                let hoverBox = CGRect(
                    x: targetRect.minX + normBox.minX * targetRect.width,
                    y: targetRect.minY + normBox.minY * targetRect.height,
                    width: normBox.width * targetRect.width,
                    height: normBox.height * targetRect.height
                )
                cg.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.9).cgColor)
                cg.setLineWidth(1.5 / zoom)
                cg.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
                cg.stroke(hoverBox)
                cg.setLineDash(phase: 0, lengths: [])
            }
        } else if let overlayCG = viewModel.subjectOverlayImage {
            let drawRect: CGRect
            if let roi = viewModel.subjectResult?.regionOfInterest {
                // Dim outside ROI
                cg.setFillColor(NSColor.black.withAlphaComponent(0.54).cgColor)
                cg.fill(targetRect)
                drawRect = CGRect(
                    x: targetRect.minX + roi.minX * targetRect.width,
                    y: targetRect.minY + roi.minY * targetRect.height,
                    width: roi.width * targetRect.width,
                    height: roi.height * targetRect.height
                )
            } else {
                drawRect = targetRect
            }
            let overlayNS = NSImage(cgImage: overlayCG, size: drawRect.size)
            overlayNS.draw(
                in: drawRect,
                from: CGRect(origin: .zero, size: drawRect.size),
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
            )
        } else if viewModel.isAnalyzingSubjects {
            cg.setFillColor(NSColor.black.withAlphaComponent(0.32).cgColor)
            cg.fill(targetRect)
        }

        // Subtle highlight border around target image
        cg.setStrokeColor(NSColor.systemCyan.withAlphaComponent(0.85).cgColor)
        cg.setLineWidth(1.5 / zoom)
        cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
        cg.stroke(targetRect)
        cg.setLineDash(phase: 0, lengths: [])

        // Draw active ROI bounding box if analyzed on a sub-region
        if let roi = viewModel.subjectResult?.regionOfInterest {
            let roiRect = CGRect(
                x: targetRect.minX + roi.minX * targetRect.width,
                y: targetRect.minY + roi.minY * targetRect.height,
                width: roi.width * targetRect.width,
                height: roi.height * targetRect.height
            )
            cg.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.85).cgColor)
            cg.setLineWidth(1.5 / zoom)
            cg.setLineDash(phase: 0, lengths: [5 / zoom, 3 / zoom])
            cg.stroke(roiRect)
            cg.setLineDash(phase: 0, lengths: [])
        }

        // Draw dragging ROI marquee
        if isSubjectROIDragging, let roiRect = subjectROICurrentRect {
            cg.setFillColor(NSColor.systemYellow.withAlphaComponent(0.14).cgColor)
            cg.fill(roiRect)
            cg.setStrokeColor(NSColor.systemYellow.cgColor)
            cg.setLineWidth(2.0 / zoom)
            cg.setLineDash(phase: 0, lengths: [6 / zoom, 4 / zoom])
            cg.stroke(roiRect)
            cg.setLineDash(phase: 0, lengths: [])
        }

        // Draw numbered badges for each detected instance when multiple objects are found in select mode
        if viewModel.subjectEditMode == .select,
           let result = viewModel.subjectResult,
           result.instanceIDs.count > 1 {
            let fontSize = 11 / zoom
            let badgeRadius = 10 / zoom
            let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)

            for (orderIdx, instanceID) in result.instanceIDs.enumerated() {
                guard let normBox = result.instanceBounds[instanceID] else { continue }
                let box = CGRect(
                    x: targetRect.minX + normBox.minX * targetRect.width,
                    y: targetRect.minY + normBox.minY * targetRect.height,
                    width: normBox.width * targetRect.width,
                    height: normBox.height * targetRect.height
                )
                let isSelected = viewModel.selectedSubjectInstances.contains(instanceID)
                let isHovered = viewModel.hoveredSubjectInstance == instanceID

                let center = CGPoint(
                    x: min(targetRect.maxX - badgeRadius - 2 / zoom, max(targetRect.minX + badgeRadius + 2 / zoom, box.minX + badgeRadius + 4 / zoom)),
                    y: min(targetRect.maxY - badgeRadius - 2 / zoom, max(targetRect.minY + badgeRadius + 2 / zoom, box.minY + badgeRadius + 4 / zoom))
                )
                let circleRect = CGRect(
                    x: center.x - badgeRadius,
                    y: center.y - badgeRadius,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )

                let fillColor: NSColor = isSelected
                    ? NSColor(srgbRed: 0.08, green: 0.58, blue: 0.96, alpha: 0.95)
                    : (isHovered ? NSColor.systemYellow.withAlphaComponent(0.95) : NSColor.black.withAlphaComponent(0.72))
                cg.setFillColor(fillColor.cgColor)
                cg.fillEllipse(in: circleRect)

                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
                cg.setLineWidth(1.5 / zoom)
                cg.strokeEllipse(in: circleRect)

                let label = "\(orderIdx + 1)" as NSString
                let textColor: NSColor = (!isSelected && isHovered) ? .black : .white
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: textColor
                ]
                let textSize = label.size(withAttributes: attrs)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                label.draw(
                    at: NSPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2),
                    withAttributes: attrs
                )
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        // Draw live brush cursor ring when in erase / restore mode
        if (viewModel.subjectEditMode == .erase || viewModel.subjectEditMode == .restore),
           let hoverPt = subjectBrushHoverDocPoint,
           targetRect.contains(hoverPt) {
            let r = CGFloat(viewModel.subjectBrushSize / 2.0)
            let ringRect = CGRect(x: hoverPt.x - r, y: hoverPt.y - r, width: r * 2, height: r * 2)
            let isErase = viewModel.subjectEditMode == .erase
            cg.setFillColor((isErase ? NSColor.systemRed : NSColor.systemGreen).withAlphaComponent(0.16).cgColor)
            cg.fillEllipse(in: ringRect)
            cg.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            cg.setLineWidth(2.2 / zoom)
            cg.strokeEllipse(in: ringRect)
            cg.setStrokeColor((isErase ? NSColor.systemRed : NSColor.systemGreen).cgColor)
            cg.setLineWidth(1.2 / zoom)
            cg.strokeEllipse(in: ringRect)
        }

        cg.restoreGState()
    }

    private func hitTestExpandEdge(at point: CGPoint) -> CropEdge? {
        let r = CGRect(origin: .zero, size: viewModel.document.canvasSize)
        let tol: CGFloat = 16 / zoom

        let nearLeft = abs(point.x - r.minX) <= tol
        let nearRight = abs(point.x - r.maxX) <= tol
        let nearTop = abs(point.y - r.minY) <= tol
        let nearBottom = abs(point.y - r.maxY) <= tol

        if nearLeft && nearTop { return .topLeft }
        if nearRight && nearTop { return .topRight }
        if nearLeft && nearBottom { return .bottomLeft }
        if nearRight && nearBottom { return .bottomRight }
        if nearTop && point.x >= r.minX - tol && point.x <= r.maxX + tol { return .top }
        if nearBottom && point.x >= r.minX - tol && point.x <= r.maxX + tol { return .bottom }
        if nearLeft && point.y >= r.minY - tol && point.y <= r.maxY + tol { return .left }
        if nearRight && point.y >= r.minY - tol && point.y <= r.maxY + tol { return .right }
        return nil
    }

    // MARK: - Mouse Events

    private var isStampPlacementTool: Bool {
        viewModel.selectedTool == .stamp || viewModel.selectedTool == .customIcon
    }

    private static let stampCursor: NSCursor = {
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size)
        image.lockFocus()
        guard let cg = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return .crosshair
        }

        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        let bodyPath = CGMutablePath()
        // Stamp handle knob
        bodyPath.addEllipse(in: CGRect(x: 9.5, y: 16.5, width: 9.0, height: 8.5))
        // Tapered neck connecting knob to base
        bodyPath.move(to: CGPoint(x: 11.6, y: 17.8))
        bodyPath.addQuadCurve(to: CGPoint(x: 9.2, y: 11.8), control: CGPoint(x: 11.4, y: 14.0))
        bodyPath.addLine(to: CGPoint(x: 18.8, y: 11.8))
        bodyPath.addQuadCurve(to: CGPoint(x: 16.4, y: 17.8), control: CGPoint(x: 16.6, y: 14.0))
        bodyPath.closeSubpath()
        // Stamp base block
        bodyPath.addRoundedRect(in: CGRect(x: 4.5, y: 7.4, width: 19.0, height: 4.8), cornerWidth: 1.8, cornerHeight: 1.8)
        // Bottom rubber ink pad
        bodyPath.addRoundedRect(in: CGRect(x: 6.2, y: 3.8, width: 15.6, height: 2.6), cornerWidth: 0.9, cornerHeight: 0.9)

        // Outer white halo for contrast on both light and dark canvases
        cg.addPath(bodyPath)
        cg.setStrokeColor(NSColor.white.cgColor)
        cg.setLineWidth(3.0)
        cg.strokePath()

        // Crisp dark charcoal fill
        cg.addPath(bodyPath)
        cg.setFillColor(NSColor(srgbRed: 0.13, green: 0.13, blue: 0.16, alpha: 1.0).cgColor)
        cg.fillPath()

        // Subtle white separator line between wooden base and ink pad
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        cg.setLineWidth(1.0)
        cg.move(to: CGPoint(x: 6.5, y: 6.9))
        cg.addLine(to: CGPoint(x: 21.5, y: 6.9))
        cg.strokePath()

        // Tiny glossy highlight arc on the stamp knob
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        cg.setLineWidth(1.2)
        cg.addArc(center: CGPoint(x: 13.8, y: 20.8), radius: 2.7, startAngle: .pi * 0.62, endAngle: .pi * 0.96, clockwise: false)
        cg.strokePath()

        image.unlockFocus()
        // HotSpot sits at the bottom-center of the rubber ink pad (AppKit cursor origin is top-left)
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height - 4.5))
    }()

    func syncToolCursorIfHovered() {
        guard let window else { return }
        let loc = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(loc) else { return }
        if !isPanning && !isSpacePressed && isStampPlacementTool {
            Self.stampCursor.set()
        } else if !isPanning && !isSpacePressed && viewModel.selectedTool == .select {
            NSCursor.arrow.set()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds.insetBy(dx: -36, dy: -36),
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if !isPanning && !isSpacePressed && isStampPlacementTool {
            addCursorRect(visibleRect, cursor: Self.stampCursor)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        if !isPanning && !isSpacePressed && isStampPlacementTool {
            Self.stampCursor.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !isPanning && !isSpacePressed && isStampPlacementTool {
            NSCursor.arrow.set()
        }
    }

    private func hitTestRotationZone(at point: CGPoint, in layer: CanvasLayer) -> Bool {
        if case .shape(let p) = layer.content, p.kind == .line || p.kind == .polyline || p.kind == .arrow || p.kind == .curvedArrow {
            return false
        }
        if case .mosaic = layer.content, let pts = layer.controlPoints, pts.count >= 3 {
            return false
        }
        let localPt = unrotatedPoint(point, for: layer)
        let f = layer.frame
        if f.contains(localPt) { return false }
        let corners = [
            CGPoint(x: f.minX, y: f.minY),
            CGPoint(x: f.maxX, y: f.minY),
            CGPoint(x: f.minX, y: f.maxY),
            CGPoint(x: f.maxX, y: f.maxY)
        ]
        let minDist: CGFloat = 6 / zoom
        let maxDist: CGFloat = 24 / zoom
        return corners.contains { c in
            let d = hypot(localPt.x - c.x, localPt.y - c.y)
            return d >= minDist && d <= maxDist
        }
    }

    private static let rotationCursor: NSCursor = {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size)
        image.lockFocus()
        guard let cg = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return .crosshair
        }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let r: CGFloat = 6.2
        // Curved arc (270 degrees)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)

        let drawArc = { (color: CGColor, width: CGFloat) in
            cg.setStrokeColor(color)
            cg.setLineWidth(width)
            cg.addArc(center: center, radius: r, startAngle: .pi * 0.2, endAngle: .pi * 1.65, clockwise: false)
            cg.strokePath()
            // Arrowhead at end of arc
            let endPt = CGPoint(x: center.x + cos(.pi * 0.2) * r, y: center.y + sin(.pi * 0.2) * r)
            cg.move(to: CGPoint(x: endPt.x - 4.0, y: endPt.y + 0.5))
            cg.addLine(to: endPt)
            cg.addLine(to: CGPoint(x: endPt.x + 0.5, y: endPt.y + 4.0))
            cg.strokePath()
        }
        drawArc(NSColor.white.cgColor, 3.4)
        drawArc(NSColor.black.cgColor, 1.6)
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    override func mouseMoved(with event: NSEvent) {
        let pt = docPoint(from: event)
        if viewModel.selectedTool == .crop {
            if let edge = activeCropEdge ?? hitTestCropEdge(at: pt) {
                cursor(for: edge).set()
            } else {
                NSCursor.arrow.set()
            }
            return
        }
        if viewModel.selectedTool == .expand {
            if let edge = activeExpandEdge ?? hitTestExpandEdge(at: pt) {
                cursor(for: edge).set()
            } else {
                NSCursor.arrow.set()
            }
            return
        }
        if viewModel.selectedTool == .removeBackground {
            switch viewModel.subjectEditMode {
            case .select:
                subjectBrushHoverDocPoint = nil
                let hitID = hitTestSubjectInstance(at: pt)
                viewModel.setHoveredSubjectInstance(hitID)
                if hitID != nil {
                    NSCursor.pointingHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            case .erase, .restore:
                viewModel.setHoveredSubjectInstance(nil)
                subjectBrushHoverDocPoint = pt
                NSCursor.crosshair.set()
                needsDisplay = true
            case .roi:
                viewModel.setHoveredSubjectInstance(nil)
                subjectBrushHoverDocPoint = nil
                NSCursor.crosshair.set()
            }
            return
        }
        if !isPanning && !isSpacePressed && isStampPlacementTool {
            Self.stampCursor.set()
            return
        }
        let isShapeOrSelect = viewModel.selectedTool == .select ||
            viewModel.selectedTool == .rectangle ||
            viewModel.selectedTool == .ellipse ||
            viewModel.selectedTool == .line ||
            viewModel.selectedTool == .polyline ||
            viewModel.selectedTool == .arrow ||
            viewModel.selectedTool == .curvedArrow ||
            viewModel.selectedTool == .mosaic

        if isShapeOrSelect,
           viewModel.selectedLayerIDs.count == 1,
           let layer = viewModel.primarySelectedLayer {
            if let handle = hitTestHandle(at: pt, in: layer) {
                resizeCursor(for: handle, rotation: layer.rotation).set()
                return
            }
            if hitTestEndpointIndex(at: pt, in: layer) != nil {
                NSCursor.crosshair.set()
                return
            }
            if case .shape(let p) = layer.content, p.kind == .curvedArrow {
                if let selIdx = selectedAnchorIndex,
                   hitTestBezierHandle(at: pt, in: layer, anchorIndex: selIdx) != nil {
                    NSCursor.crosshair.set()
                    return
                }
                if hitTestAnchorIndex(at: pt, in: layer) != nil {
                    NSCursor.crosshair.set()
                    return
                }
            }
            if case .shape(let p) = layer.content, p.kind == .polyline {
                if hitTestAnchorIndex(at: pt, in: layer) != nil {
                    NSCursor.crosshair.set()
                    return
                }
            }
            if viewModel.selectedTool == .select && hitTestRotationZone(at: pt, in: layer) {
                Self.rotationCursor.set()
                return
            }
            if hitTestSameToolShape(at: pt, in: layer) {
                Self.moveCursor.set()
                return
            }
            NSCursor.arrow.set()
        } else if let targetKind = shapeKind(for: viewModel.selectedTool) {
            let hoveredSameShape = viewModel.document.layers.reversed().contains { layer in
                if case .shape(let p) = layer.content,
                   p.kind == targetKind,
                   hitTestSameToolShape(at: pt, in: layer) {
                    return true
                }
                return false
            }
            if hoveredSameShape {
                Self.moveCursor.set()
                return
            }
            NSCursor.arrow.set()
        }
        if viewModel.selectedTool == .curvedArrow && !draftCurvedPoints.isEmpty {
            hoverDocPoint = pt
            needsDisplay = true
        }
        if viewModel.selectedTool == .polyline && !draftPolylinePoints.isEmpty {
            if let last = draftPolylinePoints.last, event.modifierFlags.contains(.shift) {
                hoverDocPoint = constrainedPoint(from: last, to: pt, tool: .polyline, shift: true)
            } else {
                hoverDocPoint = pt
            }
            needsDisplay = true
        }
        if viewModel.selectedTool == .mosaic && isPolyLassoDrawing && !draftPolyLassoPoints.isEmpty {
            if let last = draftPolyLassoPoints.last, event.modifierFlags.contains(.shift) {
                hoverDocPoint = constrainedPoint(from: last, to: pt, tool: .polyline, shift: true)
            } else {
                hoverDocPoint = pt
            }
            needsDisplay = true
        }
    }

    private func resizeCursor(for handle: ResizeHandle, rotation: Double) -> NSCursor {
        let baseAngle: Double
        switch handle {
        case .topLeft, .bottomRight:
            baseAngle = 45.0
        case .topRight, .bottomLeft:
            baseAngle = 135.0
        }
        let normalized = ((baseAngle + rotation).truncatingRemainder(dividingBy: 180.0) + 180.0)
            .truncatingRemainder(dividingBy: 180.0)
        if normalized < 22.5 || normalized >= 157.5 {
            return .resizeLeftRight
        } else if normalized < 67.5 {
            return Self.diagonalNWSECursor
        } else if normalized < 112.5 {
            return .resizeUpDown
        } else {
            return Self.diagonalNESWCursor
        }
    }

    private func cursor(for edge: CropEdge) -> NSCursor {
        switch edge {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return Self.diagonalNWSECursor
        case .topRight, .bottomLeft:
            return Self.diagonalNESWCursor
        }
    }

    private static let moveCursor: NSCursor = {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size)
        image.lockFocus()
        guard let cg = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return .crosshair
        }
        cg.translateBy(x: size.width / 2, y: size.height / 2)

        // 4-way cross-arrow polygon
        let arm: CGFloat = 7.5
        let shaft: CGFloat = 1.15
        let head: CGFloat = 3.2
        let headBack: CGFloat = 4.5

        let path = CGMutablePath()
        // Up arrow
        path.move(to: CGPoint(x: 0, y: arm))
        path.addLine(to: CGPoint(x: head, y: headBack))
        path.addLine(to: CGPoint(x: shaft, y: headBack))
        path.addLine(to: CGPoint(x: shaft, y: shaft))
        // Right arrow
        path.addLine(to: CGPoint(x: headBack, y: shaft))
        path.addLine(to: CGPoint(x: headBack, y: head))
        path.addLine(to: CGPoint(x: arm, y: 0))
        path.addLine(to: CGPoint(x: headBack, y: -head))
        path.addLine(to: CGPoint(x: headBack, y: -shaft))
        path.addLine(to: CGPoint(x: shaft, y: -shaft))
        // Down arrow
        path.addLine(to: CGPoint(x: shaft, y: -headBack))
        path.addLine(to: CGPoint(x: head, y: -headBack))
        path.addLine(to: CGPoint(x: 0, y: -arm))
        path.addLine(to: CGPoint(x: -head, y: -headBack))
        path.addLine(to: CGPoint(x: -shaft, y: -headBack))
        path.addLine(to: CGPoint(x: -shaft, y: -shaft))
        // Left arrow
        path.addLine(to: CGPoint(x: -headBack, y: -shaft))
        path.addLine(to: CGPoint(x: -headBack, y: -head))
        path.addLine(to: CGPoint(x: -arm, y: 0))
        path.addLine(to: CGPoint(x: -headBack, y: head))
        path.addLine(to: CGPoint(x: -headBack, y: shaft))
        path.addLine(to: CGPoint(x: -shaft, y: shaft))
        // Back to Up
        path.addLine(to: CGPoint(x: -shaft, y: headBack))
        path.addLine(to: CGPoint(x: -head, y: headBack))
        path.closeSubpath()

        cg.addPath(path)
        cg.setStrokeColor(NSColor.white.cgColor)
        cg.setLineWidth(2.0)
        cg.setLineJoin(.round)
        cg.strokePath()

        cg.addPath(path)
        cg.setFillColor(NSColor.black.cgColor)
        cg.fillPath()

        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    private static let diagonalNWSECursor: NSCursor = makeDiagonalCursor(nwToSE: true)
    private static let diagonalNESWCursor: NSCursor = makeDiagonalCursor(nwToSE: false)

    private static func makeDiagonalCursor(nwToSE: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        guard let cg = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return .crosshair
        }
        cg.translateBy(x: size.width / 2, y: size.height / 2)
        if !nwToSE {
            cg.scaleBy(x: -1, y: 1)
        }
        // In AppKit coords (y up), NW is (-x, +y) and SE is (+x, -y)
        let path = CGMutablePath()
        // Double-headed arrow polygon
        path.move(to: CGPoint(x: -6, y: 6))
        path.addLine(to: CGPoint(x: -1.5, y: 6))
        path.addLine(to: CGPoint(x: -3.2, y: 4.3))
        path.addLine(to: CGPoint(x: 4.3, y: -3.2))
        path.addLine(to: CGPoint(x: 6, y: -1.5))
        path.addLine(to: CGPoint(x: 6, y: -6))
        path.addLine(to: CGPoint(x: 1.5, y: -6))
        path.addLine(to: CGPoint(x: 3.2, y: -4.3))
        path.addLine(to: CGPoint(x: -4.3, y: 3.2))
        path.addLine(to: CGPoint(x: -6, y: 1.5))
        path.closeSubpath()

        cg.addPath(path)
        cg.setStrokeColor(NSColor.white.cgColor)
        cg.setLineWidth(2.2)
        cg.setLineJoin(.round)
        cg.strokePath()

        cg.addPath(path)
        cg.setFillColor(NSColor.black.cgColor)
        cg.fillPath()

        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = docPoint(from: event)
        dragStart = pt
        dragCurrent = pt
        pushedUndoForDrag = false
        activeResizeHandle = nil
        activeAnchorIndex = nil
        activeBezierHandle = nil
        activeEndpointIndex = nil
        isRotatingSelection = false
        isDraggingSelection = false
        isOptionDragDuplicate = event.modifierFlags.contains(.option)
        isCreatingLayer = false
        isMarqueeSelecting = false

        let tool = viewModel.selectedTool

        if tool == .hand || isSpacePressed {
            isPanning = true
            panStartScreenPoint = event.locationInWindow
            panStartOrigin = enclosingScrollView?.contentView.bounds.origin
            if !pushedClosedHandCursor {
                NSCursor.closedHand.push()
                pushedClosedHandCursor = true
            }
            return
        }

        if tool == .crop {
            activeCropEdge = hitTestCropEdge(at: pt)
            initialCropInsets = (viewModel.cropTop, viewModel.cropBottom, viewModel.cropLeft, viewModel.cropRight)
            if let edge = activeCropEdge {
                cursor(for: edge).set()
            }
            return
        }

        if tool == .expand {
            activeExpandEdge = hitTestExpandEdge(at: pt)
            expandDragStartScreen = NSEvent.mouseLocation
            initialExpandState = viewModel.document.canvasExpansion
            pushedUndoForExpandDrag = false
            return
        }

        if tool == .removeBackground {
            switch viewModel.subjectEditMode {
            case .select:
                if let hitID = hitTestSubjectInstance(at: pt) {
                    if event.clickCount >= 2 {
                        viewModel.selectedSubjectInstances = [hitID]
                        viewModel.copySelectedSubjectsToClipboard()
                    } else {
                        let additive = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
                        viewModel.selectSubjectInstance(hitID, additive: additive)
                    }
                    needsDisplay = true
                } else if viewModel.subjectResult != nil, !viewModel.selectedSubjectInstances.isEmpty {
                    viewModel.selectedSubjectInstances.removeAll()
                    viewModel.setSubjectShowCutoutPreview(false)
                    needsDisplay = true
                }
            case .erase, .restore:
                if let normPt = normalizedSubjectPoint(from: pt, clamp: true), viewModel.subjectResult != nil {
                    isSubjectBrushing = true
                    subjectBrushHoverDocPoint = pt
                    viewModel.beginSubjectBrushStroke(
                        atNormalizedPoint: normPt,
                        isErase: viewModel.subjectEditMode == .erase
                    )
                    needsDisplay = true
                }
            case .roi:
                let targetRect = viewModel.subjectTargetRect
                if targetRect.contains(pt) {
                    isSubjectROIDragging = true
                    subjectROICurrentRect = CGRect(origin: pt, size: .zero)
                    needsDisplay = true
                }
            }
            return
        }

        if tool == .polyline {
            if event.modifierFlags.contains(.command) {
                isCommandPolylineDrawing = true
                let nextPt: CGPoint
                if let last = draftPolylinePoints.last, event.modifierFlags.contains(.shift) {
                    nextPt = constrainedPoint(from: last, to: pt, tool: .polyline, shift: true)
                } else {
                    nextPt = pt
                }
                draftPolylinePoints.append(nextPt)
                hoverDocPoint = nextPt
                needsDisplay = true
                return
            } else if !draftPolylinePoints.isEmpty {
                finishDraftPolyline()
            }
        }

        if tool == .stamp {
            placeStamp(at: pt)
            return
        }

        if tool == .customIcon {
            placeCustomIcon(at: pt)
            return
        }

        if tool == .text {
            placeText(at: pt)
            return
        }

        if tool == .marquee {
            if viewModel.activeMarqueeMode == .freehand {
                selectedAnchorIndex = nil
                viewModel.selectedLayerIDs.removeAll()
                isFreehandLassoDrawing = true
                draftFreehandLassoPoints = [pt]
                needsDisplay = true
                return
            } else {
                if viewModel.activeMarqueeFreehandPoints == nil,
                   let existing = viewModel.activeMarqueeRect,
                   let hitHandle = hitTestMarqueeHandle(at: pt, in: existing) {
                    activeMarqueeToolHandle = hitHandle
                    initialMarqueeRect = existing
                    dragStart = pt
                    dragCurrent = pt
                    needsDisplay = true
                    return
                }
                selectedAnchorIndex = nil
                viewModel.selectedLayerIDs.removeAll()
                isCreatingLayer = true
                dragStart = pt
                dragCurrent = pt
                needsDisplay = true
                return
            }
        }

        if tool == .mosaic {
            switch viewModel.activeMosaicSelectionMode {
            case .polygonalLasso:
                if !isPolyLassoDrawing {
                    selectedAnchorIndex = nil
                    viewModel.selectedLayerIDs.removeAll()
                    isPolyLassoDrawing = true
                    draftPolyLassoPoints = [pt]
                    hoverDocPoint = pt
                    needsDisplay = true
                    return
                } else {
                    if event.clickCount >= 2 {
                        finishDraftPolyLasso()
                        return
                    }
                    if draftPolyLassoPoints.count >= 3,
                       let first = draftPolyLassoPoints.first,
                       hypot(pt.x - first.x, pt.y - first.y) <= 12 / zoom {
                        finishDraftPolyLasso()
                        return
                    }
                    let nextPt: CGPoint
                    if let last = draftPolyLassoPoints.last, event.modifierFlags.contains(.shift) {
                        nextPt = constrainedPoint(from: last, to: pt, tool: .polyline, shift: true)
                    } else {
                        nextPt = pt
                    }
                    if let last = draftPolyLassoPoints.last, hypot(nextPt.x - last.x, nextPt.y - last.y) > 2 {
                        draftPolyLassoPoints.append(nextPt)
                    }
                    hoverDocPoint = nextPt
                    needsDisplay = true
                    return
                }

            case .lasso:
                selectedAnchorIndex = nil
                viewModel.selectedLayerIDs.removeAll()
                isFreehandLassoDrawing = true
                draftFreehandLassoPoints = [pt]
                needsDisplay = true
                return

            case .rectangle, .ellipse:
                // 1) Anchor handle or resize handle of currently selected mosaic
                if viewModel.selectedLayerIDs.count == 1,
                   let layer = viewModel.primarySelectedLayer,
                   case .mosaic = layer.content {
                    if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer) {
                        selectedAnchorIndex = anchorIdx
                        activeAnchorIndex = anchorIdx
                        viewModel.pushUndoSnapshot()
                        pushedUndoForDrag = true
                        needsDisplay = true
                        return
                    }
                    if let handle = hitTestHandle(at: pt, in: layer) {
                        activeResizeHandle = handle
                        initialLayerFrames = [layer.id: layer.frame]
                        return
                    }
                }
                // 2) Select & move ANY existing mosaic layer clicked on canvas
                for layer in viewModel.document.layers.reversed() {
                    if case .mosaic = layer.content {
                        let hit: Bool
                        if let pts = layer.controlPoints, pts.count >= 3 {
                            hit = pointInPolygon(pt, polygon: pts) || distanceToClosedPolygon(pt: pt, points: pts) <= 8 / zoom
                        } else {
                            let localPt = unrotatedPoint(pt, for: layer)
                            hit = layer.frame.insetBy(dx: -4, dy: -4).contains(localPt)
                        }
                        if hit {
                            viewModel.selectedLayerIDs = [layer.id]
                            beginDraggingCurrentSelection()
                            needsDisplay = true
                            return
                        }
                    }
                }
                selectedAnchorIndex = nil
                viewModel.selectedLayerIDs.removeAll()
                isCreatingLayer = true
                needsDisplay = true
                return
            }
        }

        if tool == .select {
            // Handle Photoshop-style curved arrow pen edit modes when a single curved arrow is selected
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               case .shape(let p) = layer.content,
               p.kind == .curvedArrow {
                if viewModel.curvedArrowEditMode == .deleteAnchor {
                    if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer) {
                        contextMenuAnchorIndex = anchorIdx
                        deleteCurvedAnchor()
                        return
                    }
                } else if viewModel.curvedArrowEditMode == .addAnchor {
                    if hitTestAnchorIndex(at: pt, in: layer) == nil,
                       hitTestLayer(at: pt)?.id == layer.id {
                        contextMenuDocPoint = pt
                        addCurvedAnchor()
                        if let newIdx = hitTestAnchorIndex(at: pt, in: viewModel.primarySelectedLayer ?? layer) {
                            activeAnchorIndex = newIdx
                        }
                        return
                    }
                }
            }

            // Check line / arrow endpoint handle dragging first
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               let endIdx = hitTestEndpointIndex(at: pt, in: layer) {
                activeEndpointIndex = endIdx
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
                return
            }

            // Check Bezier curvature handle dragging on currently selected anchor first
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               case .shape(let p) = layer.content,
               p.kind == .curvedArrow,
               let selIdx = selectedAnchorIndex,
               let hitHandle = hitTestBezierHandle(at: pt, in: layer, anchorIndex: selIdx) {
                activeBezierHandle = hitHandle
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
                return
            }

            // Check curved arrow anchor handle dragging first
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               let anchorIdx = hitTestAnchorIndex(at: pt, in: layer) {
                selectedAnchorIndex = anchorIdx
                activeAnchorIndex = anchorIdx
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
                needsDisplay = true
                return
            }

            // Check resize handle on single selected layer
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               let handle = hitTestHandle(at: pt, in: layer) {
                activeResizeHandle = handle
                initialLayerFrames = [layer.id: layer.frame]
                if let sp = layer.startPoint, let ep = layer.endPoint {
                    initialLinePoints = [layer.id: (sp, ep)]
                }
                return
            }

            // Check corner-outer rotation zone on single selected layer
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer,
               hitTestRotationZone(at: pt, in: layer) {
                isRotatingSelection = true
                let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
                rotationStartAngle = Double(atan2(pt.y - center.y, pt.x - center.x) * 180.0 / .pi)
                rotationInitialValue = layer.rotation
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
                Self.rotationCursor.set()
                return
            }

            if let hit = hitTestLayer(at: pt) {
                // Double-clicking on a curved arrow shaft inserts a new middle anchor immediately
                if event.clickCount == 2,
                   case .shape(let p) = hit.content,
                   p.kind == .curvedArrow,
                   hitTestAnchorIndex(at: pt, in: hit) == nil {
                    viewModel.selectedLayerIDs = [hit.id]
                    contextMenuDocPoint = pt
                    addCurvedAnchor()
                    return
                }
                // Double-clicking on a polygon mosaic edge inserts a new anchor on that edge
                if event.clickCount == 2,
                   case .mosaic = hit.content,
                   let pts = hit.controlPoints, pts.count >= 3,
                   hitTestAnchorIndex(at: pt, in: hit) == nil,
                   distanceToClosedPolygon(pt: pt, points: pts) <= 12 / zoom {
                    viewModel.selectedLayerIDs = [hit.id]
                    contextMenuDocPoint = pt
                    addPolygonAnchor()
                    return
                }
                let targetIDs = viewModel.expandedSelectionIDs(for: hit.id)
                if event.modifierFlags.contains(.shift) {
                    if targetIDs.isSubset(of: viewModel.selectedLayerIDs) {
                        viewModel.selectedLayerIDs.subtract(targetIDs)
                    } else {
                        viewModel.selectedLayerIDs.formUnion(targetIDs)
                    }
                } else if !viewModel.selectedLayerIDs.contains(hit.id) {
                    viewModel.selectedLayerIDs = targetIDs
                }
                beginDraggingCurrentSelection()
            } else if viewModel.selectedLayerIDs.count >= 2,
                      !event.modifierFlags.contains(.shift),
                      let unionRect = selectionUnionRect,
                      unionRect.insetBy(dx: -6 / zoom, dy: -6 / zoom).contains(pt) {
                beginDraggingCurrentSelection()
            } else {
                selectedAnchorIndex = nil
                if !event.modifierFlags.contains(.shift) {
                    viewModel.selectedLayerIDs.removeAll()
                }
                isMarqueeSelecting = true
            }
            needsDisplay = true
        } else {
            // Even while a shape drawing tool is active, allow grabbing handles of the currently selected shape
            if viewModel.selectedLayerIDs.count == 1,
               let layer = viewModel.primarySelectedLayer {
                if case .shape(let p) = layer.content, p.kind == .curvedArrow {
                    if let selIdx = selectedAnchorIndex,
                       let hitHandle = hitTestBezierHandle(at: pt, in: layer, anchorIndex: selIdx) {
                        activeBezierHandle = hitHandle
                        viewModel.pushUndoSnapshot()
                        pushedUndoForDrag = true
                        return
                    }
                    if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer) {
                        selectedAnchorIndex = anchorIdx
                        activeAnchorIndex = anchorIdx
                        viewModel.pushUndoSnapshot()
                        pushedUndoForDrag = true
                        needsDisplay = true
                        return
                    }
                }
                if case .shape(let p) = layer.content, p.kind == .polyline {
                    if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer) {
                        selectedAnchorIndex = anchorIdx
                        activeAnchorIndex = anchorIdx
                        viewModel.pushUndoSnapshot()
                        pushedUndoForDrag = true
                        needsDisplay = true
                        return
                    }
                }
                if let endIdx = hitTestEndpointIndex(at: pt, in: layer) {
                    activeEndpointIndex = endIdx
                    viewModel.pushUndoSnapshot()
                    pushedUndoForDrag = true
                    return
                }
                if let handle = hitTestHandle(at: pt, in: layer) {
                    activeResizeHandle = handle
                    initialLayerFrames = [layer.id: layer.frame]
                    if let sp = layer.startPoint, let ep = layer.endPoint {
                        initialLinePoints = [layer.id: (sp, ep)]
                    }
                    return
                }
                if hitTestSameToolShape(at: pt, in: layer) {
                    beginDraggingCurrentSelection()
                    return
                }
            }
            // Allow selecting & moving an existing shape drawn with the same shape tool
            if let targetKind = shapeKind(for: tool) {
                for layer in viewModel.document.layers.reversed() {
                    if case .shape(let p) = layer.content,
                       p.kind == targetKind,
                       hitTestSameToolShape(at: pt, in: layer) {
                        if !viewModel.selectedLayerIDs.contains(layer.id) {
                            selectedAnchorIndex = nil
                            viewModel.selectedLayerIDs = viewModel.expandedSelectionIDs(for: layer.id)
                        }
                        beginDraggingCurrentSelection()
                        needsDisplay = true
                        return
                    }
                }
            }
            // Otherwise deselect any currently selected layer and start drawing a new shape
            selectedAnchorIndex = nil
            viewModel.selectedLayerIDs.removeAll()
            isCreatingLayer = true
            needsDisplay = true
        }
    }

    private func constrainedPoint(from start: CGPoint, to current: CGPoint, tool: ToolKind, shift: Bool) -> CGPoint {
        guard shift else { return current }
        let dx = current.x - start.x
        let dy = current.y - start.y
        if tool == .arrow || tool == .polyline {
            // Snap to horizontal, vertical, or 45-degree diagonal
            let len = hypot(dx, dy)
            guard len > 0.001 else { return current }
            let step = CGFloat.pi / 4.0
            let snappedAngle = (atan2(dy, dx) / step).rounded() * step
            let cosVal = cos(snappedAngle)
            let sinVal = sin(snappedAngle)
            let nx = abs(cosVal) < 1e-10 ? 0 : cosVal * len
            let ny = abs(sinVal) < 1e-10 ? 0 : sinVal * len
            return CGPoint(x: start.x + nx, y: start.y + ny)
        } else if tool == .line || tool == .curvedArrow {
            // Snap strictly to horizontal or vertical
            if abs(dx) >= abs(dy) {
                return CGPoint(x: current.x, y: start.y)
            } else {
                return CGPoint(x: start.x, y: current.y)
            }
        } else {
            // Square / circle / uniform aspect ratio for all other shapes
            let side = max(abs(dx), abs(dy))
            let sx: CGFloat = dx >= 0 ? 1 : -1
            let sy: CGFloat = dy >= 0 ? 1 : -1
            return CGPoint(x: start.x + sx * side, y: start.y + sy * side)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if isPanning,
           let startScreen = panStartScreenPoint,
           let startOrigin = panStartOrigin,
           let scrollView = enclosingScrollView {
            let currentScreen = event.locationInWindow
            let dx = currentScreen.x - startScreen.x
            let dy = currentScreen.y - startScreen.y
            let newOrigin = NSPoint(x: startOrigin.x - dx, y: startOrigin.y + dy)
            scrollView.contentView.scroll(to: newOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }

        guard let start = dragStart else { return }
        let rawCurrent = docPoint(from: event)
        if viewModel.selectedTool == .removeBackground {
            if isSubjectBrushing, let normPt = normalizedSubjectPoint(from: rawCurrent, clamp: true) {
                subjectBrushHoverDocPoint = rawCurrent
                viewModel.appendSubjectBrushPoint(normPt)
                needsDisplay = true
                return
            }
            if isSubjectROIDragging {
                let targetRect = viewModel.subjectTargetRect
                let clampedStart = CGPoint(
                    x: min(targetRect.maxX, max(targetRect.minX, start.x)),
                    y: min(targetRect.maxY, max(targetRect.minY, start.y))
                )
                let clampedCur = CGPoint(
                    x: min(targetRect.maxX, max(targetRect.minX, rawCurrent.x)),
                    y: min(targetRect.maxY, max(targetRect.minY, rawCurrent.y))
                )
                subjectROICurrentRect = CGRect(
                    x: min(clampedStart.x, clampedCur.x),
                    y: min(clampedStart.y, clampedCur.y),
                    width: abs(clampedCur.x - clampedStart.x),
                    height: abs(clampedCur.y - clampedStart.y)
                )
                needsDisplay = true
                return
            }
            return
        }
        let isShift = event.modifierFlags.contains(.shift)
        let current = isCreatingLayer
            ? constrainedPoint(from: start, to: rawCurrent, tool: viewModel.selectedTool, shift: isShift)
            : rawCurrent
        dragCurrent = current
        let dx = current.x - start.x
        let dy = current.y - start.y

        if let mHandle = activeMarqueeToolHandle, let initRect = initialMarqueeRect {
            let canvasBounds = CGRect(origin: .zero, size: viewModel.document.canvasSize)
            var minX = initRect.minX
            var minY = initRect.minY
            var maxX = initRect.maxX
            var maxY = initRect.maxY
            let minSize: CGFloat = 4

            switch mHandle {
            case .move:
                let clampedDx = max(-initRect.minX, min(dx, canvasBounds.maxX - initRect.maxX))
                let clampedDy = max(-initRect.minY, min(dy, canvasBounds.maxY - initRect.maxY))
                minX += clampedDx
                maxX += clampedDx
                minY += clampedDy
                maxY += clampedDy
            case .topLeft:
                minX = min(maxX - minSize, max(0, initRect.minX + dx))
                minY = min(maxY - minSize, max(0, initRect.minY + dy))
            case .top:
                minY = min(maxY - minSize, max(0, initRect.minY + dy))
            case .topRight:
                maxX = max(minX + minSize, min(canvasBounds.maxX, initRect.maxX + dx))
                minY = min(maxY - minSize, max(0, initRect.minY + dy))
            case .right:
                maxX = max(minX + minSize, min(canvasBounds.maxX, initRect.maxX + dx))
            case .bottomRight:
                maxX = max(minX + minSize, min(canvasBounds.maxX, initRect.maxX + dx))
                maxY = max(minY + minSize, min(canvasBounds.maxY, initRect.maxY + dy))
            case .bottom:
                maxY = max(minY + minSize, min(canvasBounds.maxY, initRect.maxY + dy))
            case .bottomLeft:
                minX = min(maxX - minSize, max(0, initRect.minX + dx))
                maxY = max(minY + minSize, min(canvasBounds.maxY, initRect.maxY + dy))
            case .left:
                minX = min(maxX - minSize, max(0, initRect.minX + dx))
            }

            viewModel.activeMarqueeRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            needsDisplay = true
            return
        }

        if let edge = activeExpandEdge, let startScreen = expandDragStartScreen {
            let nowScreen = NSEvent.mouseLocation
            let sdx = (nowScreen.x - startScreen.x) / zoom
            let sdy = (startScreen.y - nowScreen.y) / zoom
            let initExp = initialExpandState

            var newTop = initExp.top
            var newBottom = initExp.bottom
            var newLeft = initExp.left
            var newRight = initExp.right

            switch edge {
            case .top:
                newTop = max(0, initExp.top - sdy)
            case .bottom:
                newBottom = max(0, initExp.bottom + sdy)
            case .left:
                newLeft = max(0, initExp.left - sdx)
            case .right:
                newRight = max(0, initExp.right + sdx)
            case .topLeft:
                newTop = max(0, initExp.top - sdy)
                newLeft = max(0, initExp.left - sdx)
            case .topRight:
                newTop = max(0, initExp.top - sdy)
                newRight = max(0, initExp.right + sdx)
            case .bottomLeft:
                newBottom = max(0, initExp.bottom + sdy)
                newLeft = max(0, initExp.left - sdx)
            case .bottomRight:
                newBottom = max(0, initExp.bottom + sdy)
                newRight = max(0, initExp.right + sdx)
            }

            if !pushedUndoForExpandDrag {
                viewModel.pushUndoSnapshot()
                pushedUndoForExpandDrag = true
            }
            viewModel.setCanvasExpansion(
                top: newTop,
                bottom: newBottom,
                left: newLeft,
                right: newRight,
                recordUndo: false
            )
            needsDisplay = true
            return
        }

        if let edge = activeCropEdge {
            cursor(for: edge).set()
            let targetSize = viewModel.cropTargetRect.size
            let contentW = targetSize.width
            let contentH = targetSize.height
            let minSize: CGFloat = 16

            switch edge {
            case .top:
                viewModel.cropTop = max(0, min(contentH - initialCropInsets.bottom - minSize, initialCropInsets.top + dy))
            case .bottom:
                viewModel.cropBottom = max(0, min(contentH - initialCropInsets.top - minSize, initialCropInsets.bottom - dy))
            case .left:
                viewModel.cropLeft = max(0, min(contentW - initialCropInsets.right - minSize, initialCropInsets.left + dx))
            case .right:
                viewModel.cropRight = max(0, min(contentW - initialCropInsets.left - minSize, initialCropInsets.right - dx))
            case .topLeft:
                viewModel.cropTop = max(0, min(contentH - initialCropInsets.bottom - minSize, initialCropInsets.top + dy))
                viewModel.cropLeft = max(0, min(contentW - initialCropInsets.right - minSize, initialCropInsets.left + dx))
            case .topRight:
                viewModel.cropTop = max(0, min(contentH - initialCropInsets.bottom - minSize, initialCropInsets.top + dy))
                viewModel.cropRight = max(0, min(contentW - initialCropInsets.left - minSize, initialCropInsets.right - dx))
            case .bottomLeft:
                viewModel.cropBottom = max(0, min(contentH - initialCropInsets.top - minSize, initialCropInsets.bottom - dy))
                viewModel.cropLeft = max(0, min(contentW - initialCropInsets.right - minSize, initialCropInsets.left + dx))
            case .bottomRight:
                viewModel.cropBottom = max(0, min(contentH - initialCropInsets.top - minSize, initialCropInsets.bottom - dy))
                viewModel.cropRight = max(0, min(contentW - initialCropInsets.left - minSize, initialCropInsets.right - dx))
            }
            needsDisplay = true
            return
        }

        if isRotatingSelection,
           viewModel.selectedLayerIDs.count == 1,
           let id = viewModel.selectedLayerIDs.first,
           let layer = viewModel.primarySelectedLayer {
            let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
            let currentAngle = Double(atan2(rawCurrent.y - center.y, rawCurrent.x - center.x) * 180.0 / .pi)
            var newRotation = rotationInitialValue + (currentAngle - rotationStartAngle)
            // Normalize into [-180, 180]
            while newRotation > 180 { newRotation -= 360 }
            while newRotation < -180 { newRotation += 360 }
            if isShift {
                // Snap to 0, 45, 90, 135, 180 (and negative equivalents)
                newRotation = (newRotation / 45.0).rounded() * 45.0
                if newRotation == -180 { newRotation = 180 }
            }
            viewModel.updateLayer(id: id) { $0.rotation = newRotation }
            needsDisplay = true
            return
        }

        if let endIdx = activeEndpointIndex,
           viewModel.selectedLayerIDs.count == 1,
           let id = viewModel.selectedLayerIDs.first {
            viewModel.updateLayer(id: id) { layer in
                var s = layer.startPoint ?? CGPoint(x: layer.frame.minX, y: layer.frame.minY)
                var e = layer.endPoint ?? CGPoint(x: layer.frame.maxX, y: layer.frame.maxY)
                let endpointTool: ToolKind = {
                    if case .shape(let p) = layer.content, p.kind == .arrow {
                        return .arrow
                    }
                    return .line
                }()
                if endIdx == 0 {
                    s = constrainedPoint(from: e, to: rawCurrent, tool: endpointTool, shift: isShift)
                } else {
                    e = constrainedPoint(from: s, to: rawCurrent, tool: endpointTool, shift: isShift)
                }
                layer.startPoint = s
                layer.endPoint = e
                layer.frame = CGRect(
                    x: min(s.x, e.x),
                    y: min(s.y, e.y),
                    width: max(8, abs(e.x - s.x)),
                    height: max(8, abs(e.y - s.y))
                ).insetBy(dx: -12, dy: -12)
            }
            needsDisplay = true
            return
        }

        if isFreehandLassoDrawing {
            if let last = draftFreehandLassoPoints.last {
                if hypot(rawCurrent.x - last.x, rawCurrent.y - last.y) >= 3 / zoom {
                    draftFreehandLassoPoints.append(rawCurrent)
                    needsDisplay = true
                }
            } else {
                draftFreehandLassoPoints.append(rawCurrent)
                needsDisplay = true
            }
            return
        }

        if isPolyLassoDrawing {
            return
        }

        if isCommandPolylineDrawing && !draftPolylinePoints.isEmpty {
            if let last = draftPolylinePoints.last, isShift {
                hoverDocPoint = constrainedPoint(from: last, to: rawCurrent, tool: .polyline, shift: true)
            } else {
                hoverDocPoint = rawCurrent
            }
            needsDisplay = true
            return
        }

        if let bh = activeBezierHandle,
           viewModel.selectedLayerIDs.count == 1,
           let id = viewModel.selectedLayerIDs.first {
            let breakMirror = event.modifierFlags.contains(.option)
            viewModel.updateLayer(id: id) { layer in
                guard let pts = layer.controlPoints, bh.anchorIndex < pts.count else { return }
                var handles = layer.handleOffsets ?? Array(repeating: .auto, count: pts.count)
                while handles.count < pts.count { handles.append(.auto) }

                let anchor = pts[bh.anchorIndex]
                let offset = CGPoint(x: current.x - anchor.x, y: current.y - anchor.y)
                if bh.isOut {
                    handles[bh.anchorIndex].outOffset = offset
                    handles[bh.anchorIndex].hasCustomOut = true
                    if !breakMirror && bh.anchorIndex > 0 {
                        handles[bh.anchorIndex].inOffset = CGPoint(x: -offset.x, y: -offset.y)
                        handles[bh.anchorIndex].hasCustomIn = true
                    }
                } else {
                    handles[bh.anchorIndex].inOffset = offset
                    handles[bh.anchorIndex].hasCustomIn = true
                    if !breakMirror && bh.anchorIndex < pts.count - 1 {
                        handles[bh.anchorIndex].outOffset = CGPoint(x: -offset.x, y: -offset.y)
                        handles[bh.anchorIndex].hasCustomOut = true
                    }
                }
                layer.handleOffsets = handles
            }
            needsDisplay = true
            return
        }

        if let anchorIdx = activeAnchorIndex,
           viewModel.selectedLayerIDs.count == 1,
           let id = viewModel.selectedLayerIDs.first {
            viewModel.updateLayer(id: id) { layer in
                guard var pts = layer.controlPoints, anchorIdx < pts.count else { return }
                var targetPt = rawCurrent
                if isShift {
                    let isAngleSnapLayer: Bool
                    if case .shape(let p) = layer.content, p.kind == .polyline {
                        isAngleSnapLayer = true
                    } else if case .mosaic = layer.content {
                        isAngleSnapLayer = true
                    } else {
                        isAngleSnapLayer = false
                    }
                    if isAngleSnapLayer {
                        let refPt: CGPoint?
                        if anchorIdx > 0 {
                            refPt = pts[anchorIdx - 1]
                        } else if pts.count > 1 {
                            refPt = pts[1]
                        } else {
                            refPt = nil
                        }
                        if let ref = refPt {
                            targetPt = constrainedPoint(from: ref, to: rawCurrent, tool: .polyline, shift: true)
                        }
                    }
                }
                pts[anchorIdx] = targetPt
                layer.controlPoints = pts
                if case .mosaic = layer.content {
                    layer.frame = boundingRect(for: pts)
                } else {
                    layer.frame = boundingRect(for: pts).insetBy(dx: -16, dy: -16)
                }
            }
            needsDisplay = true
            return
        }

        if let handle = activeResizeHandle,
           viewModel.selectedLayerIDs.count == 1,
           let id = viewModel.selectedLayerIDs.first,
           let orig = initialLayerFrames[id] {
            if !pushedUndoForDrag {
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
            }
            let rotation = viewModel.document.layers.first(where: { $0.id == id })?.rotation ?? 0
            let rad = CGFloat(rotation) * .pi / 180.0
            let cosA = cos(rad)
            let sinA = sin(rad)
            let localDX = rotation == 0 ? dx : (dx * cosA + dy * sinA)
            let localDY = rotation == 0 ? dy : (-dx * sinA + dy * cosA)

            let minSide: CGFloat = 12
            let newW: CGFloat
            let newH: CGFloat
            if let lockedAspect = lockedAspectRatio(for: id, fallbackFrame: orig) {
                let rawW: CGFloat
                let rawH: CGFloat
                switch handle {
                case .topLeft:
                    rawW = orig.width - localDX
                    rawH = orig.height - localDY
                case .topRight:
                    rawW = orig.width + localDX
                    rawH = orig.height - localDY
                case .bottomLeft:
                    rawW = orig.width - localDX
                    rawH = orig.height + localDY
                case .bottomRight:
                    rawW = orig.width + localDX
                    rawH = orig.height + localDY
                }
                let scaleW = rawW / max(orig.width, 0.001)
                let scaleH = rawH / max(orig.height, 0.001)
                let chosenScale = abs(scaleW - 1.0) >= abs(scaleH - 1.0) ? scaleW : scaleH
                let refW = max(orig.width, orig.height * lockedAspect)
                let refH = refW / lockedAspect
                let minScale = max(minSide / max(refW, 0.001), minSide / max(refH, 0.001))
                let finalScale = max(minScale, chosenScale)
                newW = refW * finalScale
                newH = refH * finalScale
            } else {
                switch handle {
                case .topLeft:
                    newW = max(minSide, orig.width - localDX)
                    newH = max(minSide, orig.height - localDY)
                case .topRight:
                    newW = max(minSide, orig.width + localDX)
                    newH = max(minSide, orig.height - localDY)
                case .bottomLeft:
                    newW = max(minSide, orig.width - localDX)
                    newH = max(minSide, orig.height + localDY)
                case .bottomRight:
                    newW = max(minSide, orig.width + localDX)
                    newH = max(minSide, orig.height + localDY)
                }
            }

            let anchorSignX: CGFloat
            let anchorSignY: CGFloat
            switch handle {
            case .topLeft:
                anchorSignX = 1
                anchorSignY = 1
            case .topRight:
                anchorSignX = -1
                anchorSignY = 1
            case .bottomLeft:
                anchorSignX = 1
                anchorSignY = -1
            case .bottomRight:
                anchorSignX = -1
                anchorSignY = -1
            }
            let dLocalX = anchorSignX * (orig.width - newW) / 2.0
            let dLocalY = anchorSignY * (orig.height - newH) / 2.0
            let newCenterX = orig.midX + (rotation == 0 ? dLocalX : (dLocalX * cosA - dLocalY * sinA))
            let newCenterY = orig.midY + (rotation == 0 ? dLocalY : (dLocalX * sinA + dLocalY * cosA))
            let newFrame = CGRect(
                x: newCenterX - newW / 2.0,
                y: newCenterY - newH / 2.0,
                width: newW,
                height: newH
            )
            let origLine = initialLinePoints[id]
            viewModel.updateLayer(id: id) { layer in
                layer.frame = newFrame
                if let (sp, ep) = origLine, orig.width > 0, orig.height > 0 {
                    let sx = newFrame.width / orig.width
                    let sy = newFrame.height / orig.height
                    layer.startPoint = CGPoint(
                        x: newFrame.minX + (sp.x - orig.minX) * sx,
                        y: newFrame.minY + (sp.y - orig.minY) * sy
                    )
                    layer.endPoint = CGPoint(
                        x: newFrame.minX + (ep.x - orig.minX) * sx,
                        y: newFrame.minY + (ep.y - orig.minY) * sy
                    )
                }
            }
            needsDisplay = true
            return
        }

        if isDraggingSelection {
            if !pushedUndoForDrag {
                viewModel.pushUndoSnapshot()
                pushedUndoForDrag = true
                if isOptionDragDuplicate || event.modifierFlags.contains(.option) {
                    isOptionDragDuplicate = true
                    duplicateSelectionForDrag()
                }
            }
            let isOverIconDropZone = CustomIconStore.shared.isPointInDropZone(NSEvent.mouseLocation)
            if CustomIconStore.shared.isCanvasDragHoveringDropZone != isOverIconDropZone {
                CustomIconStore.shared.isCanvasDragHoveringDropZone = isOverIconDropZone
            }
            if isOverIconDropZone || isOptionDragDuplicate {
                NSCursor.dragCopy.set()
            } else {
                NSCursor.arrow.set()
            }
            let moveDX: CGFloat
            let moveDY: CGFloat
            if isShift {
                if abs(dx) >= abs(dy) {
                    moveDX = dx
                    moveDY = 0
                } else {
                    moveDX = 0
                    moveDY = dy
                }
            } else {
                moveDX = dx
                moveDY = dy
            }
            for (id, orig) in initialLayerFrames {
                viewModel.updateLayer(id: id) { layer in
                    layer.frame = orig.offsetBy(dx: moveDX, dy: moveDY)
                    if let pts = initialLinePoints[id] {
                        layer.startPoint = CGPoint(x: pts.0.x + moveDX, y: pts.0.y + moveDY)
                        layer.endPoint = CGPoint(x: pts.1.x + moveDX, y: pts.1.y + moveDY)
                    }
                    if let cpts = initialControlPoints[id] {
                        layer.controlPoints = cpts.map { CGPoint(x: $0.x + moveDX, y: $0.y + moveDY) }
                    }
                }
            }
            needsDisplay = true
            return
        }

        if isCreatingLayer || isMarqueeSelecting {
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isPanning {
            isPanning = false
            panStartScreenPoint = nil
            panStartOrigin = nil
            if pushedClosedHandCursor {
                NSCursor.pop()
                pushedClosedHandCursor = false
            }
            if !isSpacePressed && pushedOpenHandCursor {
                NSCursor.pop()
                pushedOpenHandCursor = false
            }
            return
        }

        if isSubjectBrushing {
            isSubjectBrushing = false
            needsDisplay = true
            return
        }

        if isSubjectROIDragging {
            isSubjectROIDragging = false
            let dragged = subjectROICurrentRect
            subjectROICurrentRect = nil
            if let rect = dragged, rect.width >= 16, rect.height >= 16 {
                let targetRect = viewModel.subjectTargetRect
                if targetRect.width > 0, targetRect.height > 0 {
                    let normROI = CGRect(
                        x: (rect.minX - targetRect.minX) / targetRect.width,
                        y: (rect.minY - targetRect.minY) / targetRect.height,
                        width: rect.width / targetRect.width,
                        height: rect.height / targetRect.height
                    )
                    viewModel.reanalyzeSubjects(regionOfInterest: normROI)
                }
            }
            needsDisplay = true
            return
        }

        if isFreehandLassoDrawing {
            finishDraftFreehandLasso()
            return
        }

        if isPolyLassoDrawing {
            return
        }

        if isCommandPolylineDrawing {
            let rawEnd = docPoint(from: event)
            if let last = draftPolylinePoints.last {
                let endPt = event.modifierFlags.contains(.shift)
                    ? constrainedPoint(from: last, to: rawEnd, tool: .polyline, shift: true)
                    : rawEnd
                if hypot(endPt.x - last.x, endPt.y - last.y) > 8 {
                    draftPolylinePoints.append(endPt)
                    hoverDocPoint = endPt
                }
            }
            if !event.modifierFlags.contains(.command) {
                finishDraftPolyline()
            } else {
                needsDisplay = true
            }
            return
        }

        if activeCropEdge != nil {
            activeCropEdge = nil
            needsDisplay = true
            return
        }

        if activeExpandEdge != nil {
            activeExpandEdge = nil
            expandDragStartScreen = nil
            pushedUndoForExpandDrag = false
            needsDisplay = true
            return
        }

        defer {
            dragStart = nil
            dragCurrent = nil
            activeResizeHandle = nil
            activeAnchorIndex = nil
            activeBezierHandle = nil
            activeEndpointIndex = nil
            if isOptionDragDuplicate || CustomIconStore.shared.isCanvasDragHoveringDropZone {
                NSCursor.arrow.set()
            }
            CustomIconStore.shared.isCanvasDragHoveringDropZone = false
            isRotatingSelection = false
            isDraggingSelection = false
            isOptionDragDuplicate = false
            isCreatingLayer = false
            isMarqueeSelecting = false
            activeMarqueeToolHandle = nil
            initialMarqueeRect = nil
            needsDisplay = true
        }

        if isDraggingSelection && CustomIconStore.shared.isPointInDropZone(NSEvent.mouseLocation) {
            if pushedUndoForDrag {
                if isOptionDragDuplicate {
                    _ = viewModel.registerSelectedLayersAsCustomIcon()
                    viewModel.revertLastUndoSnapshot()
                } else {
                    viewModel.revertLastUndoSnapshot()
                    _ = viewModel.registerSelectedLayersAsCustomIcon()
                }
            } else {
                _ = viewModel.registerSelectedLayersAsCustomIcon()
            }
            return
        }

        guard let start = dragStart else { return }
        let rawEnd = docPoint(from: event)
        let end = isCreatingLayer
            ? constrainedPoint(from: start, to: rawEnd, tool: viewModel.selectedTool, shift: event.modifierFlags.contains(.shift))
            : rawEnd
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )

        if isMarqueeSelecting && rect.width > 4 && rect.height > 4 {
            let directHits = viewModel.document.layers.filter { $0.frame.intersects(rect) }.map(\.id)
            var expandedHits: Set<UUID> = []
            for id in directHits {
                expandedHits.formUnion(viewModel.expandedSelectionIDs(for: id))
            }
            viewModel.selectedLayerIDs = expandedHits
            return
        }

        if isCreatingLayer {
            let tool = viewModel.selectedTool
            if tool == .line || tool == .arrow {
                guard hypot(end.x - start.x, end.y - start.y) > 8 else { return }
                let shapeKind: ShapeKind = tool == .line ? .line : .arrow
                let props = viewModel.defaultShapeProperties(for: shapeKind)
                let bounds = rect.insetBy(dx: -12, dy: -12)
                let layer = CanvasLayer(frame: bounds, startPoint: start, endPoint: end, content: .shape(props))
                viewModel.addLayer(layer)
            } else if tool == .polyline {
                guard hypot(end.x - start.x, end.y - start.y) > 8 else { return }
                let props = viewModel.defaultShapeProperties(for: .polyline)
                let pts = [start, end]
                let frame = boundingRect(for: pts).insetBy(dx: -12, dy: -12)
                let layer = CanvasLayer(frame: frame, controlPoints: pts, content: .shape(props))
                viewModel.addLayer(layer)
            } else if tool == .curvedArrow {
                guard hypot(end.x - start.x, end.y - start.y) > 8 else { return }
                let props = viewModel.defaultShapeProperties(for: .curvedArrow)
                let pts = [start, end]
                let frame = boundingRect(for: pts).insetBy(dx: -16, dy: -16)
                let layer = CanvasLayer(frame: frame, controlPoints: pts, content: .shape(props))
                viewModel.addLayer(layer)
            } else if tool == .rectangle || tool == .ellipse {
                guard rect.width > 8 && rect.height > 8 else { return }
                let shapeKind: ShapeKind = tool == .rectangle ? .rectangle : .ellipse
                let props = viewModel.defaultShapeProperties(for: shapeKind)
                let layer = CanvasLayer(frame: rect, content: .shape(props))
                viewModel.addLayer(layer)
            } else if tool == .marquee {
                guard rect.width > 6 && rect.height > 6 else { return }
                viewModel.setMarqueeSelection(rect: rect, freehandPoints: nil)
            } else if tool == .mosaic {
                guard rect.width > 8 && rect.height > 8 else { return }
                let props = MosaicProperties(
                    mode: viewModel.activeMosaicMode,
                    intensity: viewModel.activeMosaicIntensity,
                    isEllipse: viewModel.activeMosaicSelectionMode == .ellipse,
                    cornerRadiusEnabled: viewModel.activeMosaicSelectionMode == .rectangle ? viewModel.activeMosaicCornerRadiusEnabled : false,
                    cornerRadius: viewModel.activeMosaicCornerRadius
                )
                let layer = CanvasLayer(frame: rect, content: .mosaic(props))
                viewModel.addLayer(layer)
            }
        }
    }

    private func duplicateSelectionForDrag() {
        let sourceIDs = Set(initialLayerFrames.keys)
        let sourceLayers = viewModel.document.layers.filter { sourceIDs.contains($0.id) }
        guard !sourceLayers.isEmpty else { return }

        var newSelectedIDs: Set<UUID> = []
        var newInitialFrames: [UUID: CGRect] = [:]
        var newInitialLines: [UUID: (CGPoint, CGPoint)] = [:]
        var newInitialControls: [UUID: [CGPoint]] = [:]
        var groupIDMap: [UUID: UUID] = [:]

        for layer in sourceLayers {
            let mappedGroupID: UUID? = layer.groupID.map { oldGID in
                if let existing = groupIDMap[oldGID] { return existing }
                let fresh = UUID()
                groupIDMap[oldGID] = fresh
                return fresh
            }
            let copy = CanvasLayer(
                groupID: mappedGroupID,
                frame: layer.frame,
                startPoint: layer.startPoint,
                endPoint: layer.endPoint,
                controlPoints: layer.controlPoints,
                handleOffsets: layer.handleOffsets,
                rotation: layer.rotation,
                opacity: layer.opacity,
                content: layer.content
            )
            viewModel.document.layers.append(copy)
            newSelectedIDs.insert(copy.id)
            newInitialFrames[copy.id] = copy.frame
            if let sp = copy.startPoint, let ep = copy.endPoint {
                newInitialLines[copy.id] = (sp, ep)
            }
            if let pts = copy.controlPoints {
                newInitialControls[copy.id] = pts
            }
        }

        initialLayerFrames = newInitialFrames
        initialLinePoints = newInitialLines
        initialControlPoints = newInitialControls
        viewModel.selectedLayerIDs = newSelectedIDs
    }

    private func placeStamp(at point: CGPoint) {
        let size: CGFloat = CGFloat(viewModel.settings.model.defaultStampSize)
        let frame = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
        let props = viewModel.defaultStampProperties()
        let layer = CanvasLayer(frame: frame, content: .stamp(props))
        viewModel.addLayer(layer)
        if props.kind == .circleNumber || props.kind == .squareNumber {
            viewModel.nextStampNumber += 1
        }
        needsDisplay = true
    }

    private func defaultCustomIconSize(for iconID: UUID, maxSide: CGFloat = 64) -> CGSize {
        guard let img = viewModel.iconStore.image(for: iconID),
              img.size.width > 0, img.size.height > 0 else {
            return CGSize(width: maxSide, height: maxSide)
        }
        let aspect = img.size.width / img.size.height
        if aspect >= 1 {
            return CGSize(width: maxSide, height: maxSide / aspect)
        } else {
            return CGSize(width: maxSide * aspect, height: maxSide)
        }
    }

    private func lockedAspectRatio(for layerID: UUID, fallbackFrame: CGRect) -> CGFloat? {
        guard let layer = viewModel.document.layers.first(where: { $0.id == layerID }) else {
            return nil
        }
        switch layer.content {
        case .stamp:
            return 1.0
        case .customIcon(let props):
            if let img = viewModel.iconStore.image(for: props.iconID),
               img.size.width > 0, img.size.height > 0 {
                return img.size.width / img.size.height
            }
            return fallbackFrame.width / max(fallbackFrame.height, 0.001)
        case .image(let img, _, _):
            if img.size.width > 0, img.size.height > 0 {
                return img.size.width / img.size.height
            }
            return fallbackFrame.width / max(fallbackFrame.height, 0.001)
        default:
            return nil
        }
    }

    private func placeCustomIcon(at point: CGPoint) {
        guard let iconID = viewModel.activeCustomIconID ?? viewModel.iconStore.items.first?.id else {
            viewModel.showStatus("먼저 사용자 아이콘(SVG/PNG)을 등록해 주세요.")
            return
        }
        let iconSize = defaultCustomIconSize(for: iconID, maxSide: 64)
        let frame = CGRect(
            x: point.x - iconSize.width / 2,
            y: point.y - iconSize.height / 2,
            width: iconSize.width,
            height: iconSize.height
        )
        let props = CustomIconProperties(
            iconID: iconID,
            tintEnabled: false,
            tintColor: .red,
            shadow: .none
        )
        let layer = CanvasLayer(frame: frame, content: .customIcon(props))
        viewModel.addLayer(layer)
        viewModel.selectedTool = .select
        window?.invalidateCursorRects(for: self)
        NSCursor.arrow.set()
        needsDisplay = true
    }

    private func placeText(at point: CGPoint) {
        let props = TextProperties.default
        let frame = CanvasRenderer.idealTextFrame(for: props, centeredAt: point)
        let layer = CanvasLayer(frame: frame, content: .text(props))
        viewModel.addLayer(layer)
        viewModel.selectedTool = .select
        needsDisplay = true
    }

    // MARK: - Context Menu (Arrange / Duplicate / Delete)

    @objc private func ctxCopyMarquee() {
        viewModel.copyActiveMarqueeToClipboard()
    }

    @objc private func ctxDuplicateMarquee() {
        viewModel.pasteActiveMarqueeAsLayer()
        needsDisplay = true
    }

    @objc private func ctxClearMarquee() {
        viewModel.clearMarqueeSelection()
        needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = docPoint(from: event)
        if viewModel.selectedTool == .marquee && viewModel.hasActiveMarqueeSelection {
            let isInsideMarquee: Bool
            if let pts = viewModel.activeMarqueeFreehandPoints, pts.count >= 3 {
                isInsideMarquee = pointInPolygon(pt, polygon: pts)
            } else if let r = viewModel.activeMarqueeRect {
                isInsideMarquee = r.contains(pt)
            } else {
                isInsideMarquee = false
            }
            if isInsideMarquee {
                let marqueeMenu = NSMenu()
                let copyItem = NSMenuItem(title: "복사하기", action: #selector(ctxCopyMarquee), keyEquivalent: "c")
                copyItem.keyEquivalentModifierMask = .command
                copyItem.target = self
                marqueeMenu.addItem(copyItem)

                let duplicateItem = NSMenuItem(title: "복제하기", action: #selector(ctxDuplicateMarquee), keyEquivalent: "j")
                duplicateItem.keyEquivalentModifierMask = .command
                duplicateItem.target = self
                marqueeMenu.addItem(duplicateItem)

                marqueeMenu.addItem(.separator())

                let clearItem = NSMenuItem(title: "영역 선택 해제", action: #selector(ctxClearMarquee), keyEquivalent: "\u{1b}")
                clearItem.keyEquivalentModifierMask = []
                clearItem.target = self
                marqueeMenu.addItem(clearItem)
                return marqueeMenu
            }
        }

        if let hit = hitTestLayer(at: pt) {
            if !viewModel.selectedLayerIDs.contains(hit.id) {
                viewModel.selectedLayerIDs = viewModel.expandedSelectionIDs(for: hit.id)
                needsDisplay = true
            }
        }

        let menu = NSMenu()
        contextMenuDocPoint = pt
        contextMenuAnchorIndex = nil

        if viewModel.selectedLayerIDs.isEmpty {
            if viewModel.canPaste {
                menu.addItem(withTitle: "여기에 붙여넣기", action: #selector(pasteAtContextMenuPoint), keyEquivalent: "v")
            }
            if !viewModel.document.layers.isEmpty {
                menu.addItem(withTitle: "모두 선택", action: #selector(selectAllItems), keyEquivalent: "a")
            }
            guard !menu.items.isEmpty else { return nil }
            menu.items.forEach { $0.target = self }
            return menu
        }

        if viewModel.selectedLayerIDs.count == 1,
           let layer = viewModel.primarySelectedLayer,
           case .mosaic = layer.content,
           let pts = layer.controlPoints, pts.count >= 3 {
            if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer), pts.count > 3 {
                contextMenuAnchorIndex = anchorIdx
                menu.addItem(withTitle: "앵커 삭제", action: #selector(deletePolygonAnchor), keyEquivalent: "")
            } else {
                menu.addItem(withTitle: "여기에 앵커 추가", action: #selector(addPolygonAnchor), keyEquivalent: "")
            }
            menu.addItem(.separator())
        }
        if viewModel.selectedLayerIDs.count == 1,
           let layer = viewModel.primarySelectedLayer,
           case .shape(let p) = layer.content,
           p.kind == .curvedArrow,
           let pts = layer.controlPoints {
            if let anchorIdx = hitTestAnchorIndex(at: pt, in: layer), pts.count > 2 {
                contextMenuAnchorIndex = anchorIdx
                menu.addItem(withTitle: "앵커 삭제", action: #selector(deleteCurvedAnchor), keyEquivalent: "")
            } else {
                menu.addItem(withTitle: "여기에 앵커 추가", action: #selector(addCurvedAnchor), keyEquivalent: "")
            }
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "복사", action: #selector(copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "잘라내기", action: #selector(cut(_:)), keyEquivalent: "x")
        if viewModel.canPaste {
            menu.addItem(withTitle: "붙여넣기", action: #selector(paste(_:)), keyEquivalent: "v")
        }
        menu.addItem(withTitle: "복제", action: #selector(duplicateItem), keyEquivalent: "d")
        if viewModel.canGroupSelection || viewModel.canUngroupSelection {
            menu.addItem(.separator())
            if viewModel.canGroupSelection {
                menu.addItem(withTitle: "그룹", action: #selector(groupSelectedItems), keyEquivalent: "g")
            }
            if viewModel.canUngroupSelection {
                let ungroupItem = menu.addItem(withTitle: "그룹 해제", action: #selector(ungroupSelectedItems), keyEquivalent: "g")
                ungroupItem.keyEquivalentModifierMask = [.command, .shift]
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "맨 앞으로 가져오기", action: #selector(bringToFront), keyEquivalent: "")
        menu.addItem(withTitle: "앞으로 가져오기", action: #selector(bringForward), keyEquivalent: "")
        menu.addItem(withTitle: "뒤로 보내기", action: #selector(sendBackward), keyEquivalent: "")
        menu.addItem(withTitle: "맨 뒤로 보내기", action: #selector(sendToBack), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "선택한 개체 PNG로 저장...", action: #selector(saveSelectedAsPNG), keyEquivalent: "")
        menu.addItem(withTitle: "사용자 아이콘으로 등록", action: #selector(registerSelectedAsCustomIcon), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "삭제", action: #selector(deleteItem), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        return menu
    }

    private func distanceToPolyline(pt: CGPoint, points: [CGPoint]) -> CGFloat {
        guard points.count >= 2 else { return .greatestFiniteMagnitude }
        var best: CGFloat = .greatestFiniteMagnitude
        for i in 0..<(points.count - 1) {
            best = min(best, distanceToSegment(pt: pt, a: points[i], b: points[i + 1]))
        }
        return best
    }

    private func finishDraftPolyline() {
        if draftPolylinePoints.count == 1,
           let first = draftPolylinePoints.first,
           let hover = hoverDocPoint,
           hypot(hover.x - first.x, hover.y - first.y) > 8 {
            draftPolylinePoints.append(hover)
        }
        if draftPolylinePoints.count >= 2 {
            let props = viewModel.defaultShapeProperties(for: .polyline)
            let frame = boundingRect(for: draftPolylinePoints).insetBy(dx: -12, dy: -12)
            let layer = CanvasLayer(frame: frame, controlPoints: draftPolylinePoints, content: .shape(props))
            viewModel.addLayer(layer)
        }
        draftPolylinePoints.removeAll()
        hoverDocPoint = nil
        isCommandPolylineDrawing = false
        needsDisplay = true
    }

    private func finishCurvedArrow() {
        guard draftCurvedPoints.count >= 2 else {
            draftCurvedPoints.removeAll()
            hoverDocPoint = nil
            needsDisplay = true
            return
        }
        let props = viewModel.defaultShapeProperties(for: .curvedArrow)
        let frame = boundingRect(for: draftCurvedPoints).insetBy(dx: -16, dy: -16)
        let layer = CanvasLayer(frame: frame, controlPoints: draftCurvedPoints, content: .shape(props))
        viewModel.addLayer(layer)
        draftCurvedPoints.removeAll()
        hoverDocPoint = nil
        needsDisplay = true
    }

    @objc private func addCurvedAnchor() {
        guard let id = viewModel.selectedLayerIDs.first,
              let pt = contextMenuDocPoint else { return }
        viewModel.pushUndoSnapshot()
        viewModel.updateLayer(id: id) { layer in
            guard var pts = layer.controlPoints, pts.count >= 2 else { return }
            let hit = closestCurveSegment(to: pt, controlPoints: pts, handles: layer.handleOffsets)
            let insertIdx = min(pts.count - 1, max(1, hit.segmentIndex + 1))
            pts.insert(pt, at: insertIdx)
            var handles = layer.handleOffsets ?? Array(repeating: .auto, count: pts.count - 1)
            while handles.count < pts.count - 1 { handles.append(.auto) }
            handles.insert(.auto, at: insertIdx)
            layer.controlPoints = pts
            layer.handleOffsets = handles
            selectedAnchorIndex = insertIdx
            layer.frame = boundingRect(for: pts).insetBy(dx: -16, dy: -16)
        }
        needsDisplay = true
    }

    private func closestCurveSegment(to pt: CGPoint, controlPoints pts: [CGPoint], handles: [BezierHandleOffset]? = nil) -> (segmentIndex: Int, distance: CGFloat) {
        var bestSeg = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        let samplesPerSeg = 16

        for i in 0..<(pts.count - 1) {
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let (cp1, cp2) = CanvasRenderer.segmentControlPoints(points: pts, handles: handles, segmentIndex: i)

            var prev = p1
            for step in 1...samplesPerSeg {
                let t = CGFloat(step) / CGFloat(samplesPerSeg)
                let mt = 1 - t
                let x = mt*mt*mt*p1.x + 3*mt*mt*t*cp1.x + 3*mt*t*t*cp2.x + t*t*t*p2.x
                let y = mt*mt*mt*p1.y + 3*mt*mt*t*cp1.y + 3*mt*t*t*cp2.y + t*t*t*p2.y
                let curr = CGPoint(x: x, y: y)
                let d = distanceToSegment(pt: pt, a: prev, b: curr)
                if d < bestDist {
                    bestDist = d
                    bestSeg = i
                }
                prev = curr
            }
        }
        return (bestSeg, bestDist)
    }

    @objc private func deleteCurvedAnchor() {
        guard let id = viewModel.selectedLayerIDs.first,
              let idx = contextMenuAnchorIndex else { return }
        viewModel.pushUndoSnapshot()
        viewModel.updateLayer(id: id) { layer in
            guard var pts = layer.controlPoints, pts.count > 2, idx < pts.count else { return }
            pts.remove(at: idx)
            if var handles = layer.handleOffsets, idx < handles.count {
                handles.remove(at: idx)
                layer.handleOffsets = handles
            }
            selectedAnchorIndex = nil
            layer.controlPoints = pts
            layer.frame = boundingRect(for: pts).insetBy(dx: -16, dy: -16)
        }
        needsDisplay = true
    }

    func cancelDraftLasso() {
        let hadDraft = isFreehandLassoDrawing || isPolyLassoDrawing || !draftFreehandLassoPoints.isEmpty || !draftPolyLassoPoints.isEmpty
        isFreehandLassoDrawing = false
        isPolyLassoDrawing = false
        draftFreehandLassoPoints.removeAll()
        draftPolyLassoPoints.removeAll()
        if hadDraft {
            hoverDocPoint = nil
            needsDisplay = true
        }
    }

    private func finishDraftFreehandLasso() {
        let raw = draftFreehandLassoPoints
        draftFreehandLassoPoints.removeAll()
        isFreehandLassoDrawing = false
        guard raw.count >= 3 else {
            needsDisplay = true
            return
        }
        let rawBounds = boundingRect(for: raw)
        guard rawBounds.width >= 6, rawBounds.height >= 6 else {
            needsDisplay = true
            return
        }
        let simplified = simplifyClosedLassoPolygon(raw)
        guard simplified.count >= 3 else {
            needsDisplay = true
            return
        }
        if viewModel.selectedTool == .marquee {
            viewModel.setMarqueeSelection(rect: nil, freehandPoints: simplified)
            needsDisplay = true
            return
        }
        let props = MosaicProperties(
            mode: viewModel.activeMosaicMode,
            intensity: viewModel.activeMosaicIntensity,
            isEllipse: false
        )
        let frame = boundingRect(for: simplified)
        let layer = CanvasLayer(frame: frame, controlPoints: simplified, content: .mosaic(props))
        viewModel.addLayer(layer)
        needsDisplay = true
    }

    private func finishDraftPolyLasso() {
        let pts = draftPolyLassoPoints
        draftPolyLassoPoints.removeAll()
        isPolyLassoDrawing = false
        hoverDocPoint = nil
        guard pts.count >= 3 else {
            needsDisplay = true
            return
        }
        let frame = boundingRect(for: pts)
        guard frame.width >= 4, frame.height >= 4 else {
            needsDisplay = true
            return
        }
        let props = MosaicProperties(
            mode: viewModel.activeMosaicMode,
            intensity: viewModel.activeMosaicIntensity,
            isEllipse: false
        )
        let layer = CanvasLayer(frame: frame, controlPoints: pts, content: .mosaic(props))
        viewModel.addLayer(layer)
        needsDisplay = true
    }

    @objc private func addPolygonAnchor() {
        guard let id = viewModel.selectedLayerIDs.first,
              let pt = contextMenuDocPoint else { return }
        viewModel.pushUndoSnapshot()
        viewModel.updateLayer(id: id) { layer in
            guard var pts = layer.controlPoints, pts.count >= 3 else { return }
            let hit = closestClosedPolygonEdge(to: pt, points: pts)
            let insertIdx = hit.edgeIndex + 1
            pts.insert(pt, at: insertIdx)
            layer.controlPoints = pts
            selectedAnchorIndex = insertIdx
            layer.frame = boundingRect(for: pts)
        }
        needsDisplay = true
    }

    @objc private func deletePolygonAnchor() {
        guard let id = viewModel.selectedLayerIDs.first,
              let idx = contextMenuAnchorIndex else { return }
        viewModel.pushUndoSnapshot()
        viewModel.updateLayer(id: id) { layer in
            guard var pts = layer.controlPoints, pts.count > 3, idx < pts.count else { return }
            pts.remove(at: idx)
            selectedAnchorIndex = nil
            layer.controlPoints = pts
            layer.frame = boundingRect(for: pts)
        }
        needsDisplay = true
    }

    private func pointInPolygon(_ pt: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            if ((pi.y > pt.y) != (pj.y > pt.y)) &&
               (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / (pj.y - pi.y) + pi.x) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private func distanceToClosedPolygon(pt: CGPoint, points: [CGPoint]) -> CGFloat {
        return closestClosedPolygonEdge(to: pt, points: points).distance
    }

    private func closestClosedPolygonEdge(to pt: CGPoint, points: [CGPoint]) -> (edgeIndex: Int, distance: CGFloat) {
        guard points.count >= 2 else { return (0, .greatestFiniteMagnitude) }
        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for i in 0..<points.count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            let d = distanceToSegment(pt: pt, a: a, b: b)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        return (bestIdx, bestDist)
    }

    private func simplifyClosedLassoPolygon(_ rawPoints: [CGPoint]) -> [CGPoint] {
        var deduped: [CGPoint] = []
        for p in rawPoints {
            if let last = deduped.last {
                if hypot(p.x - last.x, p.y - last.y) >= 2.0 {
                    deduped.append(p)
                }
            } else {
                deduped.append(p)
            }
        }
        if deduped.count >= 2,
           let first = deduped.first,
           let last = deduped.last,
           hypot(first.x - last.x, first.y - last.y) < 2.0 {
            deduped.removeLast()
        }
        guard deduped.count >= 3 else { return deduped }

        let bounds = boundingRect(for: deduped)
        let diag = hypot(bounds.width, bounds.height)
        var epsilon = max(3.5, min(14.0, diag * 0.018))

        func runClosedRDP(_ pts: [CGPoint], eps: CGFloat) -> [CGPoint] {
            var farIdx = 0
            var maxDist: CGFloat = -1
            let p0 = pts[0]
            for i in 1..<pts.count {
                let d = hypot(pts[i].x - p0.x, pts[i].y - p0.y)
                if d > maxDist {
                    maxDist = d
                    farIdx = i
                }
            }
            guard farIdx > 0 else { return pts }
            let chain1 = Array(pts[0...farIdx])
            let chain2 = Array(pts[farIdx...]) + [pts[0]]
            let s1 = rdpSimplify(chain1, epsilon: eps)
            let s2 = rdpSimplify(chain2, epsilon: eps)
            return Array(s1.dropLast()) + Array(s2.dropLast())
        }

        var result = runClosedRDP(deduped, eps: epsilon)
        // If too few points, tighten epsilon
        if result.count < 3 {
            result = runClosedRDP(deduped, eps: max(1.0, epsilon * 0.35))
        }
        // If still very dense (> 36 anchors), gently relax epsilon for easier anchor editing
        var attempts = 0
        while result.count > 36 && attempts < 5 {
            epsilon *= 1.4
            let next = runClosedRDP(deduped, eps: epsilon)
            if next.count >= 3 {
                result = next
            } else {
                break
            }
            attempts += 1
        }
        return result.count >= 3 ? result : deduped
    }

    private func rdpSimplify(_ pts: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard pts.count >= 3 else { return pts }
        let start = pts[0]
        let end = pts[pts.count - 1]
        var maxDist: CGFloat = 0
        var maxIdx = 0
        for i in 1..<(pts.count - 1) {
            let d = distanceToSegment(pt: pts[i], a: start, b: end)
            if d > maxDist {
                maxDist = d
                maxIdx = i
            }
        }
        if maxDist > epsilon {
            let left = rdpSimplify(Array(pts[0...maxIdx]), epsilon: epsilon)
            let right = rdpSimplify(Array(pts[maxIdx...]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [start, end]
        }
    }

    private func distanceToSegment(pt: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let abx = b.x - a.x, aby = b.y - a.y
        let abLen2 = abx * abx + aby * aby
        guard abLen2 > 0 else { return hypot(pt.x - a.x, pt.y - a.y) }
        let t = max(0, min(1, ((pt.x - a.x) * abx + (pt.y - a.y) * aby) / abLen2))
        let proj = CGPoint(x: a.x + t * abx, y: a.y + t * aby)
        return hypot(pt.x - proj.x, pt.y - proj.y)
    }

    @objc private func bringToFront() { viewModel.arrangeSelected(.bringToFront); needsDisplay = true }
    @objc private func bringForward() { viewModel.arrangeSelected(.bringForward); needsDisplay = true }
    @objc private func sendBackward() { viewModel.arrangeSelected(.sendBackward); needsDisplay = true }
    @objc private func sendToBack() { viewModel.arrangeSelected(.sendToBack); needsDisplay = true }
    @objc private func duplicateItem() { viewModel.duplicateSelectedLayers(); needsDisplay = true }
    @objc private func groupSelectedItems() { viewModel.groupSelectedLayers(); needsDisplay = true }
    @objc private func ungroupSelectedItems() { viewModel.ungroupSelectedLayers(); needsDisplay = true }
    @objc private func saveSelectedAsPNG() { viewModel.saveSelectedLayersAsPNG() }
    @objc private func registerSelectedAsCustomIcon() { _ = viewModel.registerSelectedLayersAsCustomIcon() }
    @objc private func deleteItem() { viewModel.deleteSelectedLayers(); needsDisplay = true }
    @objc private func selectAllItems() { viewModel.selectAllLayers(); needsDisplay = true }
    @objc private func pasteAtContextMenuPoint() { viewModel.pasteAction(at: contextMenuDocPoint); needsDisplay = true }

    // Standard AppKit Edit responder actions
    @objc func copy(_ sender: Any?) {
        viewModel.copyAction()
        needsDisplay = true
    }

    @objc func cut(_ sender: Any?) {
        viewModel.cutSelectedLayers()
        needsDisplay = true
    }

    @objc func paste(_ sender: Any?) {
        viewModel.pasteAction()
        needsDisplay = true
    }

    @objc override func selectAll(_ sender: Any?) {
        viewModel.selectAllLayers()
        needsDisplay = true
    }

    // MARK: - Keyboard Nudge & Delete

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                let factor: CGFloat = delta > 0 ? 1.1 : 0.9
                viewModel.zoom = min(4.0, max(0.2, viewModel.zoom * factor))
            }
            return
        }
        super.scrollWheel(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Never hijack standard shortcuts while user is typing in an Inspector text field
        if window?.firstResponder is NSTextView {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let keyCode = event.keyCode

        if flags == .command {
            if key == "c" || keyCode == 8 {
                viewModel.copyAction()
                return true
            } else if key == "v" || keyCode == 9 {
                viewModel.pasteAction()
                needsDisplay = true
                return true
            } else if key == "x" || keyCode == 7 {
                viewModel.cutSelectedLayers()
                needsDisplay = true
                return true
            } else if key == "d" || keyCode == 2 {
                viewModel.duplicateSelectedLayers()
                needsDisplay = true
                return true
            } else if key == "a" || keyCode == 0 {
                viewModel.selectAllLayers()
                needsDisplay = true
                return true
            } else if key == "z" || keyCode == 6 {
                viewModel.undo()
                needsDisplay = true
                return true
            } else if key == "o" || keyCode == 31 {
                viewModel.importImageLayer()
                needsDisplay = true
                return true
            } else if key == "g" || keyCode == 5 {
                if viewModel.canGroupSelection {
                    viewModel.groupSelectedLayers()
                    needsDisplay = true
                    return true
                }
            }
        } else if flags == [.command, .shift] {
            if key == "z" || keyCode == 6 {
                viewModel.redo()
                needsDisplay = true
                return true
            } else if key == "g" || keyCode == 5 {
                if viewModel.canUngroupSelection {
                    viewModel.ungroupSelectedLayers()
                    needsDisplay = true
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if viewModel.selectedTool == .mosaic && isPolyLassoDrawing {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                finishDraftPolyLasso()
                return
            } else if event.keyCode == 53 { // ESC
                cancelDraftLasso()
                return
            } else if event.keyCode == 51 || event.keyCode == 117 { // Delete / Backspace
                if draftPolyLassoPoints.count > 1 {
                    draftPolyLassoPoints.removeLast()
                    needsDisplay = true
                } else {
                    cancelDraftLasso()
                }
                return
            }
        }
        if (viewModel.selectedTool == .mosaic || viewModel.selectedTool == .marquee) && isFreehandLassoDrawing && event.keyCode == 53 {
            cancelDraftLasso()
            return
        }
        if viewModel.selectedTool == .marquee && viewModel.hasActiveMarqueeSelection {
            if event.keyCode == 53 {
                viewModel.clearMarqueeSelection()
                needsDisplay = true
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == .command && (event.charactersIgnoringModifiers?.lowercased() == "j" || event.keyCode == 38) {
                viewModel.pasteActiveMarqueeAsLayer()
                needsDisplay = true
                return
            }
        }
        if viewModel.selectedTool == .polyline && !draftPolylinePoints.isEmpty {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                finishDraftPolyline()
                return
            } else if event.keyCode == 53 { // ESC
                draftPolylinePoints.removeAll()
                hoverDocPoint = nil
                isCommandPolylineDrawing = false
                needsDisplay = true
                return
            }
        }
        if viewModel.selectedTool == .curvedArrow {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                finishCurvedArrow()
                return
            } else if event.keyCode == 53 { // ESC
                draftCurvedPoints.removeAll()
                hoverDocPoint = nil
                viewModel.selectedTool = .select
                needsDisplay = true
                return
            }
        }
        if viewModel.selectedTool == .crop {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                viewModel.applyCrop()
                return
            } else if event.keyCode == 53 { // ESC
                viewModel.cancelCrop()
                return
            }
        }
        if viewModel.selectedTool == .expand {
            if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 53 { // Return / Enter / ESC
                viewModel.finishExpand()
                return
            }
        }
        if viewModel.selectedTool == .removeBackground {
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                viewModel.applySubjectBackgroundRemoval()
                return
            } else if event.keyCode == 53 { // ESC
                if viewModel.subjectEditMode != .select {
                    viewModel.subjectEditMode = .select
                    needsDisplay = true
                } else {
                    viewModel.cancelSubjectSegmentation(returnToSelect: true)
                }
                return
            } else if event.keyCode == 51 || event.keyCode == 117 { // Delete: undo last brush stroke
                if !viewModel.subjectBrushStrokes.isEmpty {
                    viewModel.undoLastSubjectBrushStroke()
                    needsDisplay = true
                    return
                }
            } else if let chars = event.charactersIgnoringModifiers {
                if chars == "[" {
                    viewModel.subjectBrushSize = max(5, viewModel.subjectBrushSize - 6)
                    needsDisplay = true
                    return
                } else if chars == "]" {
                    viewModel.subjectBrushSize = min(140, viewModel.subjectBrushSize + 6)
                    needsDisplay = true
                    return
                }
            }
        }
        if event.keyCode == 49 { // Space
            if !isSpacePressed {
                isSpacePressed = true
                if !pushedOpenHandCursor {
                    NSCursor.openHand.push()
                    pushedOpenHandCursor = true
                }
            }
            return
        }
        if let chars = event.charactersIgnoringModifiers {
            if chars == "-" {
                viewModel.zoom = max(0.1, viewModel.zoom - 0.15)
                return
            } else if chars == "=" || chars == "+" {
                viewModel.zoom = min(4.0, viewModel.zoom + 0.15)
                return
            }
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: // Delete / Forward Delete
            viewModel.deleteSelectedLayers()
        case 123: nudge(dx: -step, dy: 0)
        case 124: nudge(dx: step, dy: 0)
        case 125: nudge(dx: 0, dy: step)
        case 126: nudge(dx: 0, dy: -step)
        default:
            super.keyDown(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if isPolyLassoDrawing, let last = draftPolyLassoPoints.last, let winPt = window?.mouseLocationOutsideOfEventStream {
            let p = convert(winPt, from: nil)
            let rawPt = CGPoint(x: p.x / zoom, y: p.y / zoom)
            hoverDocPoint = event.modifierFlags.contains(.shift)
                ? constrainedPoint(from: last, to: rawPt, tool: .polyline, shift: true)
                : rawPt
            needsDisplay = true
        }
        if !draftPolylinePoints.isEmpty {
            if !event.modifierFlags.contains(.command) {
                finishDraftPolyline()
            } else if let last = draftPolylinePoints.last, let winPt = window?.mouseLocationOutsideOfEventStream {
                let p = convert(winPt, from: nil)
                let rawPt = CGPoint(x: p.x / zoom, y: p.y / zoom)
                hoverDocPoint = event.modifierFlags.contains(.shift)
                    ? constrainedPoint(from: last, to: rawPt, tool: .polyline, shift: true)
                    : rawPt
                needsDisplay = true
            }
        }
        super.flagsChanged(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 && isSpacePressed { // Space
            isSpacePressed = false
            if !isPanning && pushedOpenHandCursor {
                NSCursor.pop()
                pushedOpenHandCursor = false
            }
            window?.invalidateCursorRects(for: self)
            syncToolCursorIfHovered()
            return
        }
        super.keyUp(with: event)
    }

    private func nudge(dx: CGFloat, dy: CGFloat) {
        guard !viewModel.selectedLayerIDs.isEmpty else { return }
        viewModel.pushUndoSnapshot()
        for id in viewModel.selectedLayerIDs {
            viewModel.updateLayer(id: id) { layer in
                layer.frame = layer.frame.offsetBy(dx: dx, dy: dy)
                if let sp = layer.startPoint { layer.startPoint = CGPoint(x: sp.x + dx, y: sp.y + dy) }
                if let ep = layer.endPoint { layer.endPoint = CGPoint(x: ep.x + dx, y: ep.y + dy) }
                if let pts = layer.controlPoints { layer.controlPoints = pts.map { CGPoint(x: $0.x + dx, y: $0.y + dy) } }
            }
        }
        needsDisplay = true
    }
}

/// Custom NSClipView that keeps the document view centered both horizontally and vertically
/// and draws the selected background (white or dark transparency checkerboard) across the entire viewport.
private final class CenteredClipView: NSClipView {
    var backgroundMode: CanvasBackgroundMode = .white {
        didSet {
            backgroundColor = backgroundMode == .white ? .white : NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1.0)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect)
            return
        }
        switch backgroundMode {
        case .white:
            cg.setFillColor(NSColor.white.cgColor)
            cg.fill(dirtyRect)
        case .darkTransparent:
            let cell: CGFloat = 12
            let darkA = NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1.0).cgColor
            let darkB = NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 1.0).cgColor
            cg.setFillColor(darkA)
            cg.fill(dirtyRect)
            cg.setFillColor(darkB)
            let startCol = Int(floor(dirtyRect.minX / cell))
            let endCol = Int(ceil(dirtyRect.maxX / cell))
            let startRow = Int(floor(dirtyRect.minY / cell))
            let endRow = Int(ceil(dirtyRect.maxY / cell))
            for r in startRow...endRow {
                for c in startCol...endCol where (r + c) & 1 == 1 {
                    cg.fill(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
                }
            }
        }
    }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let docView = documentView else { return rect }
        let docFrame = docView.frame

        if docFrame.width < rect.width {
            rect.origin.x = (docFrame.width - rect.width) / 2.0
        }
        if docFrame.height < rect.height {
            rect.origin.y = (docFrame.height - rect.height) / 2.0
        }
        return rect
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self, let docView = documentView {
            return docView
        }
        return hit
    }
}

/// Floating Photoshop-style contextual bar shown above a selected curved arrow.
private struct CurvedArrowFloatingBar: View {
    @ObservedObject var viewModel: EditorViewModel

    var body: some View {
        HStack(spacing: 4) {
            modeButton(mode: .move, tooltip: "앵커 선택/이동") {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 14, weight: .semibold))
            }
            modeButton(mode: .addAnchor, tooltip: "앵커 추가") {
                AnchorBadgeIcon(isAdd: true)
                    .frame(width: 22, height: 20)
            }
            modeButton(mode: .deleteAnchor, tooltip: "앵커 삭제") {
                AnchorBadgeIcon(isAdd: false)
                    .frame(width: 22, height: 20)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.95))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .cornerRadius(8)
        .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
        .fixedSize()
        .preferredColorScheme(.dark)
    }

    private func modeButton<Content: View>(
        mode: CurvedArrowEditMode,
        tooltip: String,
        @ViewBuilder icon: () -> Content
    ) -> some View {
        Button {
            viewModel.selectedTool = .select
            viewModel.curvedArrowEditMode = mode
        } label: {
            icon()
                .frame(width: 32, height: 28)
                .background(viewModel.curvedArrowEditMode == mode ? Color.accentColor.opacity(0.35) : Color.clear)
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }
}

/// Square anchor node with a crisp '+' or '-' badge at the bottom-right corner.
private struct AnchorBadgeIcon: View {
    let isAdd: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Line segment passing through the square anchor
            Rectangle()
                .fill(Color.primary.opacity(0.75))
                .frame(width: 18, height: 1.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: 1, y: 6)

            // Square anchor point
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color(nsColor: .windowBackgroundColor))
                .frame(width: 8, height: 8)
                .overlay(
                    RoundedRectangle(cornerRadius: 1.5)
                        .stroke(Color.primary, lineWidth: 1.6)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: 5.5, y: 2.5)

            // Crisp '+' or '-' badge at bottom-right
            Image(systemName: isAdd ? "plus.circle.fill" : "minus.circle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(isAdd ? .green : .red)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(0.5))
                .offset(x: 2, y: 1)
        }
    }
}
