import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Help Document Export Helper (Print / PDF / PNG)

@MainActor
private enum HelpDocumentExporter {
    static func renderPDFData<V: View>(from view: V) -> Data? {
        let renderer = ImageRenderer(content: view)
        let data = NSMutableData()
        var succeeded = false
        renderer.render { size, render in
            guard size.width > 0, size.height > 0 else { return }
            var mediaBox = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
                return
            }
            pdfContext.beginPDFPage(nil)
            render(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
            succeeded = true
        }
        return succeeded ? (data as Data) : nil
    }

    static func printDocument<V: View>(view: V, jobTitle: String) {
        guard let pdfData = renderPDFData(from: view),
              let pdfDoc = PDFDocument(data: pdfData) else {
            showError(title: "프린트 실패", message: "문서를 인쇄할 수 없습니다.")
            return
        }

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.topMargin = 24
        printInfo.bottomMargin = 24
        printInfo.leftMargin = 24
        printInfo.rightMargin = 24
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = false

        guard let op = pdfDoc.printOperation(
            for: printInfo,
            scalingMode: .pageScaleDownToFit,
            autoRotate: true
        ) else {
            showError(title: "프린트 실패", message: "인쇄 작업을 생성할 수 없습니다.")
            return
        }
        op.jobTitle = jobTitle
        op.showsPrintPanel = true
        op.showsProgressPanel = true

        if let window = NSApp.keyWindow {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    static func savePDF<V: View>(view: V, defaultFileName: String) {
        let panel = NSSavePanel()
        panel.title = "PDF로 저장"
        panel.nameFieldStringValue = defaultFileName
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let pdfData = renderPDFData(from: view) else {
            showError(title: "PDF 저장 실패", message: "PDF 데이터를 생성할 수 없습니다.")
            return
        }
        do {
            try pdfData.write(to: url, options: .atomic)
        } catch {
            showError(title: "PDF 저장 실패", message: error.localizedDescription)
        }
    }

    static func saveImage<V: View>(view: V, defaultFileName: String) {
        let panel = NSSavePanel()
        panel.title = "이미지로 저장"
        panel.nameFieldStringValue = defaultFileName
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            showError(title: "이미지 저장 실패", message: "이미지를 렌더링할 수 없습니다.")
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            showError(title: "이미지 저장 실패", message: "PNG 데이터를 생성할 수 없습니다.")
            return
        }
        do {
            try pngData.write(to: url, options: .atomic)
        } catch {
            showError(title: "이미지 저장 실패", message: error.localizedDescription)
        }
    }

    private static func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "확인")
        alert.runModal()
    }
}

// MARK: - Shortcuts Help View

private struct ShortcutEntry: Identifiable {
    let id = UUID()
    let keys: String
    let description: String
}

private struct ShortcutSection: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    let items: [ShortcutEntry]
}

