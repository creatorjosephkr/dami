import ScreenCaptureKit
import SwiftUI

struct MainEditorView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var recentProjects = RecentProjectsStore.shared
    @State private var showStampSidebar = true
    @State private var canvasViewportSize: CGSize = .zero
    @State private var hoveredTool: ToolKind?
    @State private var isHoveringSidebarToggle = false
    @State private var isHoveringUndo = false
    @State private var isHoveringRedo = false
    @State private var showSponsorSheet = false

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            HStack(spacing: 0) {
                if showStampSidebar {
                    StampPanelView(viewModel: viewModel)
                        .frame(width: 136)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(theme.panelBackground)
                    Divider()
                }

                // Center canvas area
                GeometryReader { geo in
                    ZStack(alignment: .bottom) {
                        if viewModel.document.baseImage == nil && viewModel.document.layers.isEmpty {
                            emptyStateView
                                .frame(width: geo.size.width, height: geo.size.height)
                                .background(theme.emptyCanvasBackground)
                        } else {
                            CanvasEditorView(viewModel: viewModel)
                                .cornerRadius(8)
                                .padding(8)
                        }

                        if viewModel.selectedTool == .polyline {
                            VStack {
                                Text("command 키를 누른 상태에서 그리다가 command 키를 놓으면 완료됩니다.")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .background(Color(red: 1.0, green: 161.0 / 255.0, blue: 0.0))
                                    .cornerRadius(12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Color.black, lineWidth: 1.5)
                                    )
                                    .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 4)
                                    .padding(.top, 14)
                                Spacer()
                            }
                            .allowsHitTesting(false)
                        }

                        if viewModel.selectedTool == .mosaic {
                            VStack(spacing: 6) {
                                HStack(spacing: 4) {
                                    ForEach(MosaicSelectionMode.allCases) { mode in
                                        let isSelected = viewModel.activeMosaicSelectionMode == mode
                                        Button {
                                            viewModel.activeMosaicSelectionMode = mode
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: mode.systemImage)
                                                    .font(.system(size: 12, weight: .semibold))
                                                Text(mode.displayName)
                                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                            }
                                            .foregroundColor(isSelected ? .white : theme.primaryText)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(isSelected ? theme.accent : Color.clear)
                                            .cornerRadius(8)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(4)
                                .background(.ultraThinMaterial)
                                .cornerRadius(11)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .stroke(theme.border.opacity(0.8), lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 3)

                                if viewModel.activeMosaicSelectionMode == .lasso || viewModel.activeMosaicSelectionMode == .polygonalLasso {
                                    Text(
                                        viewModel.activeMosaicSelectionMode == .lasso
                                        ? "드래그하여 자유 영역 지정 · 선택 도구로 앵커 포인트 이동 가능"
                                        : "클릭: 꼭짓점 추가 (⇧ 45°) · 시작점 클릭/더블클릭/Enter: 완료 · Delete: 되돌리기 · ESC: 취소"
                                    )
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.72))
                                    .cornerRadius(10)
                                    .allowsHitTesting(false)
                                }
                                Spacer()
                            }
                            .padding(.top, 12)
                        }

                        if viewModel.selectedTool == .removeBackground {
                            VStack(spacing: 6) {
                                HStack(spacing: 6) {
                                    if viewModel.isAnalyzingSubjects {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("개체를 인식하는 중...")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(theme.primaryText)
                                    } else if viewModel.subjectResult != nil {
                                        // Quick mode buttons: Select / Erase / Restore / ROI
                                        HStack(spacing: 3) {
                                            ForEach(SubjectEditMode.allCases) { mode in
                                                let active = viewModel.subjectEditMode == mode
                                                Button {
                                                    viewModel.subjectEditMode = mode
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: mode.systemImage)
                                                            .font(.system(size: 11, weight: .semibold))
                                                        Text(mode.displayName)
                                                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                                                    }
                                                    .foregroundColor(active ? .white : theme.primaryText)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 5)
                                                    .background(active ? theme.accent : Color.clear)
                                                    .cornerRadius(7)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(2)
                                        .background(theme.buttonBackground.opacity(0.65))
                                        .cornerRadius(8)

                                        Divider().frame(height: 18)

                                        Button {
                                            viewModel.setSubjectShowCutoutPreview(!viewModel.subjectShowCutoutPreview)
                                        } label: {
                                            Image(systemName: viewModel.subjectShowCutoutPreview ? "checkerboard.rectangle" : "eye")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(viewModel.subjectShowCutoutPreview ? theme.accent : theme.primaryText)
                                                .frame(width: 26, height: 26)
                                                .background(theme.buttonBackground)
                                                .cornerRadius(7)
                                        }
                                        .buttonStyle(.plain)
                                        .help(viewModel.subjectShowCutoutPreview ? "투명 미리보기 켜짐 (클릭: 오버레이 보기)" : "오버레이 보기 (클릭: 투명 미리보기)")

                                        let hasSelection = !viewModel.selectedSubjectInstances.isEmpty || viewModel.subjectBrushStrokes.contains(where: { !$0.isErase })

                                        Button {
                                            viewModel.copySelectedSubjectsToClipboard()
                                        } label: {
                                            Label("복사", systemImage: "doc.on.doc")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(theme.primaryText)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 6)
                                                .background(theme.buttonBackground)
                                                .cornerRadius(8)
                                                .opacity(hasSelection ? 1.0 : 0.45)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(!hasSelection)
                                        .help("선택한 개체만 투명 PNG로 클립보드 복사 (⌘C)")

                                        Button {
                                            viewModel.applySubjectBackgroundRemoval()
                                        } label: {
                                            Label("배경 제거", systemImage: "wand.and.stars")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(theme.accent)
                                                .cornerRadius(8)
                                                .opacity(hasSelection ? 1.0 : 0.45)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(!hasSelection)
                                        .help("선택한 개체만 남기고 배경 삭제 (Enter)")

                                        Button {
                                            viewModel.extractSelectedSubjectsAsLayer()
                                        } label: {
                                            Label("추출", systemImage: "square.on.square")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(theme.primaryText)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 6)
                                                .background(theme.buttonBackground)
                                                .cornerRadius(8)
                                                .opacity(hasSelection ? 1.0 : 0.45)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(!hasSelection)
                                        .help("선택한 개체를 새 이미지 레이어로 분리")

                                        if viewModel.subjectEditMode == .select {
                                            Button {
                                                viewModel.selectAllSubjectInstances()
                                            } label: {
                                                Text("전체 선택")
                                                    .font(.system(size: 11, weight: .medium))
                                                    .foregroundColor(theme.primaryText)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 6)
                                                    .background(theme.buttonBackground)
                                                    .cornerRadius(8)
                                            }
                                            .buttonStyle(.plain)
                                            .help("인식된 모든 개체 선택 (⌘A)")
                                        }
                                    } else if let err = viewModel.subjectErrorMessage {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundColor(.orange)
                                        Text(err)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(theme.primaryText)
                                    }

                                    Button {
                                        viewModel.cancelSubjectSegmentation(returnToSelect: true)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.secondary)
                                            .frame(width: 24, height: 24)
                                            .background(theme.buttonBackground.opacity(0.7))
                                            .cornerRadius(6)
                                    }
                                    .buttonStyle(.plain)
                                    .help("닫기 (ESC)")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.ultraThinMaterial)
                                .cornerRadius(11)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .stroke(theme.border.opacity(0.8), lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 3)

                                if viewModel.subjectResult != nil {
                                    Text({
                                        switch viewModel.subjectEditMode {
                                        case .select:
                                            return "개체를 클릭해 선택/해제 · 더블클릭: 바로 복사 · 선택 후 배경 제거(Enter) 또는 복사(⌘C)"
                                        case .erase:
                                            return "드래그: 지저분한 배경 지우기 · [ / ]: 브러시 크기 · Delete: 브러시 되돌리기"
                                        case .restore:
                                            return "드래그: 잘린 개체 부분 복원 · [ / ]: 브러시 크기 · Delete: 브러시 되돌리기"
                                        case .roi:
                                            return "원하는 영역을 드래그하면 해당 범위 안에서 개체를 정밀하게 다시 인식합니다"
                                        }
                                    }())
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(Color.black.opacity(0.72))
                                        .cornerRadius(10)
                                        .allowsHitTesting(false)
                                }
                                Spacer()
                            }
                            .padding(.top, 12)
                        }

                        if !viewModel.statusMessage.isEmpty {
                            Text(viewModel.statusMessage)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.75))
                                .cornerRadius(14)
                                .padding(.bottom, 14)
                                .allowsHitTesting(false)
                        }
                    }
                    .onAppear { canvasViewportSize = geo.size }
                    .onChange(of: geo.size) { _, newSize in canvasViewportSize = newSize }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                InspectorView(viewModel: viewModel)
            }
        }
        .background(theme.windowBackground)
        .background(AccentScrollApplier(accentColor: theme.accent))
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .sheet(isPresented: $viewModel.showDisplayPicker) {
            displayPickerSheet
        }
        .sheet(isPresented: $viewModel.showResizeSheet) {
            ImageResizeSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showNewCanvasSheet) {
            NewCanvasSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $showSponsorSheet) {
            SponsorSheetView()
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 4) {
            // Sponsor button (leftmost before Capture menu)
            Button {
                showSponsorSheet = true
            } label: {
                if let sponImg = SponsorAssets.image(named: "spon.svg") {
                    Image(nsImage: sponImg)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundColor(theme.primaryText)
                        .frame(width: 24, height: 24)
                        .frame(width: 32, height: 32)
                        .background(theme.buttonBackground.opacity(0.6))
                        .cornerRadius(6)
                } else {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 16))
                        .foregroundColor(theme.coralAccent)
                        .frame(width: 32, height: 32)
                        .background(theme.buttonBackground.opacity(0.6))
                        .cornerRadius(6)
                }
            }
            .buttonStyle(.plain)
            .help("후원하기")

            Divider().frame(height: 18)

            // Capture buttons
            Menu {
                Button("전체 화면 캡처") { viewModel.startFullScreenCaptureFlow(append: false) }
                Button("사각형 영역 캡처") { viewModel.startRegionCapture(append: false) }
                Button("창 캡처") { viewModel.startWindowCapture(append: false) }
                Divider()
                Button("현재 화면에 영역 추가 캡처") { viewModel.startRegionCapture(append: true) }
                Button("현재 화면에 창 추가 캡처") { viewModel.startWindowCapture(append: true) }
                Button("이미지 파일 불러오기...") { viewModel.importImageLayer() }
            } label: {
                Label("캡처", systemImage: "camera.viewfinder")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                viewModel.importImageLayer(append: true)
            } label: {
                Label("이미지 가져오기", systemImage: "photo.badge.plus")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("현재 화면에 이미지 파일을 불러와 레이어로 올립니다 (⇧⌘I)")

            Divider().frame(height: 18)

            // Drawing tools (stamps & custom icons live in the left sidebar)
            ForEach(ToolKind.allCases.filter { $0 != .stamp && $0 != .customIcon }) { tool in
                Button {
                    if tool == .crop {
                        viewModel.resetCropInsets()
                        if viewModel.selectedLayerIDs.count == 1,
                           let layer = viewModel.primarySelectedLayer,
                           case .image = layer.content {
                            viewModel.croppingLayerID = layer.id
                        } else {
                            viewModel.croppingLayerID = nil
                            viewModel.selectedLayerIDs.removeAll()
                        }
                    } else if tool == .expand {
                        viewModel.croppingLayerID = nil
                        viewModel.selectedLayerIDs.removeAll()
                    } else if tool == .removeBackground {
                        viewModel.beginSubjectSegmentation()
                        return
                    }
                    viewModel.selectedTool = tool
                } label: {
                    Group {
                        if tool == .curvedArrow {
                            CurvedArrowToolIcon()
                                .frame(width: 20, height: 20)
                        } else if tool == .polyline {
                            PolylineToolIcon()
                                .frame(width: 20, height: 20)
                        } else if tool == .expand {
                            ExpandToolIcon()
                                .frame(width: 20, height: 20)
                        } else {
                            Image(systemName: tool.systemImage)
                                .font(.system(size: 18, weight: .medium))
                        }
                    }
                    .frame(width: 30, height: 32)
                    .background(viewModel.selectedTool == tool ? Color.accentColor.opacity(0.22) : Color.clear)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    hoveredTool = isHovering ? tool : (hoveredTool == tool ? nil : hoveredTool)
                }
                .overlay(alignment: .bottom) {
                    if hoveredTool == tool {
                        Text(tool.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.84))
                            .cornerRadius(5)
                            .fixedSize()
                            .offset(y: 26)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .zIndex(hoveredTool == tool ? 100 : 0)
            }

            Divider().frame(height: 18)

            // Stamp/Icon panel toggle
            Button {
                showStampSidebar.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background(isHoveringSidebarToggle ? theme.buttonBackground : Color.clear)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .onHover { isHoveringSidebarToggle = $0 }
            .overlay(alignment: .bottom) {
                if isHoveringSidebarToggle {
                    Text(showStampSidebar ? "스탬프/아이콘 패널 닫기" : "스탬프/아이콘 패널 열기")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.84))
                        .cornerRadius(5)
                        .fixedSize()
                        .offset(y: 26)
                        .allowsHitTesting(false)
                }
            }
            .zIndex(isHoveringSidebarToggle ? 100 : 0)

            Spacer()

            // Undo / Redo tools with instant tooltips
            HStack(spacing: 2) {
                Button { viewModel.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(isHoveringUndo && viewModel.canUndo ? theme.buttonBackground : Color.clear)
                        .cornerRadius(6)
                        .opacity(viewModel.canUndo ? 1.0 : 0.35)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canUndo)
                .keyboardShortcut("z", modifiers: .command)
                .onHover { isHoveringUndo = $0 }
                .overlay(alignment: .bottom) {
                    if isHoveringUndo {
                        Text("되돌리기 (⌘Z)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.84))
                            .cornerRadius(5)
                            .fixedSize()
                            .offset(y: 26)
                            .allowsHitTesting(false)
                    }
                }
                .zIndex(isHoveringUndo ? 100 : 0)

                Button { viewModel.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(isHoveringRedo && viewModel.canRedo ? theme.buttonBackground : Color.clear)
                        .cornerRadius(6)
                        .opacity(viewModel.canRedo ? 1.0 : 0.35)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .onHover { isHoveringRedo = $0 }
                .overlay(alignment: .bottom) {
                    if isHoveringRedo {
                        Text("다시 실행 (⇧⌘Z)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.84))
                            .cornerRadius(5)
                            .fixedSize()
                            .offset(y: 26)
                            .allowsHitTesting(false)
                    }
                }
                .zIndex(isHoveringRedo ? 100 : 0)
            }

            // Zoom
            HStack(spacing: 4) {
                Button("-") { viewModel.zoom = max(0.1, viewModel.zoom - 0.15) }
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                    .help("축소 (-)")
                Text("\(Int(viewModel.zoom * 100))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .frame(width: 44)
                Button("+") { viewModel.zoom = min(4.0, viewModel.zoom + 0.15) }
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                    .help("확대 (=)")
                Button("100%") { viewModel.zoom = 1.0 }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                    .help("100% 보기")
                Button("캔버스에 맞추기") {
                    let docSize = viewModel.document.canvasSize
                    guard docSize.width > 0, docSize.height > 0,
                          canvasViewportSize.width > 40, canvasViewportSize.height > 40 else {
                        viewModel.zoom = 1.0
                        viewModel.centerCanvasTrigger += 1
                        return
                    }
                    let fitW = (canvasViewportSize.width - 24) / docSize.width
                    let fitH = (canvasViewportSize.height - 24) / docSize.height
                    viewModel.zoom = max(0.1, min(4.0, min(fitW, fitH)))
                    viewModel.centerCanvasTrigger += 1
                }
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(theme.buttonBackground)
                .cornerRadius(6)
                .buttonStyle(.plain)
                .fixedSize()
                .help("현재 캔버스 영역에 맞춰 배율 조정")
            }

            Divider().frame(height: 18)

            // Copy & Project & Save & Close
            Menu {
                Button(viewModel.currentProjectURL != nil ? "현재 프로젝트에 저장 (⌥⌘S)" : "프로젝트 저장 (⌥⌘S)") {
                    viewModel.saveProject()
                }
                .disabled(!viewModel.hasContent)

                Button("다른 이름으로 프로젝트 저장... (⇧⌥⌘S)") {
                    viewModel.saveProjectAs()
                }
                .disabled(!viewModel.hasContent)

                Divider()

                Section("최근 프로젝트") {
                    if recentProjects.items.isEmpty {
                        Text("최근 프로젝트 없음")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(recentProjects.items.prefix(RecentProjectsStore.maxCount)) { entry in
                            Button {
                                let resolved = recentProjects.resolveURL(for: entry)
                                guard FileManager.default.fileExists(atPath: resolved.path) else {
                                    let alert = NSAlert()
                                    alert.alertStyle = .warning
                                    alert.messageText = "프로젝트 파일을 찾을 수 없습니다."
                                    alert.informativeText = "\(entry.path)\n\n최근 목록에서 제거하시겠습니까?"
                                    alert.addButton(withTitle: "목록에서 제거")
                                    alert.addButton(withTitle: "닫기")
                                    if alert.runModal() == .alertFirstButtonReturn {
                                        recentProjects.remove(id: entry.id)
                                    }
                                    return
                                }
                                viewModel.openProject(from: resolved)
                            } label: {
                                if let thumb = recentProjects.menuThumbnail(for: entry) {
                                    Label {
                                        Text(entry.name)
                                    } icon: {
                                        Image(nsImage: thumb)
                                    }
                                } else {
                                    Label(entry.name, systemImage: "doc")
                                }
                            }
                        }
                    }
                }

                Divider()

                Button("프로젝트 열기... (⌘O)") {
                    viewModel.openProject()
                }
            } label: {
                Label("프로젝트", systemImage: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("작업 프로젝트 저장 / 불러오기 (.dami)")

            Button {
                viewModel.requestResizeImage()
            } label: {
                Label("크기 조절", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(viewModel.document.baseImage == nil)
            .help("이미지 크기 조절 (픽셀 / 퍼센트 · 품질 및 업스케일링 설정)")

            Button {
                viewModel.copyToClipboard()
            } label: {
                Label("복사", systemImage: "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button {
                viewModel.saveAs()
            } label: {
                Label("이미지 저장", systemImage: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(theme.accent)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .keyboardShortcut("s", modifiers: .command)

            Button {
                viewModel.printDocument()
            } label: {
                Label("인쇄", systemImage: "printer")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(!viewModel.hasContent)
            .keyboardShortcut("p", modifiers: .command)
            .help("현재 캔버스 인쇄 (⌘P)")

            Button {
                if let editor = NSApp.windows.first(where: { $0.title.contains("Screen Shot") }) {
                    editor.performClose(nil)
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            } label: {
                Label("닫기", systemImage: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("에디터 창 닫기")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(theme.panelBackground)
        .zIndex(100)
    }

    private var emptyStateView: some View {
        VStack(spacing: 22) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 64))
                .foregroundColor(.secondary)
            Text("캡처를 시작해 보세요")
                .font(.largeTitle.weight(.bold))
            Text("블로그 소개용 화면을 캡처하고 그림자·도형·스탬프·SVG/PNG 아이콘·모자이크·워터마크를 한 번에 추가하세요.")
                .font(.title3)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)

            HStack(spacing: 14) {
                Button {
                    viewModel.startFullScreenCaptureFlow(append: false)
                } label: {
                    Text("전체 화면")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    viewModel.startRegionCapture(append: false)
                } label: {
                    Text("사각형 영역")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    viewModel.startWindowCapture(append: false)
                } label: {
                    Text("창 캡처")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    viewModel.importImageLayer()
                } label: {
                    Text("이미지 열기")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button {
                    viewModel.openProject()
                } label: {
                    Text("프로젝트 열기")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(40)
    }

    private var displayPickerSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("캡처할 모니터 선택")
                .font(.headline)

            Picker("해상도가 다를 경우", selection: $settings.model.dualMonitorMode) {
                ForEach(DualMonitorResolutionMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            ForEach(Array(viewModel.availableDisplays.enumerated()), id: \.offset) { index, display in
                Button {
                    viewModel.captureSelectedDisplay(display)
                } label: {
                    let pixelSize = ScreenCaptureService.displayPixelSize(for: display)
                    HStack {
                        Image(systemName: "display")
                        Text("모니터 \(index + 1) (\(pixelSize.width) × \(pixelSize.height))")
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            Button {
                viewModel.captureAllDisplays()
            } label: {
                HStack {
                    Image(systemName: "rectangle.split.2x1")
                    Text("모든 모니터 동시 캡처 (\(settings.model.dualMonitorMode.displayName))")
                    Spacer()
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.18))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button("취소") { viewModel.showDisplayPicker = false }
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}

/// Lucide `route-arrow-right` icon (exact 24×24 vector geometry).
struct CurvedArrowToolIcon: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24.0
            let ox = (size.width - 24.0 * s) / 2.0
            let oy = (size.height - 24.0 * s) / 2.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * s, y: oy + y * s)
            }

            let style = StrokeStyle(lineWidth: 2.0 * s, lineCap: .round, lineJoin: .round)

            // <circle cx="6" cy="5" r="3" />
            let circleRect = CGRect(x: ox + 3 * s, y: oy + 2 * s, width: 6 * s, height: 6 * s)
            context.stroke(Path(ellipseIn: circleRect), with: .foreground, style: style)

            // <path d="M9 5h8.5a1 1 0 010 7h-11a1 1 0 000 7H21" />
            var route = Path()
            route.move(to: pt(9, 5))
            route.addLine(to: pt(17.5, 5))
            route.addArc(center: pt(17.5, 8.5), radius: 3.5 * s, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            route.addLine(to: pt(6.5, 12))
            route.addArc(center: pt(6.5, 15.5), radius: 3.5 * s, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
            route.addLine(to: pt(21, 19))
            context.stroke(route, with: .foreground, style: style)

            // <path d="m18 22 3-3-3-3" />
            var head = Path()
            head.move(to: pt(18, 16))
            head.addLine(to: pt(21, 19))
            head.addLine(to: pt(18, 22))
            context.stroke(head, with: .foreground, style: style)
        }
    }
}

/// Crisp vector icon for the Polyline (꺾은선) tool.
struct PolylineToolIcon: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24.0
            let ox = (size.width - 24.0 * s) / 2.0
            let oy = (size.height - 24.0 * s) / 2.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * s, y: oy + y * s)
            }

            let pts = [pt(4, 18), pt(9, 8), pt(15, 16), pt(20, 6)]
            var line = Path()
            line.move(to: pts[0])
            for p in pts.dropFirst() {
                line.addLine(to: p)
            }
            context.stroke(
                line,
                with: .foreground,
                style: StrokeStyle(lineWidth: 2.0 * s, lineCap: .round, lineJoin: .round)
            )

            let r = 2.1 * s
            for p in pts {
                let dot = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: dot), with: .foreground)
            }
        }
    }
}

/// Crisp Lucide `expand` vector icon for the Expand (확장) tool.
struct ExpandToolIcon: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24.0
            let ox = (size.width - 24.0 * s) / 2.0
            let oy = (size.height - 24.0 * s) / 2.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * s, y: oy + y * s)
            }

            let style = StrokeStyle(lineWidth: 2.0 * s, lineCap: .round, lineJoin: .round)

            var path = Path()
            // Bottom-right diagonal & corner
            path.move(to: pt(15, 15))
            path.addLine(to: pt(21, 21))
            path.move(to: pt(21, 16))
            path.addLine(to: pt(21, 21))
            path.addLine(to: pt(16, 21))

            // Top-right diagonal & corner
            path.move(to: pt(15, 9))
            path.addLine(to: pt(21, 3))
            path.move(to: pt(21, 8))
            path.addLine(to: pt(21, 3))
            path.addLine(to: pt(16, 3))

            // Bottom-left diagonal & corner
            path.move(to: pt(3, 21))
            path.addLine(to: pt(9, 15))
            path.move(to: pt(3, 16))
            path.addLine(to: pt(3, 21))
            path.addLine(to: pt(8, 21))

            // Top-left diagonal & corner
            path.move(to: pt(9, 9))
            path.addLine(to: pt(3, 3))
            path.move(to: pt(3, 8))
            path.addLine(to: pt(3, 3))
            path.addLine(to: pt(8, 3))

            context.stroke(path, with: .foreground, style: style)
        }
    }
}
