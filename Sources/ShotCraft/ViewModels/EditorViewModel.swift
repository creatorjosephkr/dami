import AppKit
import Combine
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

enum CurvedArrowEditMode: String, CaseIterable, Identifiable {
    case move
    case addAnchor
    case deleteAnchor

    var id: String { rawValue }
}

enum CaptureDelayOption: Int, Codable, CaseIterable, Identifiable {
    case none = 0
    case threeSeconds = 3
    case fiveSeconds = 5

    var id: Int { rawValue }

    var shortLabel: String {
        switch self {
        case .none: return "타이머"
        case .threeSeconds: return "3초"
        case .fiveSeconds: return "5초"
        }
    }

    var menuTitle: String {
        switch self {
        case .none: return "지연 없음"
        case .threeSeconds: return "3초 후 캡처"
        case .fiveSeconds: return "5초 후 캡처"
        }
    }
}

struct ActiveCanvasCaptureContext {
    let windowNumber: Int
    let canvasScreenRectCG: CGRect
    let effectiveZoom: CGFloat
}

@MainActor
final class EditorViewModel: ObservableObject {
    @Published var document: CanvasDocument = .empty() {
        didSet {
            if !isSuppressingDirtyTracking {
                hasUnsavedProjectChanges = hasContent
            }
        }
    }
    @Published private(set) var hasUnsavedProjectChanges: Bool = false
    private var isSuppressingDirtyTracking: Bool = false
    @Published var isEditorWindowVisible: Bool = false
    @Published var selectedTool: ToolKind = .select
    @Published var curvedArrowEditMode: CurvedArrowEditMode = .move
    @Published var selectedLayerIDs: Set<UUID> = []
    @Published var zoom: CGFloat = 1.0
    @Published var centerCanvasTrigger: Int = 0
    @Published var statusMessage: String = ""
    @Published var currentProjectURL: URL? {
        didSet { onProjectURLChanged?(currentProjectURL) }
    }

    // Active tool defaults
    @Published var activeStampKind: StampKind = .circleNumber
    @Published var nextStampNumber: Int = 1
    @Published var activeStampBackgroundEnabled: Bool = true
    @Published var activeStampColor: CodableColor = .red
    @Published var activeStampTextColor: CodableColor = StampProperties.default.textColor
    @Published var activeStampShadow: ShadowStyle = StampProperties.default.shadow
    @Published var activeArrowStampStyle: ArrowStampStyle = .classic

    func defaultStampProperties(for kind: StampKind? = nil) -> StampProperties {
        var props = StampProperties.default
        props.kind = kind ?? activeStampKind
        props.number = nextStampNumber
        props.backgroundEnabled = activeStampBackgroundEnabled
        props.color = activeStampColor
        props.textColor = activeStampTextColor
        props.shadow = activeStampShadow
        props.arrowStyle = activeArrowStampStyle
        return props
    }
    @Published var activeCustomIconID: UUID?
    @Published var activeShapeStrokeEnabled: Bool = true
    @Published var activeShapeColor: CodableColor = .red
    @Published var activeShapeWidth: Double = 4
    @Published var activeShapeFillEnabled: Bool = false
    @Published var activeShapeFillColor: CodableColor = .red
    @Published var activeShapeFillOpacity: Double = 0.2
    @Published var activeShapeCornerRadius: Double = 8
    @Published var activeShapeIsDashed: Bool = false
    @Published var activeShapeShadow: ShadowStyle = .none
    @Published var activeShapeArrowStartStyles: [ShapeKind: ArrowStartStyle] = [:]
    @Published var activeShapeArrowEndStyles: [ShapeKind: ArrowEndStyle] = [:]

    func defaultShapeProperties(for kind: ShapeKind) -> ShapeProperties {
        var props = ShapeProperties.default(kind: kind)
        props.strokeEnabled = (kind == .rectangle || kind == .ellipse) ? activeShapeStrokeEnabled : true
        props.strokeColor = activeShapeColor
        props.strokeWidth = activeShapeWidth
        props.isDashed = activeShapeIsDashed
        props.shadow = activeShapeShadow
        props.fillEnabled = activeShapeFillEnabled
        if (kind == .rectangle || kind == .ellipse) && !props.strokeEnabled && !props.fillEnabled {
            props.fillEnabled = true
        }
        props.fillColor = activeShapeFillColor
        props.fillOpacity = activeShapeFillOpacity
        props.cornerRadius = activeShapeCornerRadius
        if let startStyle = activeShapeArrowStartStyles[kind] {
            props.arrowStartStyle = startStyle
        }
        if let endStyle = activeShapeArrowEndStyles[kind] {
            props.arrowEndStyle = endStyle
        }
        return props
    }

    func recordShapeDefaults(from props: ShapeProperties) {
        activeShapeColor = props.strokeColor
        activeShapeWidth = props.strokeWidth
        activeShapeIsDashed = props.isDashed
        activeShapeShadow = props.shadow
        if props.kind == .rectangle || props.kind == .ellipse {
            activeShapeStrokeEnabled = props.strokeEnabled
            activeShapeFillEnabled = props.fillEnabled
            activeShapeFillColor = props.fillColor
            activeShapeFillOpacity = props.fillOpacity
        }
        if props.kind == .rectangle {
            activeShapeCornerRadius = props.cornerRadius
        }
        if props.kind == .line || props.kind == .polyline || props.kind == .arrow || props.kind == .curvedArrow {
            activeShapeArrowStartStyles[props.kind] = props.arrowStartStyle
            activeShapeArrowEndStyles[props.kind] = props.arrowEndStyle
        }
    }
    @Published var activeMosaicMode: MosaicMode = .pixelate
    @Published var activeMosaicIntensity: Double = 10
    @Published var activeMosaicSelectionMode: MosaicSelectionMode = .rectangle
    @Published var activeMosaicCornerRadiusEnabled: Bool = false
    @Published var activeMosaicCornerRadius: Double = 16
    @Published var activeMarqueeMode: MarqueeSelectionMode = .rectangle
    @Published var activeMarqueeCornerRadiusEnabled: Bool = false
    @Published var activeMarqueeCornerRadius: Double = 16
    @Published var activeMarqueeRect: CGRect? = nil
    @Published var activeMarqueeFreehandPoints: [CGPoint]? = nil

    var hasActiveMarqueeSelection: Bool {
        if let r = activeMarqueeRect, r.width >= 4, r.height >= 4 { return true }
        if let pts = activeMarqueeFreehandPoints, pts.count >= 3 { return true }
        return false
    }

    // Crop state (insets in logical content points from each edge)
    @Published var croppingLayerID: UUID?
    @Published var cropTop: CGFloat = 0
    @Published var cropBottom: CGFloat = 0
    @Published var cropLeft: CGFloat = 0
    @Published var cropRight: CGFloat = 0

    var cropTargetRect: CGRect {
        if let id = croppingLayerID,
           let layer = document.layers.first(where: { $0.id == id }) {
            return layer.frame
        }
        return document.baseContentRect
    }

    var isCroppingLayer: Bool {
        if let id = croppingLayerID,
           document.layers.contains(where: { $0.id == id }) {
            return true
        }
        return false
    }

    // Subject segmentation & background removal state
    @Published var subjectTargetLayerID: UUID?
    @Published var subjectResult: SubjectSegmentationResult?
    @Published var selectedSubjectInstances: Set<Int> = []
    @Published var hoveredSubjectInstance: Int?
    @Published var isAnalyzingSubjects: Bool = false
    @Published var subjectErrorMessage: String?
    @Published var subjectTrimAfterRemoval: Bool = false
    @Published var subjectEditMode: SubjectEditMode = .select
    @Published var subjectRefinement: SubjectMaskRefinement = .default
    @Published var subjectBrushSize: Double = 28
    @Published var subjectBrushStrokes: [SubjectBrushStroke] = []
    @Published var subjectShowCutoutPreview: Bool = false
    @Published private(set) var subjectOverlayImage: CGImage?
    @Published private(set) var subjectLivePreviewImage: CGImage?
    private var subjectAnalysisTask: Task<Void, Never>?

    var subjectTargetRect: CGRect {
        if let id = subjectTargetLayerID,
           let layer = document.layers.first(where: { $0.id == id }) {
            return layer.frame
        }
        return document.baseContentRect
    }

    var isSegmentingLayer: Bool {
        if let id = subjectTargetLayerID,
           let layer = document.layers.first(where: { $0.id == id }),
           case .image = layer.content {
            return true
        }
        return false
    }

    var canAnalyzeSubjects: Bool {
        if let layer = primarySelectedLayer, case .image = layer.content {
            return true
        }
        return document.baseImage != nil
    }

    // Display picker state
    @Published var showDisplayPicker: Bool = false
    @Published var showResizeSheet: Bool = false
    @Published var showNewCanvasSheet: Bool = false
    @Published var availableDisplays: [SCDisplay] = []
    @Published var isAppendingCapture: Bool = false
    private var pendingDisplaySnapshots: [(display: SCDisplay, image: NSImage)] = []

    // Delayed capture timer state
    @Published var captureDelay: CaptureDelayOption = .none
    @Published var countdownRemaining: Int? = nil
    private var countdownTask: Task<Void, Never>?
    private var countdownOverlay: CaptureCountdownOverlayController?

    // Clipboard image availability
    @Published private(set) var hasClipboardImage: Bool = false
    private var lastPasteboardChangeCount: Int = -1
    private var pasteboardMonitorTimer: Timer?

    // Undo / Redo stacks
    private var undoStack: [CanvasDocument] = []
    private var redoStack: [CanvasDocument] = []
    private var copiedLayers: [CanvasLayer] = []
    private var copiedLayersPasteboardChangeCount: Int?
    private let maxUndoCount = 40

    var canPasteLayers: Bool {
        guard !copiedLayers.isEmpty else { return false }
        if let count = copiedLayersPasteboardChangeCount {
            return NSPasteboard.general.changeCount == count
        }
        return true
    }

    var canPaste: Bool {
        canPasteLayers || NSImage(pasteboard: NSPasteboard.general) != nil
    }

    private var overlayCoordinator: CaptureOverlayCoordinator?
    private var activeCaptureTask: Task<Void, Never>?
    private var isModalConfirmationActive: Bool = false
    private var didHideEditorForCapture: Bool = false
    let settings = AppSettings.shared
    let iconStore = CustomIconStore.shared
    var onRequestShowEditor: (() -> Void)?
    var onRequestHideEditorForCapture: (() -> Bool)?
    var onRequestRestoreEditorAfterCapture: (() -> Void)?
    var onRequestShowOpenProject: (() -> Void)?
    var onProjectURLChanged: ((URL?) -> Void)?
    var activeCanvasCaptureContextProvider: (() -> ActiveCanvasCaptureContext?)?
    var visibleDocumentRectProvider: (() -> CGRect?)?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasContent: Bool { document.baseImage != nil || !document.layers.isEmpty }
    var canAppendToCurrentCanvas: Bool { isEditorWindowVisible && document.baseImage != nil }
    var isAppendCaptureMode: Bool { canAppendToCurrentCanvas }

    init() {
        refreshClipboardImageState(force: true)
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshClipboardImageState()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pasteboardMonitorTimer = timer
    }

    func refreshClipboardImageState(force: Bool = false) {
        let pb = NSPasteboard.general
        let count = pb.changeCount
        guard force || count != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = count
        let available = Self.pasteboardHasImage(pb)
        if hasClipboardImage != available {
            hasClipboardImage = available
        }
    }