struct ShortcutsHelpView: View {
    @ObservedObject private var settings = AppSettings.shared
    let onClose: () -> Void

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private static let sections: [ShortcutSection] = [
        ShortcutSection(
            title: "파일 및 프로젝트",
            systemImage: "folder",
            items: [
                ShortcutEntry(keys: "⌘ O", description: "프로젝트 열기 (.dami) / 캔버스에서 이미지 불러오기"),
                ShortcutEntry(keys: "⌘ S", description: "이미지 저장 (PNG / JPG)"),
                ShortcutEntry(keys: "⌥ ⌘ S", description: "프로젝트 저장 (.dami)"),
                ShortcutEntry(keys: "⇧ ⌥ ⌘ S", description: "다른 이름으로 프로젝트 저장"),
                ShortcutEntry(keys: "⇧ ⌘ C", description: "완성된 캔버스 이미지를 클립보드에 복사 (투명도 유지 PNG)")
            ]
        ),
        ShortcutSection(
            title: "편집 및 개체 조작",
            systemImage: "square.on.square",
            items: [
                ShortcutEntry(keys: "⌘ Z", description: "되돌리기 (Undo)"),
                ShortcutEntry(keys: "⇧ ⌘ Z", description: "다시 실행 (Redo)"),
                ShortcutEntry(keys: "⌘ C", description: "선택 개체 복사 (선택이 없으면 전체 캔버스 복사)"),
                ShortcutEntry(keys: "⌘ X", description: "선택 개체 잘라내기"),
                ShortcutEntry(keys: "⌘ V", description: "복사한 개체 또는 클립보드 이미지 붙여넣기"),
                ShortcutEntry(keys: "⌘ D", description: "선택 개체 복제"),
                ShortcutEntry(keys: "⌘ A", description: "모든 개체 선택"),
                ShortcutEntry(keys: "Delete / ⌫", description: "선택 개체 삭제"),
                ShortcutEntry(keys: "⌘ G", description: "선택한 여러 개체를 그룹으로 묶기"),
                ShortcutEntry(keys: "⇧ ⌘ G", description: "선택한 그룹 해제"),
                ShortcutEntry(keys: "← ↑ → ↓", description: "선택 개체 1px 미세 이동"),
                ShortcutEntry(keys: "⇧ + ← ↑ → ↓", description: "선택 개체 10px 단위 이동"),
                ShortcutEntry(keys: "⌥ + 드래그", description: "선택 개체를 드래그하여 복제")
            ]
        ),
        ShortcutSection(
            title: "캡처 및 그리기",
            systemImage: "pencil.and.outline",
            items: [
                ShortcutEntry(keys: "⌃ ⇧ 3", description: "전체 화면 캡처 (글로벌 단축키)"),
                ShortcutEntry(keys: "⌃ ⇧ 4", description: "영역 캡처 (글로벌 단축키)"),
                ShortcutEntry(keys: "⌃ ⇧ 5", description: "창 캡처 (글로벌 단축키)"),
                ShortcutEntry(keys: "⇧ + 플로팅 바 캡처", description: "에디터가 열려 있을 때 현재 화면에 새 캡처·이미지 레이어로 추가"),
                ShortcutEntry(keys: "⇧ + 드래그", description: "정사각형·정원 그리기, 각도 고정 직선·화살표, 비율 유지 크기 조절"),
                ShortcutEntry(keys: "⌘ + 클릭 (꺾은선)", description: "⌘ 키를 누른 채 연속으로 꼭짓점 추가 (⌘ 키를 놓으면 완료)"),
                ShortcutEntry(keys: "⌥ + 핸들 드래그", description: "곡선 화살표 베지어 핸들 대칭 해제 (양쪽 곡률 개별 조절)"),
                ShortcutEntry(keys: "Enter / Return", description: "꺾은선·곡선 화살표·자르기·확장 적용 및 완료"),
                ShortcutEntry(keys: "ESC", description: "캡처·타이머 카운트다운·자르기·도형 그리기 취소")
            ]
        ),
        ShortcutSection(
            title: "화면 이동 및 확대/축소",
            systemImage: "magnifyingglass",
            items: [
                ShortcutEntry(keys: "Space + 드래그", description: "임시 손바닥 도구로 캔버스 화면 이동"),
                ShortcutEntry(keys: "⌥ + 마우스 휠", description: "캔버스 확대 / 축소"),
                ShortcutEntry(keys: "+ / =", description: "캔버스 확대"),
                ShortcutEntry(keys: "-", description: "캔버스 축소")
            ]
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            shortcutsHeader(theme: theme)

            Divider()

            ScrollView {
                shortcutsSectionsContent(theme: theme)
                    .padding(18)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    HelpDocumentExporter.printDocument(
                        view: printableView,
                        jobTitle: "담이 (Dami) 단축키 안내"
                    )
                } label: {
                    Label("프린트", systemImage: "printer")
                }

                Button {
                    HelpDocumentExporter.savePDF(
                        view: printableView,
                        defaultFileName: "담이_단축키_안내.pdf"
                    )
                } label: {
                    Label("PDF 저장", systemImage: "doc.richtext")
                }

                Button {
                    HelpDocumentExporter.saveImage(
                        view: printableView,
                        defaultFileName: "담이_단축키_안내.png"
                    )
                } label: {
                    Label("이미지 저장", systemImage: "photo")
                }

                Spacer()

                Button("닫기") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(theme.panelBackground)
        }
        .frame(minWidth: 580, minHeight: 520)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }

    private var printableView: some View {
        let lightTheme = AppThemePalette.current(.dami)
        return VStack(spacing: 0) {
            shortcutsHeader(theme: lightTheme)
            Divider()
            shortcutsSectionsContent(theme: lightTheme)
                .padding(20)
        }
        .frame(width: 680)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func shortcutsHeader(theme: AppThemePalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("단축키 안내")
                    .font(.title3.weight(.bold))
                    .foregroundColor(theme.primaryText)
                Text("담이 (Dami)에서 사용할 수 있는 키보드 단축키와 보조 키 목록입니다.")
                    .font(.caption)
                    .foregroundColor(theme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(theme.panelBackground)
    }

    private func shortcutsSectionsContent(theme: AppThemePalette) -> some View {
        VStack(spacing: 14) {
            ForEach(Self.sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.accent)
                        Text(section.title)
                            .font(.headline)
                            .foregroundColor(theme.primaryText)
                    }
                    .padding(.bottom, 2)

                    VStack(spacing: 0) {
                        ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                            HStack(alignment: .center, spacing: 12) {
                                Text(item.description)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(theme.primaryText)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(item.keys)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(theme.primaryText)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(theme.buttonBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(theme.border, lineWidth: 1)
                                    )
                                    .cornerRadius(6)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)

                            if index < section.items.count - 1 {
                                Divider().padding(.horizontal, 10)
                            }
                        }
                    }
                    .background(theme.panelBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(theme.border, lineWidth: 1)
                    )
                    .cornerRadius(10)
                }
            }
        }
    }
}

