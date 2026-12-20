import ScreenCaptureKit
import SwiftUI

struct MainEditorView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared
    @State private var showStampSidebar = true
    @State private var canvasViewportSize: CGSize = .zero
    @State private var hoveredTool: ToolKind?

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            HStack(spacing: 0) {
                if showStampSidebar {
                    StampPanelView(viewModel: viewModel)
                        .frame(width: 136)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Color(nsColor: .controlBackgroundColor))
                    Divider()
                }

                // Center canvas area
                GeometryReader { geo in
                    ZStack(alignment: .bottom) {
                        if viewModel.document.baseImage == nil && viewModel.document.layers.isEmpty {
                            emptyStateView
                                .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            CanvasEditorView(viewModel: viewModel)
                                .cornerRadius(8)
                                .padding(8)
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
        .sheet(isPresented: $viewModel.showDisplayPicker) {
            displayPickerSheet
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 8) {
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
                    }
                    viewModel.selectedTool = tool
                } label: {
                    Group {
                        if tool == .curvedArrow {
                            CurvedArrowToolIcon()
                                .frame(width: 20, height: 20)
                        } else {
                            Image(systemName: tool.systemImage)
                                .font(.system(size: 18, weight: .medium))
                        }
                    }
                    .frame(width: 34, height: 32)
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
            }
            .buttonStyle(.borderless)
            .help("스탬프/아이콘 패널 토글")

            Spacer()

            // Undo / Redo
            Button { viewModel.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.borderless)
            .disabled(!viewModel.canUndo)
            .keyboardShortcut("z", modifiers: .command)

            Button { viewModel.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(.borderless)
            .disabled(!viewModel.canRedo)
            .keyboardShortcut("z", modifiers: [.command, .shift])

            // Zoom
            HStack(spacing: 4) {
                Button("-") { viewModel.zoom = max(0.2, viewModel.zoom - 0.15) }
                    .buttonStyle(.borderless)
                    .help("축소 (-)")
                Text("\(Int(viewModel.zoom * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 40)
                Button("+") { viewModel.zoom = min(4.0, viewModel.zoom + 0.15) }
                    .buttonStyle(.borderless)
                    .help("확대 (=)")
                Button("100%") { viewModel.zoom = 1.0 }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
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
                    viewModel.zoom = max(0.2, min(4.0, min(fitW, fitH)))
                    viewModel.centerCanvasTrigger += 1
                }
                .font(.caption2)
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("현재 캔버스 영역에 맞춰 배율 조정")
            }

            Divider().frame(height: 18)

            // Copy & Save
            Button {
                viewModel.copyToClipboard()
            } label: {
                Label("복사", systemImage: "doc.on.doc")
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button {
                viewModel.saveAs()
            } label: {
                Label("저장", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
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
                    HStack {
                        Image(systemName: "display")
                        Text("모니터 \(index + 1) (\(display.width) × \(display.height))")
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
private struct CurvedArrowToolIcon: View {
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