    private static let directImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        .tiff,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.gif.identifier),
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.webP.identifier),
        NSPasteboard.PasteboardType(UTType.bmp.identifier)
    ]

    private static func pasteboardHasImage(_ pasteboard: NSPasteboard = .general) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            if urls.contains(where: { url in
                guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
                return type.conforms(to: .image)
            }) {
                return true
            }
            return pasteboard.availableType(from: [.png]) != nil
        }
        return pasteboard.availableType(from: directImagePasteboardTypes) != nil
    }

    private static func readPasteboardImage(_ pasteboard: NSPasteboard = .general) -> NSImage? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            for url in urls {
                if let type = UTType(filenameExtension: url.pathExtension),
                   type.conforms(to: .image),
                   let image = NSImage(contentsOf: url),
                   image.size.width > 0, image.size.height > 0 {
                    return image
                }
            }
            if pasteboard.availableType(from: [.png]) != nil,
               let image = NSImage(pasteboard: pasteboard),
               image.size.width > 0, image.size.height > 0 {
                return image
            }
            return nil
        }

        guard pasteboard.availableType(from: directImagePasteboardTypes) != nil,
              let image = NSImage(pasteboard: pasteboard),
              image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        return image
    }

    func resetDocument() {
        isSuppressingDirtyTracking = true
        document = .empty()
        hasUnsavedProjectChanges = false
        isSuppressingDirtyTracking = false
        currentProjectURL = nil
        selectedLayerIDs.removeAll()
        croppingLayerID = nil
        resetCropInsets()
        selectedTool = .select
        curvedArrowEditMode = .move
        nextStampNumber = 1
        zoom = 1.0
        undoStack.removeAll()
        redoStack.removeAll()
        copiedLayers.removeAll()
        copiedLayersPasteboardChangeCount = nil
        statusMessage = ""
    }

    var hasActiveModalSession: Bool {
        isModalConfirmationActive || NSApp.modalWindow != nil
    }

    @discardableResult
    private func focusActiveModalIfNeeded() -> Bool {
        guard hasActiveModalSession else { return false }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.modalWindow?.makeKeyAndOrderFront(nil)
        NSSound.beep()
        return true
    }

    func clearHiddenEditorForCaptureState() {
        didHideEditorForCapture = false
    }

    @discardableResult
    private func hideEditorWindowForCaptureIfNeeded() -> Bool {
        if didHideEditorForCapture {
            return true
        }
        let hidden = onRequestHideEditorForCapture?() ?? false
        if hidden {
            didHideEditorForCapture = true
        }
        return hidden
    }

    private func restoreEditorWindowAfterCaptureIfNeeded() {
        guard didHideEditorForCapture else { return }
        didHideEditorForCapture = false
        onRequestRestoreEditorAfterCapture?()
    }

    func cancelActiveCaptureFlow(restoreEditor: Bool = true) {
        let shouldRestore = restoreEditor
        if !shouldRestore {
            let wasHidden = didHideEditorForCapture
            didHideEditorForCapture = false
            cancelCountdown(restoreEditor: false)
            activeCaptureTask?.cancel()
            activeCaptureTask = nil
            overlayCoordinator?.cancelActiveCapture()
            overlayCoordinator = nil
            didHideEditorForCapture = wasHidden
            return
        }
        cancelCountdown(restoreEditor: true)
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        overlayCoordinator?.cancelActiveCapture()
        overlayCoordinator = nil
        restoreEditorWindowAfterCaptureIfNeeded()
    }

    func confirmBeforeReplacingDocument() -> Bool {
        guard !focusActiveModalIfNeeded() else { return false }
        guard hasContent && hasUnsavedProjectChanges else { return true }
        cancelActiveCaptureFlow()
        isModalConfirmationActive = true
        defer { isModalConfirmationActive = false }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        if let projectURL = currentProjectURL {
            alert.messageText = "현재 프로젝트를 저장하시겠습니까?"
            alert.informativeText = "새 캡처를 진행하면 현재 프로젝트(\(projectURL.lastPathComponent))의 저장되지 않은 변경 사항이 사라집니다."
        } else {
            alert.messageText = "편집 중인 내용을 프로젝트로 저장하시겠습니까?"
            alert.informativeText = "새 캡처를 진행하면 현재 편집 중인 내용이 사라집니다."
        }
        alert.addButton(withTitle: "프로젝트 저장 후 계속")
        alert.addButton(withTitle: "저장 안 하고 계속")
        let cancelButton = alert.addButton(withTitle: "취소")
        cancelButton.keyEquivalent = "\u{1b}"

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            return saveProject()
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func confirmCloseEditor() -> Bool {
        guard !focusActiveModalIfNeeded() else { return false }
        guard hasContent && hasUnsavedProjectChanges else {
            resetDocument()
            return true
        }
        cancelActiveCaptureFlow()
        isModalConfirmationActive = true
        defer { isModalConfirmationActive = false }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        if let projectURL = currentProjectURL {
            alert.messageText = "프로젝트 변경 사항을 저장하시겠습니까?"
            alert.informativeText = "현재 프로젝트(\(projectURL.lastPathComponent))에 저장 후 창을 닫습니다."
        } else {
            alert.messageText = "캡처 내용을 저장하시겠습니까?"
            alert.informativeText = "창을 닫으면 현재 캡처와 편집 내용이 지워집니다."
        }
        alert.addButton(withTitle: "저장 후 닫기")
        alert.addButton(withTitle: "저장 안 하고 닫기")
        let cancelButton = alert.addButton(withTitle: "취소")
        cancelButton.keyEquivalent = "\u{1b}"

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            if currentProjectURL != nil {
                guard saveProject() else { return false }
            } else {
                guard ExportService.saveWithPanel(document: document, settings: settings) else {
                    return false
                }
            }
            resetDocument()
            return true
        case .alertSecondButtonReturn:
            resetDocument()
            return true
        default:
            return false
        }
    }

    var primarySelectedLayer: CanvasLayer? {
        guard !selectedLayerIDs.isEmpty else { return nil }
        return document.layers.first { selectedLayerIDs.contains($0.id) }
    }

    var selectedStampCount: Int {
        document.layers.reduce(0) { count, layer in
            guard selectedLayerIDs.contains(layer.id), case .stamp = layer.content else { return count }
            return count + 1
        }
    }

    func pushUndoSnapshot() {
        undoStack.append(document)
        if undoStack.count > maxUndoCount {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document)
        document = prev
        selectedLayerIDs = selectedLayerIDs.filter { id in document.layers.contains { $0.id == id } }
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        selectedLayerIDs = selectedLayerIDs.filter { id in document.layers.contains { $0.id == id } }
    }

    func revertLastUndoSnapshot() {
        guard let prev = undoStack.popLast() else { return }
        document = prev
        selectedLayerIDs = selectedLayerIDs.filter { id in document.layers.contains { $0.id == id } }
    }

    // MARK: - Capture Actions

    func cancelCountdown(restoreEditor: Bool = true) {
        let hadCountdown = countdownTask != nil || countdownOverlay != nil || countdownRemaining != nil
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = nil
        countdownOverlay?.dismiss()
        countdownOverlay = nil
        if restoreEditor && hadCountdown {
            restoreEditorWindowAfterCaptureIfNeeded()
        }
    }

    private func runAfterDelay(
        seconds: Int,
        label: String,
        on screen: NSScreen? = nil,
        preCaptureDelayNanoseconds: UInt64 = 0,
        action: @escaping @MainActor () async -> Void
    ) {
        cancelCountdown(restoreEditor: false)

        guard seconds > 0 else {
            Task { @MainActor [weak self] in
                if preCaptureDelayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: preCaptureDelayNanoseconds)
                }
                guard let self, !self.hasActiveModalSession else {
                    self?.restoreEditorWindowAfterCaptureIfNeeded()
                    return
                }
                await action()
            }
            return
        }

        let overlay = CaptureCountdownOverlayController()
        self.countdownOverlay = overlay
        self.countdownRemaining = seconds
        overlay.show(seconds: seconds, label: label, on: screen) { [weak self] in
            self?.cancelCountdown()
        }

        countdownTask = Task { @MainActor [weak self] in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard let self, !Task.isCancelled else { return }
                self.countdownRemaining = remaining
                self.countdownOverlay?.update(remaining: remaining)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            self.countdownRemaining = nil
            self.countdownOverlay?.dismiss()
            self.countdownOverlay = nil
            self.countdownTask = nil
            // Allow WindowServer to clear the countdown HUD before capturing
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, !self.hasActiveModalSession else {
                if !Task.isCancelled {
                    self.restoreEditorWindowAfterCaptureIfNeeded()
                }
                return
            }
            await action()
        }
    }

    func startFullScreenCaptureFlow(append: Bool = false) {
        guard !focusActiveModalIfNeeded() else { return }
        if !append && !confirmBeforeReplacingDocument() {
            return
        }
        let didHideEditor: Bool
        if !append {
            cancelActiveCaptureFlow(restoreEditor: false)
            didHideEditor = hideEditorWindowForCaptureIfNeeded()
        } else {
            didHideEditor = false
        }
        let delay = captureDelay.rawValue
        runAfterDelay(
            seconds: delay,
            label: "전체 화면 캡처",
            preCaptureDelayNanoseconds: (delay == 0 && didHideEditor) ? 150_000_000 : 0
        ) { [weak self] in
            self?.performFullScreenCaptureFlow(append: append)
        }
    }

    private func performFullScreenCaptureFlow(append: Bool) {
        guard !focusActiveModalIfNeeded() else {
            restoreEditorWindowAfterCaptureIfNeeded()
            return
        }
        isAppendingCapture = append
        pendingDisplaySnapshots = []
        activeCaptureTask?.cancel()
        activeCaptureTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshots = try await ScreenCaptureService.captureAllDisplaySnapshots()
                guard !Task.isCancelled, !self.hasActiveModalSession else {
                    if !Task.isCancelled {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                    }
                    return
                }
                if snapshots.count <= 1, let only = snapshots.first {
                    self.applyCapturedImage(only.image, isWindow: false, isRegion: false, append: append)
                } else {
                    self.pendingDisplaySnapshots = snapshots
                    self.availableDisplays = snapshots.map(\.display)
                    self.showDisplayPicker = true
                    self.clearHiddenEditorForCaptureState()
                    self.onRequestShowEditor?()
                    NSApp.activate(ignoringOtherApps: true)
                }
            } catch {
                self.restoreEditorWindowAfterCaptureIfNeeded()
                self.showStatus(error.localizedDescription)
            }
        }
    }

    func captureSelectedDisplay(_ display: SCDisplay) {
        showDisplayPicker = false
        let append = isAppendingCapture
        let snapshots = pendingDisplaySnapshots
        pendingDisplaySnapshots = []
        if let cached = snapshots.first(where: { $0.display.displayID == display.displayID })?.image {
            applyCapturedImage(cached, isWindow: false, isRegion: false, append: append)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let img = try await ScreenCaptureService.captureDisplay(display)
                self.applyCapturedImage(img, isWindow: false, isRegion: false, append: append)
            } catch {
                self.showStatus(error.localizedDescription)
            }
        }
    }

    func captureAllDisplays() {
        showDisplayPicker = false
        let append = isAppendingCapture
        let mode = settings.model.dualMonitorMode
        let snapshots = pendingDisplaySnapshots
        pendingDisplaySnapshots = []
        if !snapshots.isEmpty {
            let img = snapshots.count == 1
                ? snapshots[0].image
                : ScreenCaptureService.stitchDisplays(snapshots, mode: mode)
            applyCapturedImage(img, isWindow: false, isRegion: false, append: append)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let img = try await ScreenCaptureService.captureAllDisplays(mode: mode)
                self.applyCapturedImage(img, isWindow: false, isRegion: false, append: append)
            } catch {
                self.showStatus(error.localizedDescription)
            }
        }
    }

    func startRegionCapture(append: Bool = false) {
        guard !focusActiveModalIfNeeded() else { return }
        if !append && !confirmBeforeReplacingDocument() {
            return
        }
        let didHideEditor: Bool
        if !append {
            cancelActiveCaptureFlow(restoreEditor: false)
            didHideEditor = hideEditorWindowForCaptureIfNeeded()
        } else {
            didHideEditor = false
        }
        let delay = captureDelay.rawValue
        runAfterDelay(
            seconds: delay,
            label: "영역 캡처",
            preCaptureDelayNanoseconds: (delay == 0 && didHideEditor) ? 150_000_000 : 0
        ) { [weak self] in
            self?.performRegionCapture(append: append)
        }
    }

    private static func snapshotOnScreenNormalWindows() -> [(windowNumber: Int, bounds: CGRect)] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { info in
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0 else { return nil }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.05 else { return nil }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 10, bounds.height > 10,
                  let windowNumber = info[kCGWindowNumber as String] as? Int else {
                return nil
            }
            return (windowNumber: windowNumber, bounds: bounds)
        }
    }

    private func preferredLogicalSizeForRegionCapture(
        _ image: NSImage,
        globalRect: CGRect,
        on display: SCDisplay,
        canvasContext: ActiveCanvasCaptureContext?,
        onScreenWindows: [(windowNumber: Int, bounds: CGRect)]
    ) -> CGSize? {
        guard let ctx = canvasContext else { return nil }
        let overlap = globalRect.intersection(ctx.canvasScreenRectCG)
        guard !overlap.isNull, overlap.width > 1, overlap.height > 1 else { return nil }
        let rectArea = max(1, globalRect.width * globalRect.height)
        guard (overlap.width * overlap.height) >= rectArea * 0.15 else { return nil }

        let samplePt = CGPoint(x: overlap.midX, y: overlap.midY)
        guard let topmost = onScreenWindows.first(where: { $0.bounds.contains(samplePt) }),
              topmost.windowNumber == ctx.windowNumber else {
            return nil
        }

        let displayScale = ScreenCaptureService.displayScaleFactor(for: display.displayID)
        let targetCG = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let rawW = targetCG.map { CGFloat($0.width) } ?? image.size.width
        let rawH = targetCG.map { CGFloat($0.height) } ?? image.size.height
        let divisor = max(0.01, displayScale * max(0.1, ctx.effectiveZoom))
        return CGSize(width: max(1, rawW / divisor), height: max(1, rawH / divisor))
    }

    private func performRegionCapture(append: Bool) {
        guard !focusActiveModalIfNeeded() else {
            restoreEditorWindowAfterCaptureIfNeeded()
            return
        }
        isAppendingCapture = append
        activeCaptureTask?.cancel()
        overlayCoordinator?.cancelActiveCapture()
        overlayCoordinator = nil
        activeCaptureTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Capture frozen snapshots and own-canvas context BEFORE showing overlay/activating app so open menus stay visible
                let canvasContext = append ? self.activeCanvasCaptureContextProvider?() : nil
                let onScreenWindows = append ? Self.snapshotOnScreenNormalWindows() : []
                let snapshots = try await ScreenCaptureService.captureAllDisplaySnapshots()
                guard !Task.isCancelled, !self.hasActiveModalSession else {
                    if !Task.isCancelled {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                    }
                    return
                }
                let frozenMap = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.display.displayID, $0.image) })
                let displays = snapshots.map(\.display)

                self.overlayCoordinator?.cancelActiveCapture()
                self.overlayCoordinator = CaptureOverlayCoordinator()
                self.overlayCoordinator?.beginRegionCapture(frozenImages: frozenMap) { [weak self] rect, screen in
                    guard let self else { return }
                    self.overlayCoordinator = nil
                    guard let rect else {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                        return
                    }
                    do {
                        let targetDisplay = self.findDisplay(for: screen, in: displays) ?? displays.first
                        guard let display = targetDisplay else { throw CaptureError.noDisplayFound }
                        if let frozen = frozenMap[display.displayID] {
                            let img = try ScreenCaptureService.cropRegion(rect, from: frozen, on: display)
                            let preferredSize = append ? self.preferredLogicalSizeForRegionCapture(
                                img,
                                globalRect: rect,
                                on: display,
                                canvasContext: canvasContext,
                                onScreenWindows: onScreenWindows
                            ) : nil
                            self.applyCapturedImage(img, isWindow: false, isRegion: true, append: append, preferredLogicalSize: preferredSize)
                        } else {
                            Task { [weak self] in
                                guard let self else { return }
                                do {
                                    let img = try await ScreenCaptureService.captureRegion(rect, on: display)
                                    let preferredSize = append ? self.preferredLogicalSizeForRegionCapture(
                                        img,
                                        globalRect: rect,
                                        on: display,
                                        canvasContext: canvasContext,
                                        onScreenWindows: onScreenWindows
                                    ) : nil
                                    self.applyCapturedImage(img, isWindow: false, isRegion: true, append: append, preferredLogicalSize: preferredSize)
                                } catch {
                                    self.restoreEditorWindowAfterCaptureIfNeeded()
                                    self.showStatus(error.localizedDescription)
                                }
                            }
                        }
                    } catch {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                        self.showStatus(error.localizedDescription)
                    }
                }
            } catch {
                self.restoreEditorWindowAfterCaptureIfNeeded()
                self.showStatus(error.localizedDescription)
            }
        }
    }

    func startWindowCapture(append: Bool = false) {
        guard !focusActiveModalIfNeeded() else { return }
        if !append && !confirmBeforeReplacingDocument() {
            return
        }
        let didHideEditor: Bool
        if !append {
            cancelActiveCaptureFlow(restoreEditor: false)
            didHideEditor = hideEditorWindowForCaptureIfNeeded()
        } else {
            didHideEditor = false
        }
        let delay = captureDelay.rawValue
        runAfterDelay(
            seconds: delay,
            label: "창 캡처",
            preCaptureDelayNanoseconds: (delay == 0 && didHideEditor) ? 150_000_000 : 0
        ) { [weak self] in
            self?.performWindowCapture(append: append)
        }
    }

    private func performWindowCapture(append: Bool) {
        guard !focusActiveModalIfNeeded() else {
            restoreEditorWindowAfterCaptureIfNeeded()
            return
        }
        isAppendingCapture = append
        activeCaptureTask?.cancel()
        overlayCoordinator?.cancelActiveCapture()
        overlayCoordinator = nil
        activeCaptureTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Capture frozen snapshots & window list before showing overlay so floating/system panels stay visible
                let snapshots = try await ScreenCaptureService.captureAllDisplaySnapshots()
                guard !Task.isCancelled, !self.hasActiveModalSession else {
                    if !Task.isCancelled {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                    }
                    return
                }
                let frozenMap = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.display.displayID, $0.image) })
                let displays = snapshots.map(\.display)
                let windows = try await ScreenCaptureService.listWindows()
                guard !Task.isCancelled, !self.hasActiveModalSession else {
                    if !Task.isCancelled {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                    }
                    return
                }

                self.overlayCoordinator?.cancelActiveCapture()
                self.overlayCoordinator = CaptureOverlayCoordinator()
                self.overlayCoordinator?.beginWindowCapture(windows: windows, displays: displays, frozenImages: frozenMap) { [weak self] selected in
                    guard let self else { return }
                    self.overlayCoordinator = nil
                    guard let selected else {
                        self.restoreEditorWindowAfterCaptureIfNeeded()
                        return
                    }
                    Task { [weak self] in
                        guard let self else { return }
                        let fallbackFromSnapshot: () -> Bool = {
                            guard let display = ScreenCaptureService.bestMatchingDisplay(for: selected.frame, in: displays),
                                  let frozen = frozenMap[display.displayID],
                                  let cropped = try? ScreenCaptureService.cropRegion(selected.frame, from: frozen, on: display) else {
                                return false
                            }
                            self.applyCapturedImage(cropped, isWindow: true, isRegion: false, append: append)
                            return true
                        }

                        if selected.isDetectedModal {
                            guard let display = ScreenCaptureService.bestMatchingDisplay(for: selected.frame, in: displays),
                                  let frozen = frozenMap[display.displayID],
                                  let cropped = try? ScreenCaptureService.cropRegion(selected.frame, from: frozen, on: display) else {
                                self.restoreEditorWindowAfterCaptureIfNeeded()
                                self.showStatus(CaptureError.captureFailed("모달 영역을 가져올 수 없습니다.").localizedDescription)
                                return
                            }
                            let finalImage = selected.cornerRadius > 0
                                ? ModalRegionDetector.applyRoundedMask(to: cropped, cornerRadius: selected.cornerRadius)
                                : cropped
                            self.applyCapturedImage(finalImage, isWindow: true, isRegion: false, append: append)
                            return
                        }

                        // Floating/system windows (windowLayer != 0, e.g. Gatekeeper alerts, Character Viewer, Control Center)
                        // often use translucent vibrancy/glass materials that darken when captured in isolation.
                        // Capture them over a temporary solid backdrop and apply the isolated window silhouette as a mask.
                        if selected.windowLayer != 0 {
                            if let img = try? await ScreenCaptureService.captureWindowWithBackdrop(selected, displays: displays) {
                                self.applyCapturedImage(img, isWindow: true, isRegion: false, append: append)
                                return
                            }
                            if fallbackFromSnapshot() {
                                return
                            }
                        }

                        guard selected.scWindow != nil else {
                            if !fallbackFromSnapshot() {
                                self.restoreEditorWindowAfterCaptureIfNeeded()
                                self.showStatus(CaptureError.captureFailed("창 이미지를 가져올 수 없습니다.").localizedDescription)
                            }
                            return
                        }

                        do {
                            // Only activate regular app windows; activating floating/system panels (e.g. Character Viewer) can dismiss them.
                            if selected.windowLayer == 0,
                               let pid = selected.ownerPID,
                               let targetApp = NSRunningApplication(processIdentifier: pid) {
                                targetApp.activate()
                                try? await Task.sleep(nanoseconds: 220_000_000)
                            }
                            let img = try await ScreenCaptureService.captureWindow(selected, displays: displays)
                            self.applyCapturedImage(img, isWindow: true, isRegion: false, append: append)
                        } catch {
                            // Fallback to cropping from the frozen snapshot if window capture fails (e.g. transient or Intel SCK window failure).
                            if !fallbackFromSnapshot() {
                                self.restoreEditorWindowAfterCaptureIfNeeded()
                                self.showStatus(error.localizedDescription)
                            }
                        }
                    }
                }
            } catch {
                self.restoreEditorWindowAfterCaptureIfNeeded()
                self.showStatus(error.localizedDescription)
            }
        }
    }

    private func findDisplay(for screen: NSScreen?, in displays: [SCDisplay]) -> SCDisplay? {
        guard let screen,
              let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let targetID = CGDirectDisplayID(num.uint32Value)
        return displays.first { $0.displayID == targetID }
    }

    private func baseContentPixelScale() -> CGFloat {
        guard let baseImage = document.baseImage,
              let cgBase = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              document.contentSize.width > 0,
              document.contentSize.height > 0 else {
            return 1.0
        }
        let scaleX = CGFloat(cgBase.width) / document.contentSize.width
        let scaleY = CGFloat(cgBase.height) / document.contentSize.height
        let scale = (scaleX + scaleY) * 0.5
        return scale > 0.01 ? scale : 1.0
    }

    func applyCapturedImage(_ image: NSImage, isWindow: Bool, isRegion: Bool, append: Bool, preferredLogicalSize: CGSize? = nil) {
        if settings.model.captureSoundEnabled {
            CaptureSoundPlayer.play()
        }
        pushUndoSnapshot()

        if append && document.baseImage != nil {
            let size: CGSize
            if let preferredLogicalSize {
                size = preferredLogicalSize
            } else {
                let baseScale = baseContentPixelScale()
                let targetCG = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                let rawW = targetCG.map { CGFloat($0.width) } ?? image.size.width
                let rawH = targetCG.map { CGFloat($0.height) } ?? image.size.height
                size = CGSize(
                    width: max(1, rawW / baseScale),
                    height: max(1, rawH / baseScale)
                )
            }
            let center = CGPoint(
                x: document.canvasSize.width / 2 - size.width / 2,
                y: document.canvasSize.height / 2 - size.height / 2
            )
            let layer = CanvasLayer(
                frame: CGRect(origin: center, size: size),
                rotation: 0,
                opacity: 1.0,
                content: .image(
                    image,
                    border: isRegion ? .appendedRegionDefault : .none,
                    shadow: isRegion ? .appendedRegionDefault : (isWindow ? settings.model.defaultWindowShadow : .appendedRegionDefault)
                )
            )
            document.layers.append(layer)
            selectedLayerIDs = [layer.id]
            selectedTool = .select
            showStatus("추가 캡처 이미지를 레이어로 삽입했습니다.")
        } else {
            var newDoc = CanvasDocument(contentSize: image.size, baseImage: image)
            newDoc.baseShadow = isWindow ? settings.model.defaultWindowShadow : .none
            newDoc.baseBorder = (isRegion || isWindow) ? settings.model.defaultRegionBorder : .none
            newDoc.showWatermark = false
            document = newDoc
            currentProjectURL = nil
            selectedLayerIDs.removeAll()
            nextStampNumber = 1
            zoom = 1.0

            if settings.model.autoCopyToClipboard {
                ExportService.copyToClipboard(document: document, settings: settings)
            }
            ExportService.autoSaveIfEnabled(document: document, settings: settings)
            showStatus("캡처 완료\(settings.model.autoCopyToClipboard ? " · 클립보드 복사됨" : "")")
        }

        clearHiddenEditorForCaptureState()
        onRequestShowEditor?()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Import External Image Layer

    func importImageLayer(append: Bool = true) {
        guard !focusActiveModalIfNeeded() else { return }
        if !append && !confirmBeforeReplacingDocument() {
            return
        }
        let panel = NSOpenPanel()
        panel.title = "이미지 불러오기"
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.png, .jpeg, .tiff, .gif, .heic, .webP, .svg]
        if let svg = UTType(filenameExtension: "svg"), !types.contains(svg) {
            types.append(svg)
        }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importImage(from: url, append: append)
    }

    func importImage(from url: URL, append: Bool = true) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        guard let image = NSImage(contentsOf: url) else {
            showStatus("이미지를 불러올 수 없습니다.")
            return
        }

        pushUndoSnapshot()
        if !append || document.baseImage == nil {
            var newDoc = CanvasDocument(contentSize: image.size, baseImage: image)
            newDoc.baseShadow = settings.model.defaultWindowShadow
            newDoc.baseBorder = settings.model.defaultRegionBorder
            newDoc.showWatermark = false
            document = newDoc
            currentProjectURL = nil
            selectedLayerIDs.removeAll()
            croppingLayerID = nil
            resetCropInsets()
            selectedTool = .select
            curvedArrowEditMode = .move
            nextStampNumber = 1
            zoom = 1.0
            centerCanvasTrigger += 1
            showStatus("이미지 파일을 열었습니다.")
        } else {
            let baseW = document.contentSize.width > 0 ? document.contentSize.width : 800
            let targetW = min(image.size.width, baseW * 0.65)
            let ratio = image.size.height / max(1, image.size.width)
            let size = CGSize(width: max(40, targetW), height: max(40, targetW * ratio))
            let origin = CGPoint(
                x: document.canvasSize.width / 2 - size.width / 2,
                y: document.canvasSize.height / 2 - size.height / 2
            )
            let layer = CanvasLayer(
                frame: CGRect(origin: origin, size: size),
                content: .image(image, border: .none, shadow: .none)
            )
            document.layers.append(layer)
            selectedLayerIDs = [layer.id]
            selectedTool = .select
            showStatus("이미지를 캔버스에 추가했습니다.")
        }
        clearHiddenEditorForCaptureState()
        onRequestShowEditor?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func importClipboardImage(append: Bool = false) {
        guard !focusActiveModalIfNeeded() else { return }
        refreshClipboardImageState(force: true)
        guard let image = Self.readPasteboardImage() else {
            showStatus("클립보드에 이미지가 없습니다.")
            return
        }
        if !append && !confirmBeforeReplacingDocument() {
            return
        }

        pushUndoSnapshot()
        if append && document.baseImage != nil {
            let baseW = document.contentSize.width > 0 ? document.contentSize.width : 800
            let targetW = min(image.size.width, baseW * 0.65)
            let ratio = image.size.height / max(1, image.size.width)
            let size = CGSize(width: max(40, targetW), height: max(40, targetW * ratio))
            let origin = preferredPasteOrigin(forSize: size)
            let layer = CanvasLayer(
                frame: CGRect(origin: origin, size: size),
                content: .image(image, border: .none, shadow: .none)
            )
            document.layers.append(layer)
            selectedLayerIDs = [layer.id]
            selectedTool = .select
            showStatus("클립보드 이미지를 캔버스에 추가했습니다.")
        } else {
            var newDoc = CanvasDocument(contentSize: image.size, baseImage: image)
            newDoc.baseShadow = settings.model.defaultWindowShadow
            newDoc.baseBorder = settings.model.defaultRegionBorder
            newDoc.showWatermark = false
            document = newDoc
            currentProjectURL = nil
            selectedLayerIDs.removeAll()
            croppingLayerID = nil
            resetCropInsets()
            selectedTool = .select
            curvedArrowEditMode = .move
            nextStampNumber = 1
            zoom = 1.0
            centerCanvasTrigger += 1
            showStatus("클립보드 이미지로 캔버스를 만들었습니다.")
        }
        clearHiddenEditorForCaptureState()
        onRequestShowEditor?()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Layer Editing

    func addLayer(_ layer: CanvasLayer) {
        pushUndoSnapshot()
        document.layers.append(layer)
        selectedLayerIDs = [layer.id]
    }

    func updateLayer(id: UUID, _ mutate: (inout CanvasLayer) -> Void) {
        guard let idx = document.layers.firstIndex(where: { $0.id == id }) else { return }
        mutate(&document.layers[idx])
    }

    func setBaseShadow(_ shadow: ShadowStyle) {
        let oldPad = document.totalPadding
        document.baseShadow = shadow
        let newPad = document.totalPadding
        let delta = newPad - oldPad
        if abs(delta) > 0.001 {
            shiftAllLayers(dx: delta, dy: delta)
        }
    }

    func setBaseBorder(_ border: BorderStyle) {
        let oldPad = document.totalPadding
        document.baseBorder = border
        let newPad = document.totalPadding
        let delta = newPad - oldPad
        if abs(delta) > 0.001 {
            shiftAllLayers(dx: delta, dy: delta)
        }
    }

    // MARK: - New Blank Canvas

    func requestNewCanvas() {
        onRequestShowEditor?()
        showNewCanvasSheet = true
    }

    func selectNewCanvasAreaFromScreen(name: String, dpi: Int) {
        guard !focusActiveModalIfNeeded() else { return }
        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "새 캔버스" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeDPI = max(1, min(dpi, 1200))

        activeCaptureTask?.cancel()
        overlayCoordinator?.cancelActiveCapture()
        let coordinator = CaptureOverlayCoordinator()
        overlayCoordinator = coordinator

        let wasEditorVisible = isEditorWindowVisible
        let editorWindow = NSApp.windows.first(where: { $0.title.contains("Screen Shot") })
        if wasEditorVisible {
            editorWindow?.orderOut(nil)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            guard !self.hasActiveModalSession else {
                if wasEditorVisible {
                    editorWindow?.makeKeyAndOrderFront(nil)
                }
                self.overlayCoordinator = nil
                return
            }
            coordinator.beginRegionCapture { [weak self] rect, _ in
                guard let self else { return }
                self.overlayCoordinator = nil
                if wasEditorVisible {
                    editorWindow?.makeKeyAndOrderFront(nil)
                }
                guard let rect else {
                    // User cancelled with ESC -> reopen sheet
                    self.showNewCanvasSheet = true
                    NSApp.activate(ignoringOtherApps: true)
                    return
                }
                let w = max(1, Int(rect.width.rounded()))
                let h = max(1, Int(rect.height.rounded()))
                self.createBlankCanvas(name: finalName, width: w, height: h, dpi: safeDPI)
            }
        }
    }

    func createBlankCanvas(name: String, width: Int, height: Int, dpi: Int) {
        if !confirmBeforeReplacingDocument() {
            return
        }

        let w = max(1, min(width, 16000))
        let h = max(1, min(height, 16000))
        let safeDPI = max(1, min(dpi, 1200))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            showStatus("빈 캔버스 생성에 실패했습니다.")
            return
        }

        let logicalSize = NSSize(
            width: CGFloat(w) * 72.0 / CGFloat(safeDPI),
            height: CGFloat(h) * 72.0 / CGFloat(safeDPI)
        )
        rep.size = logicalSize

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            ctx.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: w, height: h))
        image.addRepresentation(rep)

        pushUndoSnapshot()
        var newDoc = CanvasDocument(contentSize: CGSize(width: w, height: h), baseImage: image)
        newDoc.baseShadow = .none
        newDoc.baseBorder = .none
        newDoc.showWatermark = false
        document = newDoc
        settings.model.canvasBackground = .darkTransparent
        currentProjectURL = nil
        selectedLayerIDs.removeAll()
        nextStampNumber = 1
        zoom = 1.0
        selectedTool = .select
        onRequestShowEditor?()
        NSApp.activate(ignoringOtherApps: true)
        showStatus("빈 캔버스 생성: \(name) (\(w)×\(h) px, \(safeDPI) dpi)")
    }

    // MARK: - Marquee Selection Copy & Paste / Save Image Layer

    func setMarqueeSelection(rect: CGRect?, freehandPoints: [CGPoint]?) {
        let canvasBounds = CGRect(origin: .zero, size: document.canvasSize)
        if let freehandPoints, freehandPoints.count >= 3 {
            activeMarqueeFreehandPoints = freehandPoints
            activeMarqueeRect = freehandPoints.reduce(CGRect.null) { acc, pt in
                acc.union(CGRect(origin: pt, size: .zero))
            }.intersection(canvasBounds)
            showStatus("자유형 마크 영역이 선택되었습니다. 복사(⌘C) 또는 붙여넣기를 실행하세요.")
        } else if let rect {
            let clipped = rect.intersection(canvasBounds)
            guard clipped.width >= 4, clipped.height >= 4 else {
                clearMarqueeSelection()
                return
            }
            activeMarqueeFreehandPoints = nil
            activeMarqueeRect = clipped
            showStatus("마크 영역(\(Int(clipped.width.rounded()))×\(Int(clipped.height.rounded())))이 선택되었습니다. 속성 조절 후 복사/붙여넣기 하세요.")
        } else {
            clearMarqueeSelection()
        }
    }

    func clearMarqueeSelection() {
        activeMarqueeRect = nil
        activeMarqueeFreehandPoints = nil
    }

    private func extractActiveMarquee() -> (image: NSImage, cgImage: CGImage, rect: CGRect)? {
        guard document.baseImage != nil || !document.layers.isEmpty else {
            showStatus("복사할 영역이 없습니다.")
            return nil
        }

        let targetRect: CGRect
        let freehandPoints = activeMarqueeFreehandPoints
        if let freehandPoints, freehandPoints.count >= 3 {
            var minX = CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for pt in freehandPoints {
                minX = min(minX, pt.x)
                minY = min(minY, pt.y)
                maxX = max(maxX, pt.x)
                maxY = max(maxY, pt.y)
            }
            targetRect = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        } else if let rect = activeMarqueeRect {
            targetRect = rect
        } else {
            showStatus("먼저 마크 영역을 선택하세요.")
            return nil
        }

        let canvasBounds = CGRect(origin: .zero, size: document.canvasSize)
        let clippedRect = targetRect.intersection(canvasBounds)
        guard clippedRect.width >= 4, clippedRect.height >= 4 else {
            showStatus("유효한 영역을 선택하세요.")
            return nil
        }

        let fullImage = CanvasRenderer.renderDocument(
            document,
            watermark: settings.model.watermark,
            scale: 1.0,
            includeWatermark: false,
            backgroundColor: nil
        )
        guard let fullCG = fullImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            showStatus("이미지 렌더링에 실패했습니다.")
            return nil
        }

        let scaleX = CGFloat(fullCG.width) / max(1, document.canvasSize.width)
        let scaleY = CGFloat(fullCG.height) / max(1, document.canvasSize.height)
        let outW = max(1, Int((clippedRect.width * scaleX).rounded()))
        let outH = max(1, Int((clippedRect.height * scaleY).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            showStatus("영역 추출에 실패했습니다.")
            return nil
        }

        ctx.clear(CGRect(x: 0, y: 0, width: outW, height: outH))

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scaleX, y: -scaleY)
        ctx.translateBy(x: -clippedRect.minX, y: -clippedRect.minY)

        if let pts = freehandPoints, pts.count >= 3 {
            let path = CGMutablePath()
            path.move(to: pts[0])
            for pt in pts.dropFirst() {
                path.addLine(to: pt)
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.clip()
        } else if activeMarqueeMode == .ellipse {
            ctx.addEllipse(in: targetRect)
            ctx.clip()
        } else if activeMarqueeMode == .rectangle && activeMarqueeCornerRadiusEnabled && activeMarqueeCornerRadius > 0 {
            let maxR = min(targetRect.width, targetRect.height) / 2.0
            let r = min(CGFloat(activeMarqueeCornerRadius), maxR)
            let path = CGPath(roundedRect: targetRect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.addPath(path)
            ctx.clip()
        } else {
            ctx.addRect(targetRect)
            ctx.clip()
        }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: document.canvasSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(fullCG, in: CGRect(origin: .zero, size: document.canvasSize))
        ctx.restoreGState()
        ctx.restoreGState()

        guard let croppedCG = ctx.makeImage() else {
            showStatus("영역 추출에 실패했습니다.")
            return nil
        }

        let extractedImage = NSImage(cgImage: croppedCG, size: clippedRect.size)
        return (extractedImage, croppedCG, clippedRect)
    }

    func copyActiveMarqueeToClipboard() {
        guard let extracted = extractActiveMarquee() else { return }
        let bitmapRep = NSBitmapImageRep(cgImage: extracted.cgImage)
        if let pngData = bitmapRep.representation(using: .png, properties: [:]) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(pngData, forType: .png)
            copiedLayers.removeAll()
            copiedLayersPasteboardChangeCount = nil
            refreshClipboardImageState(force: true)
            showStatus("마크 영역을 클립보드에 복사했습니다. (⌘V로 붙여넣기 가능)")
        }
    }

    func pasteActiveMarqueeAsLayer() {
        guard let extracted = extractActiveMarquee() else { return }
        let bitmapRep = NSBitmapImageRep(cgImage: extracted.cgImage)
        if let pngData = bitmapRep.representation(using: .png, properties: [:]) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(pngData, forType: .png)
            copiedLayers.removeAll()
            copiedLayersPasteboardChangeCount = nil
            refreshClipboardImageState(force: true)
        }
        let clippedRect = extracted.rect
        let origin = preferredPasteOrigin(forSize: clippedRect.size)
        let newFrame = CGRect(origin: origin, size: clippedRect.size)
        let newLayer = CanvasLayer(
            frame: newFrame,
            content: .image(extracted.image, border: .none, shadow: .none)
        )
        clearMarqueeSelection()
        addLayer(newLayer)
        selectedTool = .select
        selectedLayerIDs = [newLayer.id]
        showStatus("마크 영역을 복사해 현재 화면에 붙여넣었습니다.")
    }

    func saveImageLayer(id: UUID) {
        guard let layer = document.layers.first(where: { $0.id == id }),
              case .image(let image, let border, let shadow) = layer.content else {
            return
        }

        let panel = NSSavePanel()
        panel.title = "개별 이미지 저장"
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = settings.generateFilename(ext: "png")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let isJPG = url.pathExtension.lowercased() == "jpg" || url.pathExtension.lowercased() == "jpeg"
        let pad = max(shadow.requiredPadding, border.isEnabled ? CGFloat(border.width) : 0)
        let outSize = CGSize(
            width: max(1, ceil(layer.frame.width + pad * 2)),
            height: max(1, ceil(layer.frame.height + pad * 2))
        )

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: Int(outSize.width),
            height: Int(outSize.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            showStatus("이미지 저장에 실패했습니다.")
            return
        }

        if isJPG {
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: outSize))
        } else {
            ctx.clear(CGRect(origin: .zero, size: outSize))
        }

        ctx.saveGState()
        ctx.translateBy(x: 0, y: outSize.height)
        ctx.scaleBy(x: 1, y: -1)
        let drawRect = CGRect(x: pad, y: pad, width: layer.frame.width, height: layer.frame.height)
        CanvasRenderer.drawStyledImage(image, in: drawRect, border: border, shadow: shadow, cg: ctx)
        ctx.restoreGState()

        guard let cgOut = ctx.makeImage() else {
            showStatus("이미지 저장에 실패했습니다.")
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgOut)
        let data: Data?
        if isJPG {
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: settings.model.jpgQuality])
        } else {
            data = rep.representation(using: .png, properties: [:])
        }
        guard let finalData = data else {
            showStatus("이미지 인코딩에 실패했습니다.")
            return
        }
        do {
            try finalData.write(to: url, options: .atomic)
            showStatus("개별 이미지 저장 완료: \(url.lastPathComponent)")
        } catch {
            showStatus("이미지 저장 실패: \(error.localizedDescription)")
        }
    }

    func updateSelectedLayers(_ mutate: (inout CanvasLayer) -> Void) {
        guard !selectedLayerIDs.isEmpty else { return }
        var updated = document.layers
        var didChange = false
        for idx in updated.indices where selectedLayerIDs.contains(updated[idx].id) {
            mutate(&updated[idx])
            didChange = true
        }
        if didChange {
            document.layers = updated
        }
    }

    func updateSelectedStamps(_ mutate: (inout CanvasLayer, inout StampProperties) -> Void) {
        guard !selectedLayerIDs.isEmpty else { return }
        var updated = document.layers
        var didChange = false
        for idx in updated.indices where selectedLayerIDs.contains(updated[idx].id) {
            if case .stamp(var props) = updated[idx].content {
                mutate(&updated[idx], &props)
                updated[idx].content = .stamp(props)
                didChange = true
            }
        }
        if didChange {
            document.layers = updated
        }
    }

    func deleteSelectedLayers() {
        guard !selectedLayerIDs.isEmpty else { return }
        pushUndoSnapshot()
        document.layers.removeAll { selectedLayerIDs.contains($0.id) }
        selectedLayerIDs.removeAll()
    }

    func duplicateSelectedLayers() {
        guard !selectedLayerIDs.isEmpty else { return }
        pushUndoSnapshot()
        var newIDs: Set<UUID> = []
        var groupIDMap: [UUID: UUID] = [:]
        for layer in document.layers where selectedLayerIDs.contains(layer.id) {
            let mappedGroupID: UUID? = layer.groupID.map { oldGID in
                if let existing = groupIDMap[oldGID] { return existing }
                let fresh = UUID()
                groupIDMap[oldGID] = fresh
                return fresh
            }
            let copy = CanvasLayer(
                groupID: mappedGroupID,
                frame: layer.frame.offsetBy(dx: 20, dy: 20),
                startPoint: layer.startPoint.map { CGPoint(x: $0.x + 20, y: $0.y + 20) },
                endPoint: layer.endPoint.map { CGPoint(x: $0.x + 20, y: $0.y + 20) },
                controlPoints: layer.controlPoints?.map { CGPoint(x: $0.x + 20, y: $0.y + 20) },
                handleOffsets: layer.handleOffsets,
                rotation: layer.rotation,
                opacity: layer.opacity,
                content: layer.content
            )
            document.layers.append(copy)
            newIDs.insert(copy.id)
        }
        selectedLayerIDs = newIDs
    }

    var canGroupSelection: Bool {
        guard selectedLayerIDs.count >= 2 else { return false }
        let selected = document.layers.filter { selectedLayerIDs.contains($0.id) }
        guard selected.count >= 2 else { return false }
        let uniqueGroupIDs = Set(selected.compactMap(\.groupID))
        // Allow grouping unless every selected item already belongs to the exact same single group
        if uniqueGroupIDs.count == 1 && selected.allSatisfy({ $0.groupID != nil }) {
            return false
        }
        return true
    }

    var canUngroupSelection: Bool {
        document.layers.contains { selectedLayerIDs.contains($0.id) && $0.groupID != nil }
    }

    func expandedSelectionIDs(for layerID: UUID) -> Set<UUID> {
        guard let target = document.layers.first(where: { $0.id == layerID }),
              let gid = target.groupID else {
            return [layerID]
        }
        return Set(document.layers.filter { $0.groupID == gid }.map(\.id))
    }

    func groupSelectedLayers() {
        guard canGroupSelection else { return }
        pushUndoSnapshot()
        let newGroupID = UUID()
        var count = 0
        for i in document.layers.indices where selectedLayerIDs.contains(document.layers[i].id) {
            document.layers[i].groupID = newGroupID
            count += 1
        }
        showStatus("\(count)개 개체를 그룹으로 묶었습니다.")
    }

    func ungroupSelectedLayers() {
        let targetGroupIDs = Set(
            document.layers
                .filter { selectedLayerIDs.contains($0.id) }
                .compactMap(\.groupID)
        )
        guard !targetGroupIDs.isEmpty else { return }
        pushUndoSnapshot()
        for i in document.layers.indices {
            if let gid = document.layers[i].groupID, targetGroupIDs.contains(gid) {
                document.layers[i].groupID = nil
            }
        }
        showStatus("그룹을 해제했습니다.")
    }

    func arrangeSelected(_ action: ArrangeAction) {
        guard !selectedLayerIDs.isEmpty else { return }
        pushUndoSnapshot()
        let selected = document.layers.filter { selectedLayerIDs.contains($0.id) }
        let unselected = document.layers.filter { !selectedLayerIDs.contains($0.id) }

        switch action {
        case .bringToFront:
            document.layers = unselected + selected
        case .sendToBack:
            document.layers = selected + unselected
        case .bringForward:
            for i in stride(from: document.layers.count - 2, through: 0, by: -1) {
                if selectedLayerIDs.contains(document.layers[i].id) &&
                   !selectedLayerIDs.contains(document.layers[i + 1].id) {
                    document.layers.swapAt(i, i + 1)
                }
            }
        case .sendBackward:
            for i in 1..<document.layers.count {
                if selectedLayerIDs.contains(document.layers[i].id) &&
                   !selectedLayerIDs.contains(document.layers[i - 1].id) {
                    document.layers.swapAt(i, i - 1)
                }
            }
        }
    }

    func alignSelected(_ alignment: AlignmentKind) {
        let indices = document.layers.indices.filter { selectedLayerIDs.contains(document.layers[$0].id) }
        guard !indices.isEmpty else { return }
        pushUndoSnapshot()

        let targetRect: CGRect
        if indices.count == 1 {
            targetRect = document.baseContentRect
        } else {
            targetRect = indices.dropFirst().reduce(document.layers[indices[0]].frame) {
                $0.union(document.layers[$1].frame)
            }
        }

        func moveLayer(at index: Int, dx: CGFloat, dy: CGFloat) {
            guard dx != 0 || dy != 0 else { return }
            document.layers[index].frame = document.layers[index].frame.offsetBy(dx: dx, dy: dy)
            if let sp = document.layers[index].startPoint {
                document.layers[index].startPoint = CGPoint(x: sp.x + dx, y: sp.y + dy)
            }
            if let ep = document.layers[index].endPoint {
                document.layers[index].endPoint = CGPoint(x: ep.x + dx, y: ep.y + dy)
            }
            if let pts = document.layers[index].controlPoints {
                document.layers[index].controlPoints = pts.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
        }

        switch alignment {
        case .left:
            for i in indices {
                moveLayer(at: i, dx: targetRect.minX - document.layers[i].frame.origin.x, dy: 0)
            }
        case .centerHorizontal:
            for i in indices {
                let targetX = targetRect.midX - document.layers[i].frame.width / 2
                moveLayer(at: i, dx: targetX - document.layers[i].frame.origin.x, dy: 0)
            }
        case .right:
            for i in indices {
                let targetX = targetRect.maxX - document.layers[i].frame.width
                moveLayer(at: i, dx: targetX - document.layers[i].frame.origin.x, dy: 0)
            }
        case .top:
            for i in indices {
                moveLayer(at: i, dx: 0, dy: targetRect.minY - document.layers[i].frame.origin.y)
            }
        case .centerVertical:
            for i in indices {
                let targetY = targetRect.midY - document.layers[i].frame.height / 2
                moveLayer(at: i, dx: 0, dy: targetY - document.layers[i].frame.origin.y)
            }
        case .bottom:
            for i in indices {
                let targetY = targetRect.maxY - document.layers[i].frame.height
                moveLayer(at: i, dx: 0, dy: targetY - document.layers[i].frame.origin.y)
            }
        case .distributeHorizontal:
            guard indices.count >= 3 else { return }
            let sorted = indices.sorted { document.layers[$0].frame.minX < document.layers[$1].frame.minX }
            let firstMinX = document.layers[sorted.first!].frame.minX
            let lastMaxX = document.layers[sorted.last!].frame.maxX
            let totalWidth = sorted.reduce(CGFloat(0)) { $0 + document.layers[$1].frame.width }
            let gap = ((lastMaxX - firstMinX) - totalWidth) / CGFloat(sorted.count - 1)
            var currentX = firstMinX
            for idx in sorted {
                moveLayer(at: idx, dx: currentX - document.layers[idx].frame.origin.x, dy: 0)
                currentX += document.layers[idx].frame.width + gap
            }
        case .distributeVertical:
            guard indices.count >= 3 else { return }
            let sorted = indices.sorted { document.layers[$0].frame.minY < document.layers[$1].frame.minY }
            let firstMinY = document.layers[sorted.first!].frame.minY
            let lastMaxY = document.layers[sorted.last!].frame.maxY
            let totalHeight = sorted.reduce(CGFloat(0)) { $0 + document.layers[$1].frame.height }
            let gap = ((lastMaxY - firstMinY) - totalHeight) / CGFloat(sorted.count - 1)
            var currentY = firstMinY
            for idx in sorted {
                moveLayer(at: idx, dx: 0, dy: currentY - document.layers[idx].frame.origin.y)
                currentY += document.layers[idx].frame.height + gap
            }
        }
    }

    func resetCropInsets() {
        cropTop = 0
        cropBottom = 0
        cropLeft = 0
        cropRight = 0
    }

    func cancelCrop() {
        resetCropInsets()
        croppingLayerID = nil
        selectedTool = .select
    }

    // MARK: - Image Resize

    func currentBasePixelSize() -> (width: Int, height: Int) {
        if let base = document.baseImage,
           let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return (max(1, cg.width), max(1, cg.height))
        }
        return (max(1, Int(document.contentSize.width.rounded())), max(1, Int(document.contentSize.height.rounded())))
    }

    func requestResizeImage() {
        guard document.baseImage != nil else {
            showStatus("크기를 조절할 이미지가 없습니다.")
            return
        }
        showResizeSheet = true
    }

    func applyImageResize(options: ImageResizeOptions) {
        guard let baseImage = document.baseImage,
              let cgBase = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            showStatus("크기를 조절할 이미지가 없습니다.")
            return
        }

        let srcW = max(1, cgBase.width)
        let srcH = max(1, cgBase.height)
        let dstW = max(1, options.targetPixelWidth)
        let dstH = max(1, options.targetPixelHeight)

        guard let resizedCG = ImageResizeService.resize(cgImage: cgBase, options: options) else {
            showStatus("이미지 크기 조절에 실패했습니다.")
            return
        }

        pushUndoSnapshot()

        let scaleX = CGFloat(dstW) / CGFloat(srcW)
        let scaleY = CGFloat(dstH) / CGFloat(srcH)
        let avgScale = (scaleX + scaleY) * 0.5

        let oldContent = document.contentSize
        let newContent = CGSize(
            width: max(1, (oldContent.width * scaleX).rounded()),
            height: max(1, (oldContent.height * scaleY).rounded())
        )
        let oldPad = document.totalPadding
        document.baseImage = NSImage(cgImage: resizedCG, size: NSSize(width: newContent.width, height: newContent.height))
        document.contentSize = newContent
        let newPad = document.totalPadding

        for i in document.layers.indices {
            let oldFrame = document.layers[i].frame
            let relX = oldFrame.origin.x - oldPad
            let relY = oldFrame.origin.y - oldPad
            document.layers[i].frame = CGRect(
                x: newPad + relX * scaleX,
                y: newPad + relY * scaleY,
                width: oldFrame.width * scaleX,
                height: oldFrame.height * scaleY
            )
            if let sp = document.layers[i].startPoint {
                document.layers[i].startPoint = CGPoint(
                    x: newPad + (sp.x - oldPad) * scaleX,
                    y: newPad + (sp.y - oldPad) * scaleY
                )
            }
            if let ep = document.layers[i].endPoint {
                document.layers[i].endPoint = CGPoint(
                    x: newPad + (ep.x - oldPad) * scaleX,
                    y: newPad + (ep.y - oldPad) * scaleY
                )
            }
            if let pts = document.layers[i].controlPoints {
                document.layers[i].controlPoints = pts.map {
                    CGPoint(
                        x: newPad + ($0.x - oldPad) * scaleX,
                        y: newPad + ($0.y - oldPad) * scaleY
                    )
                }
            }
            switch document.layers[i].content {
            case .shape(var props):
                props.strokeWidth = max(0.5, props.strokeWidth * Double(avgScale))
                document.layers[i].content = .shape(props)
            case .text(var props):
                props.fontSize = max(6, props.fontSize * Double(avgScale))
                props.strokeWidth = max(0, props.strokeWidth * Double(avgScale))
                document.layers[i].content = .text(props)
            default:
                break
            }
        }

        let upscalingLabel = options.isUpscaling(originalWidth: srcW, originalHeight: srcH) ? " · 업스케일: \(options.upscaleMode.label)" : ""
        showStatus("이미지 크기 조절 완료: \(dstW)×\(dstH) px\(upscalingLabel)")
    }

    func applyCrop() {
        // Branch 1: Crop selected image layer
        if let layerID = croppingLayerID,
           let idx = document.layers.firstIndex(where: { $0.id == layerID }),
           case .image(let layerImage, let border, let shadow) = document.layers[idx].content,
           let cgFull = layerImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let origFrame = document.layers[idx].frame
            let newW = origFrame.width - cropLeft - cropRight
            let newH = origFrame.height - cropTop - cropBottom
            guard newW >= 16, newH >= 16 else {
                showStatus("최소 크기는 16×16px 입니다.")
                return
            }

            let scaleX = CGFloat(cgFull.width) / max(1, origFrame.width)
            let scaleY = CGFloat(cgFull.height) / max(1, origFrame.height)
            let pixelRect = CGRect(
                x: cropLeft * scaleX,
                y: cropTop * scaleY,
                width: newW * scaleX,
                height: newH * scaleY
            ).intersection(CGRect(x: 0, y: 0, width: cgFull.width, height: cgFull.height))

            guard let croppedCG = cgFull.cropping(to: pixelRect) else {
                showStatus("자르기에 실패했습니다.")
                return
            }

            pushUndoSnapshot()
            let croppedImage = NSImage(cgImage: croppedCG, size: NSSize(width: newW, height: newH))
            document.layers[idx].content = .image(croppedImage, border: border, shadow: shadow)
            document.layers[idx].frame = CGRect(
                x: origFrame.minX + cropLeft,
                y: origFrame.minY + cropTop,
                width: newW,
                height: newH
            )
            resetCropInsets()
            croppingLayerID = nil
            selectedTool = .select
            showStatus("선택 이미지 자르기 완료 (\(Int(newW)) × \(Int(newH)) px)")
            return
        }

        // Branch 2: Crop base background image
        guard let baseImage = document.baseImage,
              let cgFull = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            cancelCrop()
            return
        }

        let contentW = document.contentSize.width
        let contentH = document.contentSize.height
        let newW = contentW - cropLeft - cropRight
        let newH = contentH - cropTop - cropBottom
        guard newW >= 16, newH >= 16 else {
            showStatus("최소 크기는 16×16px 입니다.")
            return
        }

        let scaleX = CGFloat(cgFull.width) / max(1, contentW)
        let scaleY = CGFloat(cgFull.height) / max(1, contentH)
        let pixelRect = CGRect(
            x: cropLeft * scaleX,
            y: cropTop * scaleY,
            width: newW * scaleX,
            height: newH * scaleY
        ).intersection(CGRect(x: 0, y: 0, width: cgFull.width, height: cgFull.height))

        guard let croppedCG = cgFull.cropping(to: pixelRect) else {
            showStatus("자르기에 실패했습니다.")
            return
        }

        pushUndoSnapshot()
        let croppedImage = NSImage(cgImage: croppedCG, size: NSSize(width: newW, height: newH))
        let oldPad = document.totalPadding
        document.baseImage = croppedImage
        document.contentSize = CGSize(width: newW, height: newH)
        let newPad = document.totalPadding
        let shiftX = (newPad - oldPad) - cropLeft
        let shiftY = (newPad - oldPad) - cropTop

        for i in document.layers.indices {
            document.layers[i].frame = document.layers[i].frame.offsetBy(dx: shiftX, dy: shiftY)
            if let sp = document.layers[i].startPoint {
                document.layers[i].startPoint = CGPoint(x: sp.x + shiftX, y: sp.y + shiftY)
            }
            if let ep = document.layers[i].endPoint {
                document.layers[i].endPoint = CGPoint(x: ep.x + shiftX, y: ep.y + shiftY)
            }
            if let pts = document.layers[i].controlPoints {
                document.layers[i].controlPoints = pts.map { CGPoint(x: $0.x + shiftX, y: $0.y + shiftY) }
            }
        }

        resetCropInsets()
        selectedTool = .select
        showStatus("이미지 자르기 완료 (\(Int(newW)) × \(Int(newH)) px)")
    }

    // MARK: - Canvas Size Expansion

    private func shiftAllLayers(dx: CGFloat, dy: CGFloat) {
        guard dx != 0 || dy != 0 else { return }
        for i in document.layers.indices {
            document.layers[i].frame = document.layers[i].frame.offsetBy(dx: dx, dy: dy)
            if let sp = document.layers[i].startPoint {
                document.layers[i].startPoint = CGPoint(x: sp.x + dx, y: sp.y + dy)
            }
            if let ep = document.layers[i].endPoint {
                document.layers[i].endPoint = CGPoint(x: ep.x + dx, y: ep.y + dy)
            }
            if let pts = document.layers[i].controlPoints {
                document.layers[i].controlPoints = pts.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
        }
    }

    func setCanvasExpansion(
        top: CGFloat? = nil,
        bottom: CGFloat? = nil,
        left: CGFloat? = nil,
        right: CGFloat? = nil,
        recordUndo: Bool = false
    ) {
        let old = document.canvasExpansion
        let newTop = max(0, (top ?? old.top).rounded())
        let newBottom = max(0, (bottom ?? old.bottom).rounded())
        let newLeft = max(0, (left ?? old.left).rounded())
        let newRight = max(0, (right ?? old.right).rounded())

        guard newTop != old.top || newBottom != old.bottom || newLeft != old.left || newRight != old.right else {
            return
        }

        if recordUndo {
            pushUndoSnapshot()
        }

        document.canvasExpansion.top = newTop
        document.canvasExpansion.bottom = newBottom
        document.canvasExpansion.left = newLeft
        document.canvasExpansion.right = newRight
        document.canvasExpansion.backgroundColor = .white
        shiftAllLayers(dx: newLeft - old.left, dy: newTop - old.top)
    }

    func setCanvasTargetPercent(widthPercent: Double? = nil, heightPercent: Double? = nil) {
        let orig = document.originalCanvasSize
        let targetW = widthPercent.map { orig.width * CGFloat(max(100, $0)) / 100.0 }
        let targetH = heightPercent.map { orig.height * CGFloat(max(100, $0)) / 100.0 }
        setCanvasTargetSize(width: targetW, height: targetH)
    }

    func expandCanvasToPercent(_ percent: Double) {
        let clamped = max(100, percent)
        setCanvasTargetPercent(widthPercent: clamped, heightPercent: clamped)
        let size = document.canvasSize
        showStatus("캔버스 확장됨 (\(Int(clamped))% · \(Int(size.width)) × \(Int(size.height)) px)")
    }

    func setCanvasExpansionPercent(
        top: Double? = nil,
        bottom: Double? = nil,
        left: Double? = nil,
        right: Double? = nil,
        recordUndo: Bool = false
    ) {
        let orig = document.originalCanvasSize
        setCanvasExpansion(
            top: top.map { orig.height * CGFloat(max(0, $0)) / 100.0 },
            bottom: bottom.map { orig.height * CGFloat(max(0, $0)) / 100.0 },
            left: left.map { orig.width * CGFloat(max(0, $0)) / 100.0 },
            right: right.map { orig.width * CGFloat(max(0, $0)) / 100.0 },
            recordUndo: recordUndo
        )
    }

    func finishExpand() {
        selectedTool = .select
    }

    func expandCanvasUniformly(by amount: CGFloat) {
        guard amount > 0 else { return }
        let old = document.canvasExpansion
        setCanvasExpansion(
            top: old.top + amount,
            bottom: old.bottom + amount,
            left: old.left + amount,
            right: old.right + amount,
            recordUndo: true
        )
        let size = document.canvasSize
        showStatus("캔버스 확장됨 (\(Int(size.width)) × \(Int(size.height)) px)")
    }

    func setCanvasTargetSize(width: CGFloat? = nil, height: CGFloat? = nil) {
        let orig = document.originalCanvasSize
        var newLeft: CGFloat?
        var newRight: CGFloat?
        var newTop: CGFloat?
        var newBottom: CGFloat?

        if let width {
            let extraW = max(0, width.rounded() - orig.width.rounded())
            let half = floor(extraW / 2)
            newLeft = half
            newRight = extraW - half
        }
        if let height {
            let extraH = max(0, height.rounded() - orig.height.rounded())
            let half = floor(extraH / 2)
            newTop = half
            newBottom = extraH - half
        }

        setCanvasExpansion(
            top: newTop,
            bottom: newBottom,
            left: newLeft,
            right: newRight,
            recordUndo: true
        )
    }

    func setCanvasExpansionBackgroundColor(_ color: CodableColor) {
        document.canvasExpansion.backgroundColor = color
    }

    func resetCanvasExpansion() {
        guard document.canvasExpansion.isExpanded else { return }
        setCanvasExpansion(top: 0, bottom: 0, left: 0, right: 0, recordUndo: true)
        centerCanvasTrigger += 1
        let size = document.canvasSize
        showStatus("캔버스를 원본 크기로 되돌렸습니다 (\(Int(size.width)) × \(Int(size.height)) px)")
    }

    // MARK: - Subject Segmentation & Background Removal

    func beginSubjectSegmentation(forLayerID explicitLayerID: UUID? = nil, regionOfInterest: CGRect? = nil) {
        subjectAnalysisTask?.cancel()
        subjectAnalysisTask = nil
        croppingLayerID = nil
        resetCropInsets()

        let targetLayerID: UUID?
        let targetImage: NSImage?

        if let explicitID = explicitLayerID,
           let layer = document.layers.first(where: { $0.id == explicitID }),
           case .image(let img, _, _) = layer.content {
            targetLayerID = explicitID
            targetImage = img
        } else if selectedLayerIDs.count == 1,
                  let layer = primarySelectedLayer,
                  case .image(let img, _, _) = layer.content {
            targetLayerID = layer.id
            targetImage = img
        } else if let base = document.baseImage {
            targetLayerID = nil
            targetImage = base
            selectedLayerIDs.removeAll()
        } else {
            showStatus("배경을 제거할 이미지가 없습니다.")
            return
        }

        guard let imageToAnalyze = targetImage else {
            showStatus("배경을 제거할 이미지가 없습니다.")
            return
        }

        subjectTargetLayerID = targetLayerID
        subjectResult = nil
        selectedSubjectInstances = []
        hoveredSubjectInstance = nil
        subjectOverlayImage = nil
        subjectLivePreviewImage = nil
        subjectErrorMessage = nil
        subjectRefinement = .default
        subjectBrushStrokes = []
        subjectEditMode = .select
        subjectShowCutoutPreview = false
        isAnalyzingSubjects = true
        selectedTool = .removeBackground
        showStatus(regionOfInterest != nil ? "지정한 범위에서 개체를 다시 인식하는 중..." : "이미지에서 개체를 인식하는 중...")

        subjectAnalysisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await SubjectSegmentationService.analyzeSubjects(
                    in: imageToAnalyze,
                    targetLayerID: targetLayerID,
                    regionOfInterest: regionOfInterest
                )
                guard !Task.isCancelled else { return }
                self.isAnalyzingSubjects = false
                self.subjectResult = result
                self.selectedSubjectInstances = []
                self.hoveredSubjectInstance = nil
                self.subjectErrorMessage = nil
                self.refreshSubjectVisuals()
                let count = result.instanceIDs.count
                self.showStatus("개체 \(count)개를 인식했습니다. 원하는 개체를 선택한 뒤 배경 제거 또는 복사(⌘C)를 실행하세요.")
            } catch {
                guard !Task.isCancelled else { return }
                self.isAnalyzingSubjects = false
                self.subjectResult = nil
                self.selectedSubjectInstances = []
                self.subjectOverlayImage = nil
                self.subjectLivePreviewImage = nil
                self.subjectErrorMessage = error.localizedDescription
                self.showStatus(error.localizedDescription)
            }
        }
    }

    func reanalyzeSubjects(regionOfInterest: CGRect?) {
        beginSubjectSegmentation(forLayerID: subjectTargetLayerID, regionOfInterest: regionOfInterest)
    }

    func cancelSubjectSegmentation(returnToSelect: Bool = true) {
        subjectAnalysisTask?.cancel()
        subjectAnalysisTask = nil
        isAnalyzingSubjects = false
        subjectTargetLayerID = nil
        subjectResult = nil
        selectedSubjectInstances.removeAll()
        hoveredSubjectInstance = nil
        subjectOverlayImage = nil
        subjectLivePreviewImage = nil
        subjectErrorMessage = nil
        subjectRefinement = .default
        subjectBrushStrokes.removeAll()
        subjectEditMode = .select
        if returnToSelect && selectedTool == .removeBackground {
            selectedTool = .select
        }
    }

    func setHoveredSubjectInstance(_ instanceID: Int?) {
        guard hoveredSubjectInstance != instanceID else { return }
        hoveredSubjectInstance = instanceID
        refreshSubjectOverlayOnly()
    }

    func selectSubjectInstance(_ instanceID: Int, additive: Bool) {
        guard let result = subjectResult, result.instanceIDs.contains(instanceID) else { return }
        if selectedSubjectInstances.contains(instanceID) {
            selectedSubjectInstances.remove(instanceID)
        } else {
            selectedSubjectInstances.insert(instanceID)
        }
        refreshSubjectVisuals()
    }

    func toggleSubjectInstanceChip(_ instanceID: Int) {
        guard let result = subjectResult, result.instanceIDs.contains(instanceID) else { return }
        if selectedSubjectInstances.contains(instanceID) {
            selectedSubjectInstances.remove(instanceID)
        } else {
            selectedSubjectInstances.insert(instanceID)
        }
        refreshSubjectVisuals()
    }

    func selectAllSubjectInstances() {
        guard let result = subjectResult else { return }
        selectedSubjectInstances = Set(result.instanceIDs)
        refreshSubjectVisuals()
        showStatus("인식된 개체 \(selectedSubjectInstances.count)개를 모두 선택했습니다.")
    }

    func updateSubjectRefinement(_ mutate: (inout SubjectMaskRefinement) -> Void) {
        mutate(&subjectRefinement)
        if !subjectShowCutoutPreview {
            subjectShowCutoutPreview = true
        }
        refreshSubjectLivePreviewOnly()
    }

    func setSubjectShowCutoutPreview(_ show: Bool) {
        guard subjectShowCutoutPreview != show else { return }
        subjectShowCutoutPreview = show
        refreshSubjectVisuals()
    }

    func beginSubjectBrushStroke(atNormalizedPoint pt: CGPoint, isErase: Bool) {
        let targetW = max(1, subjectTargetRect.width)
        let radiusNorm = CGFloat(subjectBrushSize / 2.0) / targetW
        let stroke = SubjectBrushStroke(isErase: isErase, radiusNormalized: radiusNorm, points: [pt])
        subjectBrushStrokes.append(stroke)
        if !subjectShowCutoutPreview {
            subjectShowCutoutPreview = true
        }
        refreshSubjectLivePreviewOnly()
    }

    func appendSubjectBrushPoint(_ pt: CGPoint) {
        guard !subjectBrushStrokes.isEmpty else { return }
        subjectBrushStrokes[subjectBrushStrokes.count - 1].points.append(pt)
        refreshSubjectLivePreviewOnly()
    }

    func undoLastSubjectBrushStroke() {
        guard !subjectBrushStrokes.isEmpty else { return }
        subjectBrushStrokes.removeLast()
        refreshSubjectLivePreviewOnly()
        showStatus("마지막 브러시 보정을 되돌렸습니다.")
    }

    func resetSubjectRefinements() {
        subjectRefinement = .default
        subjectBrushStrokes.removeAll()
        refreshSubjectVisuals()
        showStatus("경계 및 브러시 보정을 초기화했습니다.")
    }

    private func refreshSubjectOverlayOnly() {
        guard let result = subjectResult else {
            subjectOverlayImage = nil
            return
        }
        subjectOverlayImage = SubjectSegmentationService.buildOverlayImage(
            for: result,
            selectedInstances: selectedSubjectInstances,
            hoveredInstance: hoveredSubjectInstance
        )
    }

    private func refreshSubjectLivePreviewOnly() {
        guard let result = subjectResult else {
            subjectLivePreviewImage = nil
            return
        }
        subjectLivePreviewImage = SubjectSegmentationService.buildLiveCutoutPreview(
            from: result,
            instances: selectedSubjectInstances,
            refinement: subjectRefinement,
            brushStrokes: subjectBrushStrokes
        )
    }

    private func refreshSubjectVisuals() {
        refreshSubjectOverlayOnly()
        if subjectShowCutoutPreview {
            refreshSubjectLivePreviewOnly()
        } else {
            subjectLivePreviewImage = nil
        }
    }

    private var hasActiveSubjectSelection: Bool {
        !selectedSubjectInstances.isEmpty || subjectBrushStrokes.contains(where: { !$0.isErase })
    }

    func copySelectedSubjectsToClipboard() {
        guard let result = subjectResult else { return }
        guard hasActiveSubjectSelection else {
            showStatus("복사할 개체를 하나 이상 선택하세요.")
            return
        }
        guard let extracted = SubjectSegmentationService.extractImage(
            from: result,
            instances: selectedSubjectInstances,
            refinement: subjectRefinement,
            brushStrokes: subjectBrushStrokes,
            trimToBounds: true
        ) else {
            showStatus("선택한 개체를 추출하지 못했습니다.")
            return
        }
        copiedLayers.removeAll()
        copiedLayersPasteboardChangeCount = nil
        ExportService.copyImageToClipboard(extracted.image)
        refreshClipboardImageState(force: true)
        showStatus("선택한 개체를 투명 PNG로 클립보드에 복사했습니다.")
    }

    func applySubjectBackgroundRemoval() {
        guard let result = subjectResult else { return }
        guard hasActiveSubjectSelection else {
            showStatus("남길 개체를 하나 이상 선택하세요.")
            return
        }
        guard let extracted = SubjectSegmentationService.extractImage(
            from: result,
            instances: selectedSubjectInstances,
            refinement: subjectRefinement,
            brushStrokes: subjectBrushStrokes,
            trimToBounds: subjectTrimAfterRemoval
        ) else {
            showStatus("배경 제거에 실패했습니다.")
            return
        }

        pushUndoSnapshot()

        if let layerID = result.targetLayerID,
           let idx = document.layers.firstIndex(where: { $0.id == layerID }),
           case .image(_, let border, let shadow) = document.layers[idx].content {
            let oldFrame = document.layers[idx].frame
            if subjectTrimAfterRemoval {
                let norm = extracted.normalizedCropRect
                let newFrame = CGRect(
                    x: oldFrame.minX + norm.minX * oldFrame.width,
                    y: oldFrame.minY + norm.minY * oldFrame.height,
                    width: max(16, norm.width * oldFrame.width),
                    height: max(16, norm.height * oldFrame.height)
                )
                document.layers[idx].frame = newFrame
            }
            document.layers[idx].content = .image(extracted.image, border: border, shadow: shadow)
            selectedLayerIDs = [layerID]
            cancelSubjectSegmentation(returnToSelect: true)
            showStatus("선택 이미지의 배경을 제거했습니다.")
        } else {
            let oldBaseRect = document.baseContentRect
            let oldPad = document.totalPadding
            document.baseImage = extracted.image
            if subjectTrimAfterRemoval {
                let norm = extracted.normalizedCropRect
                let dx = norm.minX * oldBaseRect.width
                let dy = norm.minY * oldBaseRect.height
                document.contentSize = extracted.image.size
                document.canvasExpansion = .none
                let newPad = document.totalPadding
                shiftAllLayers(
                    dx: -(dx + (oldBaseRect.minX - oldPad)) + (newPad - oldPad),
                    dy: -(dy + (oldBaseRect.minY - oldPad)) + (newPad - oldPad)
                )
            }
            if settings.model.canvasBackground == .white {
                settings.model.canvasBackground = .darkTransparent
            }
            cancelSubjectSegmentation(returnToSelect: true)
            showStatus("배경을 제거했습니다. (투명 PNG 유지)")
        }
    }

    func extractSelectedSubjectsAsLayer() {
        guard let result = subjectResult else { return }
        guard hasActiveSubjectSelection else {
            showStatus("추출할 개체를 하나 이상 선택하세요.")
            return
        }
        guard let extracted = SubjectSegmentationService.extractImage(
            from: result,
            instances: selectedSubjectInstances,
            refinement: subjectRefinement,
            brushStrokes: subjectBrushStrokes,
            trimToBounds: true
        ) else {
            showStatus("개체 추출에 실패했습니다.")
            return
        }

        let targetRect = subjectTargetRect
        let norm = extracted.normalizedCropRect
        let layerFrame = CGRect(
            x: targetRect.minX + norm.minX * targetRect.width,
            y: targetRect.minY + norm.minY * targetRect.height,
            width: max(16, norm.width * targetRect.width),
            height: max(16, norm.height * targetRect.height)
        )

        pushUndoSnapshot()
        let newLayer = CanvasLayer(
            frame: layerFrame,
            rotation: 0,
            opacity: 1.0,
            content: .image(extracted.image, border: .none, shadow: .none)
        )
        document.layers.append(newLayer)
        selectedLayerIDs = [newLayer.id]
        cancelSubjectSegmentation(returnToSelect: true)
        showStatus("선택한 개체를 새 레이어로 추출했습니다.")
    }

    // MARK: - Copy / Cut / Paste & Save

    func selectAllLayers() {
        if selectedTool == .removeBackground, subjectResult != nil {
            selectAllSubjectInstances()
            return
        }
        guard !document.layers.isEmpty else { return }
        selectedLayerIDs = Set(document.layers.map(\.id))
        selectedTool = .select
        showStatus("개체 \(selectedLayerIDs.count)개를 모두 선택했습니다.")
    }

    func copyAction() {
        if selectedTool == .removeBackground, subjectResult != nil {
            copySelectedSubjectsToClipboard()
            return
        }
        if selectedTool == .marquee, hasActiveMarqueeSelection {
            copyActiveMarqueeToClipboard()
            return
        }
        if !selectedLayerIDs.isEmpty {
            copiedLayers = document.layers.filter { selectedLayerIDs.contains($0.id) }
            if let rendered = CanvasRenderer.renderSelectedLayers(selectedLayerIDs, in: document, scale: 1.0) {
                ExportService.copyImageToClipboard(rendered)
                refreshClipboardImageState(force: true)
            }
            copiedLayersPasteboardChangeCount = NSPasteboard.general.changeCount
            showStatus("선택 개체 \(copiedLayers.count)개가 복사되었습니다.")
        } else {
            copiedLayers.removeAll()
            copiedLayersPasteboardChangeCount = nil
            ExportService.copyToClipboard(document: document, settings: settings)
            refreshClipboardImageState(force: true)
            showStatus("현재 캔버스가 클립보드에 복사되었습니다.")
        }
    }

    func cutSelectedLayers() {
        guard !selectedLayerIDs.isEmpty else { return }
        copiedLayers = document.layers.filter { selectedLayerIDs.contains($0.id) }
        if let rendered = CanvasRenderer.renderSelectedLayers(selectedLayerIDs, in: document, scale: 1.0) {
            ExportService.copyImageToClipboard(rendered)
            refreshClipboardImageState(force: true)
        }
        copiedLayersPasteboardChangeCount = NSPasteboard.general.changeCount
        let count = copiedLayers.count
        deleteSelectedLayers()
        showStatus("선택 개체 \(count)개를 잘라냈습니다.")
    }

    private func clonedLayer(_ layer: CanvasLayer, dx: CGFloat, dy: CGFloat, groupID: UUID? = nil) -> CanvasLayer {
        CanvasLayer(
            groupID: groupID,
            frame: layer.frame.offsetBy(dx: dx, dy: dy),
            startPoint: layer.startPoint.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
            endPoint: layer.endPoint.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
            controlPoints: layer.controlPoints?.map { CGPoint(x: $0.x + dx, y: $0.y + dy) },
            handleOffsets: layer.handleOffsets,
            rotation: layer.rotation,
            opacity: layer.opacity,
            content: layer.content
        )
    }

    private func preferredPasteOrigin(forSize size: CGSize, explicitTarget: CGPoint? = nil) -> CGPoint {
        let canvasBounds = CGRect(origin: .zero, size: document.canvasSize)

        let rawOrigin: CGPoint
        if let explicitTarget {
            rawOrigin = CGPoint(x: explicitTarget.x - size.width / 2, y: explicitTarget.y - size.height / 2)
        } else if !selectedLayerIDs.isEmpty,
                  let first = document.layers.first(where: { selectedLayerIDs.contains($0.id) }) {
            let union = document.layers
                .filter { selectedLayerIDs.contains($0.id) }
                .dropFirst()
                .reduce(first.frame) { $0.union($1.frame) }
            // Slightly overlap top-right corner of the selected object(s)
            let overlapX = min(24, max(8, size.width * 0.2))
            let overlapY = min(24, max(8, size.height * 0.2))
            rawOrigin = CGPoint(
                x: union.maxX - overlapX,
                y: union.minY - (size.height - overlapY)
            )
        } else if let vis = visibleDocumentRectProvider?() {
            let effectiveVis = vis.intersection(canvasBounds)
            let centerRect = (!effectiveVis.isNull && effectiveVis.width > 1 && effectiveVis.height > 1) ? effectiveVis : canvasBounds
            rawOrigin = CGPoint(
                x: centerRect.midX - size.width / 2,
                y: centerRect.midY - size.height / 2
            )
        } else {
            rawOrigin = CGPoint(
                x: document.canvasSize.width / 2 - size.width / 2,
                y: document.canvasSize.height / 2 - size.height / 2
            )
        }

        let clampRect: CGRect
        if explicitTarget == nil, let vis = visibleDocumentRectProvider?() {
            let inter = vis.intersection(canvasBounds)
            clampRect = (!inter.isNull && inter.width >= size.width && inter.height >= size.height) ? inter : canvasBounds
        } else {
            clampRect = canvasBounds
        }

        let maxX = max(clampRect.minX, clampRect.maxX - size.width)
        let maxY = max(clampRect.minY, clampRect.maxY - size.height)
        return CGPoint(
            x: min(max(rawOrigin.x, clampRect.minX), maxX),
            y: min(max(rawOrigin.y, clampRect.minY), maxY)
        )
    }

    func pasteAction(at targetPoint: CGPoint? = nil) {
        // Prefer pasting in-app copied layers if present and system clipboard hasn't changed externally
        if canPasteLayers {
            pushUndoSnapshot()
            let dx: CGFloat
            let dy: CGFloat
            if let first = copiedLayers.first {
                let unionRect = copiedLayers.dropFirst().reduce(first.frame) { $0.union($1.frame) }
                let desiredOrigin = preferredPasteOrigin(forSize: unionRect.size, explicitTarget: targetPoint)
                dx = desiredOrigin.x - unionRect.minX
                dy = desiredOrigin.y - unionRect.minY
            } else {
                dx = 20
                dy = 20
            }

            var newIDs: Set<UUID> = []
            var nextCopied: [CanvasLayer] = []
            var groupIDMap: [UUID: UUID] = [:]
            for layer in copiedLayers {
                let mappedGroupID: UUID? = layer.groupID.map { oldGID in
                    if let existing = groupIDMap[oldGID] { return existing }
                    let fresh = UUID()
                    groupIDMap[oldGID] = fresh
                    return fresh
                }
                let copy = clonedLayer(layer, dx: dx, dy: dy, groupID: mappedGroupID)
                document.layers.append(copy)
                newIDs.insert(copy.id)
                nextCopied.append(copy)
            }
            copiedLayers = nextCopied
            selectedLayerIDs = newIDs
            selectedTool = .select
            showStatus("개체 \(newIDs.count)개를 붙여넣었습니다.")
            return
        }

        // Otherwise check system clipboard for an image
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb) {
            pushUndoSnapshot()
            if document.baseImage == nil {
                var newDoc = CanvasDocument(contentSize: image.size, baseImage: image)
                newDoc.baseShadow = settings.model.defaultWindowShadow
                newDoc.baseBorder = settings.model.defaultRegionBorder
                newDoc.showWatermark = false
                document = newDoc
            } else {
                let baseW = max(200, document.contentSize.width)
                let targetW = min(image.size.width, baseW * 0.7)
                let ratio = image.size.height / max(1, image.size.width)
                let size = CGSize(width: max(40, targetW), height: max(40, targetW * ratio))
                let origin = preferredPasteOrigin(forSize: size, explicitTarget: targetPoint)
                let layer = CanvasLayer(
                    frame: CGRect(origin: origin, size: size),
                    content: .image(image, border: .none, shadow: .none)
                )
                document.layers.append(layer)
                selectedLayerIDs = [layer.id]
                selectedTool = .select
            }
            showStatus("클립보드 이미지를 붙여넣었습니다.")
        }
    }

    func copyToClipboard() {
        ExportService.copyToClipboard(document: document, settings: settings)
        showStatus("클립보드에 복사되었습니다 (투명도 유지 PNG).")
    }

    func saveAs(format: ExportImageFormat? = nil) {
        ExportService.saveWithPanel(document: document, settings: settings, preferredFormat: format)
    }

    func printDocument() {
        guard hasContent else {
            showStatus("인쇄할 이미지가 없습니다.")
            return
        }
        ExportService.printDocument(document: document, settings: settings)
    }

    @discardableResult
    func saveSelectedLayersAsPNG() -> Bool {
        guard !selectedLayerIDs.isEmpty else {
            showStatus("저장할 개체가 선택되지 않았습니다.")
            return false
        }
        let saved = ExportService.saveSelectedLayersAsPNG(
            layerIDs: selectedLayerIDs,
            document: document,
            settings: settings
        )
        if saved {
            showStatus("선택한 개체를 PNG 이미지로 저장했습니다.")
        }
        return saved
    }

    @discardableResult
    func registerSelectedLayersAsCustomIcon(layerIDs: Set<UUID>? = nil) -> CustomIconItem? {
        let targetIDs = layerIDs ?? selectedLayerIDs
        let selectedLayers = document.layers.filter { targetIDs.contains($0.id) }
        guard !selectedLayers.isEmpty else {
            showStatus("등록할 개체가 선택되지 않았습니다.")
            return nil
        }
        let union = selectedLayers.dropFirst().reduce(selectedLayers[0].frame) { $0.union($1.frame) }
        let renderScale: CGFloat = max(union.width, union.height) <= 1024 ? 2.0 : 1.0
        guard let rendered = CanvasRenderer.renderSelectedLayers(targetIDs, in: document, scale: renderScale) else {
            showStatus("선택한 개체를 아이콘으로 변환하지 못했습니다.")
            return nil
        }

        let baseName = selectedLayers.count == 1 ? selectedLayers[0].displayName : "선택 개체"
        let existingNames = Set(iconStore.items.map(\.name))
        var candidate = baseName
        var suffix = 2
        while existingNames.contains(candidate) {
            candidate = "\(baseName) \(suffix)"
            suffix += 1
        }

        guard let item = iconStore.registerIcon(image: rendered, name: candidate) else {
            showStatus("사용자 아이콘 등록에 실패했습니다.")
            return nil
        }
        activeCustomIconID = item.id
        showStatus("'\(item.name)'을(를) 사용자 아이콘으로 등록했습니다.")
        return item
    }

    // MARK: - Project Save / Load (.dami)

    @discardableResult
    func saveProject() -> Bool {
        guard hasContent else {
            showStatus("저장할 작업 내용이 없습니다.")
            return false
        }
        if let existingURL = currentProjectURL {
            return writeProject(to: existingURL)
        }
        return saveProjectAs()
    }

    @discardableResult
    func saveProjectAs() -> Bool {
        guard hasContent else {
            showStatus("저장할 작업 내용이 없습니다.")
            return false
        }
        guard let targetURL = ProjectService.presentSavePanel(
            settings: settings,
            suggestedURL: currentProjectURL
        ) else {
            return false
        }
        return writeProject(to: targetURL)
    }

    private func writeProject(to url: URL) -> Bool {
        do {
            try ProjectService.saveProject(
                document: document,
                nextStampNumber: nextStampNumber,
                to: url
            )
            currentProjectURL = url
            hasUnsavedProjectChanges = false
            RecentProjectsStore.shared.record(
                url: url,
                document: document,
                watermark: settings.model.watermark
            )
            showStatus("프로젝트 저장됨: \(url.lastPathComponent)")
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "프로젝트 저장 실패"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "확인")
            alert.runModal()
            return false
        }
    }

    func openProject() {
        if let onRequestShowOpenProject {
            onRequestShowOpenProject()
        } else {
            _ = openProjectFromPanel()
        }
    }

    @discardableResult
    func openProjectFromPanel() -> Bool {
        guard let url = ProjectService.presentOpenPanel(settings: settings) else { return false }
        return openProject(from: url)
    }

    @discardableResult
    func openProject(from url: URL) -> Bool {
        do {
            let loaded = try ProjectService.loadProject(from: url)
            isSuppressingDirtyTracking = true
            document = loaded.document
            hasUnsavedProjectChanges = false
            isSuppressingDirtyTracking = false
            nextStampNumber = loaded.nextStampNumber
            currentProjectURL = url
            selectedLayerIDs.removeAll()
            croppingLayerID = nil
            resetCropInsets()
            selectedTool = .select
            curvedArrowEditMode = .move
            zoom = 1.0
            undoStack.removeAll()
            redoStack.removeAll()
            copiedLayers.removeAll()
            copiedLayersPasteboardChangeCount = nil
            centerCanvasTrigger += 1
            RecentProjectsStore.shared.record(
                url: url,
                document: document,
                watermark: settings.model.watermark
            )
            onRequestShowEditor?()
            NSApp.activate(ignoringOtherApps: true)
            showStatus("프로젝트를 불러왔습니다: \(url.lastPathComponent)")
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "프로젝트 불러오기 실패"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "확인")
            alert.runModal()
            return false
        }
    }

    func showStatus(_ message: String) {
        statusMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self.statusMessage == message {
                self.statusMessage = ""
            }
        }
    }
}