// MARK: - Tools Help View

private struct ToolDescriptionItem: Identifiable {
    let id = UUID()
    let tool: ToolKind?
    let systemImage: String
    let name: String
    let category: String
    let description: String
}

struct ToolsHelpView: View {
    @ObservedObject private var settings = AppSettings.shared
    let onClose: () -> Void

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private static let toolItems: [ToolDescriptionItem] = [
        ToolDescriptionItem(
            tool: .select,
            systemImage: ToolKind.select.systemImage,
            name: ToolKind.select.label,
            category: "기본",
            description: "캔버스 위의 도형, 텍스트, 스탬프, 이미지 등 개체를 선택하여 이동·크기 조절·회전·다중 선택(드래그 또는 Shift 클릭)을 수행합니다."
        ),
        ToolDescriptionItem(
            tool: .hand,
            systemImage: ToolKind.hand.systemImage,
            name: ToolKind.hand.label,
            category: "기본",
            description: "확대된 캔버스 화면을 손으로 잡아 드래그하듯 이동합니다. 다른 도구 사용 중에도 Space 키를 누른 채 드래그하면 임시로 사용할 수 있습니다."
        ),
        ToolDescriptionItem(
            tool: .crop,
            systemImage: ToolKind.crop.systemImage,
            name: ToolKind.crop.label,
            category: "캔버스",
            description: "배경 이미지 또는 선택한 이미지 레이어의 필요한 영역만 남기고 가장자리를 잘라냅니다. Enter로 적용하고 ESC로 취소합니다."
        ),
        ToolDescriptionItem(
            tool: .expand,
            systemImage: ToolKind.expand.systemImage,
            name: ToolKind.expand.label,
            category: "캔버스",
            description: "원본 이미지 바깥쪽 상하좌우에 여백을 추가해 캔버스 크기를 넓힙니다. 픽셀(px) 또는 퍼센트(%) 단위로 정밀하게 확장할 수 있습니다."
        ),
        ToolDescriptionItem(
            tool: .rectangle,
            systemImage: ToolKind.rectangle.systemImage,
            name: ToolKind.rectangle.label,
            category: "도형",
            description: "화면의 특정 영역을 강조하는 사각형을 그립니다. 테두리 두께·점선·모서리 둥글기·채우기·그림자를 조절할 수 있으며 Shift 드래그로 정사각형을 그립니다."
        ),
        ToolDescriptionItem(
            tool: .ellipse,
            systemImage: ToolKind.ellipse.systemImage,
            name: ToolKind.ellipse.label,
            category: "도형",
            description: "강조할 대상을 동그랗게 표시하는 원·타원 도형을 그립니다. Shift 키를 누른 채 드래그하면 정원을 그릴 수 있습니다."
        ),
        ToolDescriptionItem(
            tool: .line,
            systemImage: ToolKind.line.systemImage,
            name: ToolKind.line.label,
            category: "도형",
            description: "두 지점을 잇는 직선을 그립니다. 실선/점선, 선 두께, 시작점·끝점 모양을 설정할 수 있으며 Shift 드래그로 수평·수직·대각선 각도를 고정합니다."
        ),
        ToolDescriptionItem(
            tool: .polyline,
            systemImage: ToolKind.polyline.systemImage,
            name: ToolKind.polyline.label,
            category: "도형",
            description: "여러 꼭짓점을 연결해 꺾인 선이나 경로를 그립니다. ⌘ 키를 누른 상태에서 클릭해 꼭짓점을 이어가고 ⌘ 키를 놓으면 완료됩니다."
        ),
        ToolDescriptionItem(
            tool: .arrow,
            systemImage: ToolKind.arrow.systemImage,
            name: ToolKind.arrow.label,
            category: "도형",
            description: "특정 UI 요소나 순서를 가리키는 직선 화살표를 그립니다. 시작점(직각·라운드·점)과 화살촉(삼각·열린·다이아몬드·점) 스타일을 선택할 수 있습니다."
        ),
        ToolDescriptionItem(
            tool: .curvedArrow,
            systemImage: ToolKind.curvedArrow.systemImage,
            name: ToolKind.curvedArrow.label,
            category: "도형",
            description: "앵커 포인트와 베지어 핸들로 부드럽게 휘어진 화살표를 그립니다. 앵커 이동·추가·삭제 및 곡률 미세 조정이 가능합니다."
        ),
        ToolDescriptionItem(
            tool: .text,
            systemImage: ToolKind.text.systemImage,
            name: ToolKind.text.label,
            category: "주석",
            description: "설명 문구와 캡션을 추가합니다. 내장 한글 폰트, 크기, 굵기, 정렬, 글자 외곽선, 배경 박스, 그림자를 자유롭게 꾸밀 수 있습니다."
        ),
        ToolDescriptionItem(
            tool: .stamp,
            systemImage: ToolKind.stamp.systemImage,
            name: ToolKind.stamp.label,
            category: "주석",
            description: "왼쪽 스탬프 패널에서 원/사각 번호(자동 번호 증가)나 화살표·체크·핀·강조·추천 등 안내 기호 스탬프를 클릭 한 번으로 배치합니다."
        ),
        ToolDescriptionItem(
            tool: .customIcon,
            systemImage: ToolKind.customIcon.systemImage,
            name: ToolKind.customIcon.label,
            category: "주석",
            description: "왼쪽 패널에 등록한 사용자 SVG/PNG 아이콘을 캔버스에 배치합니다. 크기 조절, 색상 틴트 적용, 그림자 효과를 지원합니다."
        ),
        ToolDescriptionItem(
            tool: .mosaic,
            systemImage: ToolKind.mosaic.systemImage,
            name: ToolKind.mosaic.label,
            category: "보안",
            description: "개인정보나 민감한 화면 영역을 픽셀 모자이크 또는 블러 효과로 가립니다. 사각형·타원 형태와 가림 강도를 조절할 수 있습니다."
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            toolsHeader(theme: theme)

            Divider()

            ScrollView {
                toolsListContent(theme: theme)
                    .padding(18)
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    HelpDocumentExporter.printDocument(
                        view: printableView,
                        jobTitle: "담이 (Dami) 도구 설명"
                    )
                } label: {
                    Label("프린트", systemImage: "printer")
                }

                Button {
                    HelpDocumentExporter.savePDF(
                        view: printableView,
                        defaultFileName: "담이_도구_설명.pdf"
                    )
                } label: {
                    Label("PDF 저장", systemImage: "doc.richtext")
                }

                Button {
                    HelpDocumentExporter.saveImage(
                        view: printableView,
                        defaultFileName: "담이_도구_설명.png"
                    )
                } label: {
                    Label("이미지 저장", systemImage: "photo")
                }

                Spacer()

                Button("닫기") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(theme.panelBackground)
        }
        .frame(minWidth: 580, minHeight: 540)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }

    private var printableView: some View {
        let lightTheme = AppThemePalette.current(.dami)
        return VStack(spacing: 0) {
            toolsHeader(theme: lightTheme)
            Divider()
            toolsListContent(theme: lightTheme)
                .padding(20)
        }
        .frame(width: 680)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func toolsHeader(theme: AppThemePalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("도구 설명")
                    .font(.title3.weight(.bold))
                    .foregroundColor(theme.primaryText)
                Text("담이 (Dami) 에디터에서 제공하는 모든 도구의 명칭과 용도 안내입니다.")
                    .font(.caption)
                    .foregroundColor(theme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(theme.panelBackground)
    }

    private func toolsListContent(theme: AppThemePalette) -> some View {
        VStack(spacing: 10) {
            ForEach(Self.toolItems) { item in
                HStack(alignment: .top, spacing: 14) {
                    toolIconView(for: item)
                        .frame(width: 38, height: 38)
                        .foregroundColor(theme.accent)
                        .background(theme.accent.opacity(0.12))
                        .cornerRadius(9)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(theme.primaryText)
                            Text(item.category)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(theme.secondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(theme.buttonBackground)
                                .cornerRadius(4)
                        }
                        Text(item.description)
                            .font(.system(size: 12.5))
                            .foregroundColor(theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(theme.panelBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(theme.border, lineWidth: 1)
                )
                .cornerRadius(10)
            }
        }
    }

    @ViewBuilder
    private func toolIconView(for item: ToolDescriptionItem) -> some View {
        if item.tool == .curvedArrow {
            CurvedArrowToolIcon()
                .frame(width: 20, height: 20)
        } else if item.tool == .polyline {
            PolylineToolIcon()
                .frame(width: 20, height: 20)
        } else if item.tool == .expand {
            ExpandToolIcon()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: item.systemImage)
                .font(.system(size: 17, weight: .medium))
        }
    }
}
