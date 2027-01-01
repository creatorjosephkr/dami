import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct InspectorView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared
    @State private var isWatermarkSettingsExpanded = false
    @State private var expandUnit: CanvasExpandUnit = .pixels

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if viewModel.selectedTool == .crop {
                    cropInspectorSection
                } else if viewModel.selectedTool == .expand {
                    expandInspectorSection
                } else if viewModel.selectedTool == .removeBackground {
                    subjectSegmentationInspectorSection
                } else if let layer = viewModel.primarySelectedLayer {
                    selectedLayerHeader(layer)
                    arrangeAndAlignSection
                    Divider()
                    layerSpecificInspector(layer)
                    Divider()
                    commonLayerSection(layer)
                } else {
                    if viewModel.selectedTool == .stamp {
                        stampToolInspectorSection
                        Divider()
                    } else if viewModel.selectedTool == .rectangle || viewModel.selectedTool == .ellipse {
                        shapeToolInspectorSection
                        Divider()
                    } else if viewModel.selectedTool == .marquee {
                        marqueeToolInspectorSection
                        Divider()
                    } else if viewModel.selectedTool == .mosaic {
                        mosaicToolInspectorSection
                        Divider()
                    }
                    documentInspectorSection
                }
            }
            .padding(12)
        }
        .frame(width: 286)
        .background(theme.panelBackground)
    }

    private func selectedLayerHeader(_ layer: CanvasLayer) -> some View {
        let selectedCount = viewModel.selectedLayerIDs.count
        let headerTitle: String = {
            if selectedCount > 1 {
                if viewModel.selectedStampCount == selectedCount {
                    return "기본 스탬프 (\(selectedCount)개)"
                }
                return "\(layer.displayName) 외 \(selectedCount - 1)개"
            }
            return layer.displayName
        }()

        return HStack {
            Text(headerTitle)
                .font(.headline)
            Spacer()
            Button {
                viewModel.duplicateSelectedLayers()
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.plain)
            .help("복제")

            Button {
                viewModel.deleteSelectedLayers()
            } label: {
                Image(systemName: "trash")
                    .foregroundColor(.red)
            }
            .buttonStyle(.plain)
            .help("삭제")
        }
    }

    private var arrangeAndAlignSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("순서 (Arrange)")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 4) {
                arrangeBtn("arrow.up.to.line", "맨 앞으로") { viewModel.arrangeSelected(.bringToFront) }
                arrangeBtn("arrow.up", "앞으로") { viewModel.arrangeSelected(.bringForward) }
                arrangeBtn("arrow.down", "뒤로") { viewModel.arrangeSelected(.sendBackward) }
                arrangeBtn("arrow.down.to.line", "맨 뒤로") { viewModel.arrangeSelected(.sendToBack) }
            }

            Text("정렬 (Align)")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 4) {
                arrangeBtn("align.horizontal.left", "좌측") { viewModel.alignSelected(.left) }
                arrangeBtn("align.horizontal.center", "수평 중앙") { viewModel.alignSelected(.centerHorizontal) }
                arrangeBtn("align.horizontal.right", "우측") { viewModel.alignSelected(.right) }
                arrangeBtn("align.vertical.top", "상단") { viewModel.alignSelected(.top) }
                arrangeBtn("align.vertical.center", "수직 중앙") { viewModel.alignSelected(.centerVertical) }
                arrangeBtn("align.vertical.bottom", "하단") { viewModel.alignSelected(.bottom) }
            }
            HStack(spacing: 4) {
                Button {
                    viewModel.alignSelected(.distributeHorizontal)
                } label: {
                    Label("가로 균등", systemImage: "arrow.left.and.right")
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.selectedLayerIDs.count < 3)
                .help("선택한 3개 이상 개체의 가로 간격을 균등 배치")

                Button {
                    viewModel.alignSelected(.distributeVertical)
                } label: {
                    Label("세로 균등", systemImage: "arrow.up.and.down")
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.selectedLayerIDs.count < 3)
                .help("선택한 3개 이상 개체의 세로 간격을 균등 배치")
            }
        }
    }

    private func arrangeBtn(_ systemName: String, _ tooltip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11))
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    @ViewBuilder
    private func layerSpecificInspector(_ layer: CanvasLayer) -> some View {
        switch layer.content {
        case .shape(let props):
            shapeInspector(id: layer.id, props: props)
        case .text(let props):
            textInspector(id: layer.id, props: props)
        case .stamp(let props):
            stampInspector(layer: layer, props: props)
        case .customIcon(let props):
            customIconInspector(id: layer.id, props: props)
        case .mosaic(let props):
            mosaicInspector(id: layer.id, props: props)
        case .image(let img, let border, let shadow):
            imageLayerInspector(id: layer.id, image: img, border: border, shadow: shadow)
        }
    }

    private var shapeToolInspectorSection: some View {
        let isRect = viewModel.selectedTool == .rectangle
        return VStack(alignment: .leading, spacing: 8) {
            Text(isRect ? "사각형 기본 속성" : "원형 기본 속성")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            Toggle("선 사용", isOn: Binding(
                get: { viewModel.activeShapeStrokeEnabled },
                set: { val in
                    viewModel.activeShapeStrokeEnabled = val
                    if !val && !viewModel.activeShapeFillEnabled {
                        viewModel.activeShapeFillEnabled = true
                    }
                }
            ))
            if viewModel.activeShapeStrokeEnabled {
                colorRow("선 색상", color: viewModel.activeShapeColor) { c in
                    viewModel.activeShapeColor = c
                }
                sliderRow("선 두께", value: viewModel.activeShapeWidth, range: 1...24) { v in
                    viewModel.activeShapeWidth = v
                }
                Toggle("점선", isOn: $viewModel.activeShapeIsDashed)
            }

            Toggle("면 채우기", isOn: Binding(
                get: { viewModel.activeShapeFillEnabled },
                set: { val in
                    viewModel.activeShapeFillEnabled = val
                    if !val && !viewModel.activeShapeStrokeEnabled {
                        viewModel.activeShapeStrokeEnabled = true
                    }
                }
            ))
            if viewModel.activeShapeFillEnabled {
                colorRow("면 색상", color: viewModel.activeShapeFillColor) { c in
                    viewModel.activeShapeFillColor = c
                }
                sliderRow("면 투명도", value: viewModel.activeShapeFillOpacity, range: 0...1) { v in
                    viewModel.activeShapeFillOpacity = v
                }
            }

            if isRect {
                sliderRow("모서리 라운드", value: viewModel.activeShapeCornerRadius, range: 0...60) { v in
                    viewModel.activeShapeCornerRadius = v
                }
            }

            shadowEditor("그림자", shadow: viewModel.activeShapeShadow) { s in
                viewModel.activeShapeShadow = s
            }
        }
    }

    private func shapeInspector(id: UUID, props: ShapeProperties) -> some View {
        let sameCount = selectedMatchingCount(for: id)
        let supportsFill = props.kind == .rectangle || props.kind == .ellipse
        return VStack(alignment: .leading, spacing: 8) {
            Text(sameCount > 1 ? "도형 속성 (\(sameCount)개 일괄 적용)" : "도형 속성")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            if supportsFill {
                Toggle("선 사용", isOn: Binding(
                    get: { props.strokeEnabled },
                    set: { val in
                        updateShape(id: id) {
                            $0.strokeEnabled = val
                            if !val && !$0.fillEnabled {
                                $0.fillEnabled = true
                            }
                        }
                    }
                ))
            }
            if !supportsFill || props.strokeEnabled {
                colorRow("선 색상", color: props.strokeColor) { c in
                    updateShape(id: id) { $0.strokeColor = c }
                }
                sliderRow("선 두께", value: props.strokeWidth, range: 1...24) { v in
                    updateShape(id: id) { $0.strokeWidth = v }
                }
                Toggle("점선", isOn: Binding(
                    get: { props.isDashed },
                    set: { val in updateShape(id: id) { $0.isDashed = val } }
                ))
            }
            if props.kind == .line || props.kind == .polyline || props.kind == .arrow || props.kind == .curvedArrow {
                Picker("시작 모양", selection: Binding(
                    get: { props.arrowStartStyle },
                    set: { v in updateShape(id: id) { $0.arrowStartStyle = v } }
                )) {
                    ForEach(ArrowStartStyle.allCases) { st in
                        Text(st.displayName).tag(st)
                    }
                }
            }
            if props.kind == .arrow || props.kind == .curvedArrow {
                Picker("끝 모양", selection: Binding(
                    get: { props.arrowEndStyle },
                    set: { v in updateShape(id: id) { $0.arrowEndStyle = v } }
                )) {
                    ForEach(ArrowEndStyle.allCases) { st in
                        Text(st.displayName).tag(st)
                    }
                }
            }
            if props.kind == .polyline {
                Picker("화살표 위치", selection: Binding(
                    get: { props.polylineArrowPosition },
                    set: { v in updateShape(id: id) { $0.polylineArrowPosition = v } }
                )) {
                    ForEach(PolylineArrowPosition.allCases) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }
                .pickerStyle(.segmented)

                if props.polylineArrowPosition != .none {
                    Picker("화살표 모양", selection: Binding(
                        get: { props.polylineArrowStyle == .none ? .triangle : props.polylineArrowStyle },
                        set: { v in updateShape(id: id) { $0.polylineArrowStyle = v } }
                    )) {
                        ForEach(ArrowEndStyle.allCases.filter { $0 != .none }) { st in
                            Text(st.displayName).tag(st)
                        }
                    }
                }

                Text("⌘ 누른 채 클릭: 앵커 추가 · ⌘ 떼기: 완료\n앵커 드래그: 위치 이동 (⇧ 수평/수직/45°)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            if props.kind == .curvedArrow {
                Text("더블클릭/우클릭: 중간 앵커 추가\n앵커 드래그: 곡선 조절\n앵커 우클릭: 삭제")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            if props.kind == .rectangle || props.kind == .ellipse {
                Toggle("면 채우기", isOn: Binding(
                    get: { props.fillEnabled },
                    set: { val in
                        updateShape(id: id) {
                            $0.fillEnabled = val
                            if !val && !$0.strokeEnabled {
                                $0.strokeEnabled = true
                            }
                        }
                    }
                ))
                if props.fillEnabled {
                    colorRow("면 색상", color: props.fillColor) { c in
                        updateShape(id: id) { $0.fillColor = c }
                    }
                    sliderRow("면 투명도", value: props.fillOpacity, range: 0...1) { v in
                        updateShape(id: id) { $0.fillOpacity = v }
                    }
                }
            }
            if props.kind == .rectangle {
                sliderRow("모서리 라운드", value: props.cornerRadius, range: 0...60) { v in
                    updateShape(id: id) { $0.cornerRadius = v }
                }
            }
            shadowEditor("그림자", shadow: props.shadow) { s in
                updateShape(id: id) { $0.shadow = s }
            }
        }
    }

    private func textInspector(id: UUID, props: TextProperties) -> some View {
        let sameCount = selectedMatchingCount(for: id)
        return VStack(alignment: .leading, spacing: 8) {
            Text(sameCount > 1 ? "텍스트 속성 (\(sameCount)개 일괄 적용)" : "텍스트 속성")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            TextEditor(text: Binding(
                get: { props.text },
                set: { v in updateText(id: id) { $0.text = v } }
            ))
            .frame(height: 54)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.25)))

            EmbeddedFontPickerButton(selectedFontName: props.fontName) { psName in
                let isMulti = (EmbeddedFontManager.shared.family(for: psName)?.weights.count ?? 0) > 1
                updateText(id: id) {
                    $0.fontName = psName
                    if isMulti { $0.isBold = false }
                }
            }

            if let fam = EmbeddedFontManager.shared.family(for: props.fontName), fam.weights.count > 1 {
                Picker("굵기", selection: Binding(
                    get: { props.fontName },
                    set: { psName in
                        updateText(id: id) {
                            $0.fontName = psName
                            $0.isBold = false
                        }
                    }
                )) {
                    ForEach(fam.weights) { w in
                        Text(w.weightLabel).tag(w.postScriptName)
                    }
                }
            }

            sliderRow("크기", value: props.fontSize, range: 10...120) { v in
                updateText(id: id) { $0.fontSize = v }
            }
            HStack {
                Toggle("굵게", isOn: Binding(get: { props.isBold }, set: { v in updateText(id: id) { $0.isBold = v } }))
                Toggle("기울임", isOn: Binding(get: { props.isItalic }, set: { v in updateText(id: id) { $0.isItalic = v } }))
            }
            Picker("정렬", selection: Binding(
                get: { props.alignment },
                set: { v in updateText(id: id) { $0.alignment = v } }
            )) {
                ForEach(TextHorizontalAlignment.allCases) { align in
                    Image(systemName: align.systemImage).tag(align)
                }
            }
            .pickerStyle(.segmented)
            colorRow("글자 색상", color: props.textColor) { c in
                updateText(id: id) { $0.textColor = c }
            }

            Toggle("외곽선(테두리)", isOn: Binding(get: { props.strokeEnabled }, set: { v in updateText(id: id) { $0.strokeEnabled = v } }))
            if props.strokeEnabled {
                colorRow("외곽선 색", color: props.strokeColor) { c in updateText(id: id) { $0.strokeColor = c } }
                sliderRow("외곽선 두께", value: props.strokeWidth, range: 1...10) { v in updateText(id: id) { $0.strokeWidth = v } }
            }

            Toggle("배경 박스", isOn: Binding(get: { props.backgroundEnabled }, set: { v in updateText(id: id) { $0.backgroundEnabled = v } }))
            if props.backgroundEnabled {
                colorRow("박스 색", color: props.backgroundColor) { c in updateText(id: id) { $0.backgroundColor = c } }
                sliderRow("박스 투명도", value: props.backgroundOpacity, range: 0...1) { v in updateText(id: id) { $0.backgroundOpacity = v } }
                sliderRow("박스 라운드", value: props.backgroundCornerRadius, range: 0...40) { v in updateText(id: id) { $0.backgroundCornerRadius = v } }
                sliderRow("여백", value: props.backgroundPadding, range: 0...30) { v in updateText(id: id) { $0.backgroundPadding = v } }

                Toggle("박스 테두리", isOn: Binding(
                    get: { props.backgroundBorderEnabled },
                    set: { v in updateText(id: id) { $0.backgroundBorderEnabled = v } }
                ))
                if props.backgroundBorderEnabled {
                    colorRow("테두리 색", color: props.backgroundBorderColor) { c in
                        updateText(id: id) { $0.backgroundBorderColor = c }
                    }
                    sliderRow("테두리 두께", value: props.backgroundBorderWidth, range: 0.5...20) { v in
                        updateText(id: id) { $0.backgroundBorderWidth = v }
                    }
                    sliderRow("테두리 투명도", value: props.backgroundBorderOpacity, range: 0...1) { v in
                        updateText(id: id) { $0.backgroundBorderOpacity = v }
                    }
                }

                shadowEditor("박스 그림자", shadow: props.backgroundShadow) { s in
                    updateText(id: id) { $0.backgroundShadow = s }
                }
            }

            shadowEditor("텍스트 그림자", shadow: props.shadow) { s in
                updateText(id: id) { $0.shadow = s }
            }
        }
    }

    private func stampInspector(layer: CanvasLayer, props: StampProperties) -> some View {
        let stampCount = viewModel.selectedStampCount
        let currentSize = Double(((layer.frame.width + layer.frame.height) / 2.0).rounded())

        return VStack(alignment: .leading, spacing: 8) {
            Text(stampCount > 1 ? "스탬프 속성 (\(stampCount)개 일괄 적용)" : "스탬프 속성")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            sliderRow("크기", value: currentSize, range: 16...240) { v in
                settings.model.defaultStampSize = v
                viewModel.updateSelectedStamps { item, _ in
                    let center = CGPoint(x: item.frame.midX, y: item.frame.midY)
                    let s = CGFloat(v)
                    item.frame = CGRect(x: center.x - s / 2, y: center.y - s / 2, width: s, height: s)
                }
            }
            if stampCount <= 1 && (props.kind == .circleNumber || props.kind == .squareNumber) {
                Stepper("숫자: \(props.number)", value: Binding(
                    get: { props.number },
                    set: { v in updateStamp(id: layer.id) { $0.number = v } }
                ), in: 1...99)
            }
            if props.kind == .arrowRight {
                arrowStampStylePicker(selected: props.arrowStyle) { style in
                    viewModel.activeArrowStampStyle = style
                    viewModel.updateSelectedStamps { _, p in
                        if p.kind == .arrowRight {
                            p.arrowStyle = style
                        }
                    }
                }
            }
            Toggle("배경", isOn: Binding(
                get: { props.backgroundEnabled },
                set: { v in
                    viewModel.activeStampBackgroundEnabled = v
                    viewModel.updateSelectedStamps { _, p in p.backgroundEnabled = v }
                }
            ))
            if props.backgroundEnabled || props.kind == .pin || (props.kind == .arrowRight && props.arrowStyle != .circleBadge) {
                colorRow("배경 색", color: props.color) { c in
                    viewModel.activeStampColor = c
                    viewModel.updateSelectedStamps { _, p in p.color = c }
                }
            }
            colorRow("문자 색", color: props.textColor) { c in
                viewModel.activeStampTextColor = c
                viewModel.updateSelectedStamps { _, p in p.textColor = c }
            }
            shadowEditor("그림자", shadow: props.shadow) { s in
                viewModel.activeStampShadow = s
                viewModel.updateSelectedStamps { _, p in p.shadow = s }
            }
        }
    }

    private var stampToolInspectorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("기본 스탬프 설정")
                .font(.headline)
            sliderRow("크기", value: settings.model.defaultStampSize, range: 16...240) { v in
                settings.model.defaultStampSize = v
            }
            if viewModel.activeStampKind == .arrowRight {
                arrowStampStylePicker(selected: viewModel.activeArrowStampStyle) { style in
                    viewModel.activeArrowStampStyle = style
                }
            }
            Toggle("배경", isOn: $viewModel.activeStampBackgroundEnabled)
            if viewModel.activeStampBackgroundEnabled || viewModel.activeStampKind == .pin || (viewModel.activeStampKind == .arrowRight && viewModel.activeArrowStampStyle != .circleBadge) {
                colorRow("배경 색", color: viewModel.activeStampColor) { c in
                    viewModel.activeStampColor = c
                }
            }
            colorRow("문자 색", color: viewModel.activeStampTextColor) { c in
                viewModel.activeStampTextColor = c
            }
            shadowEditor("그림자", shadow: viewModel.activeStampShadow) { s in
                viewModel.activeStampShadow = s
            }
        }
    }

    private func arrowStampStylePicker(
        selected: ArrowStampStyle,
        onSelect: @escaping (ArrowStampStyle) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("화살표 모양")
                .font(.caption2)
                .foregroundColor(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(ArrowStampStyle.allCases) { style in
                    let isSelected = selected == style
                    Button {
                        onSelect(style)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: style.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 18)
                            Text(style.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(isSelected ? .white : theme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(isSelected ? theme.accent : theme.buttonBackground)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func customIconInspector(id: UUID, props: CustomIconProperties) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("사용자 등록 아이콘")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            Toggle("단색 틴트 적용 (SVG/PNG)", isOn: Binding(
                get: { props.tintEnabled },
                set: { v in updateCustomIcon(id: id) { $0.tintEnabled = v } }
            ))
            if props.tintEnabled {
                colorRow("틴트 색상", color: props.tintColor) { c in updateCustomIcon(id: id) { $0.tintColor = c } }
            }
            shadowEditor("그림자", shadow: props.shadow) { s in updateCustomIcon(id: id) { $0.shadow = s } }
        }
    }

    private var marqueeToolInspectorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("마크 도구 (영역 선택 · 복사/붙여넣기)")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            Picker("영역 형태", selection: $viewModel.activeMarqueeMode) {
                ForEach(MarqueeSelectionMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if viewModel.activeMarqueeMode == .rectangle {
                Toggle("모서리 라운드", isOn: $viewModel.activeMarqueeCornerRadiusEnabled)
                if viewModel.activeMarqueeCornerRadiusEnabled {
                    sliderRow("라운드", value: viewModel.activeMarqueeCornerRadius, range: 0...120) { v in
                        viewModel.activeMarqueeCornerRadius = v
                    }
                }
            }

            if viewModel.hasActiveMarqueeSelection, let r = viewModel.activeMarqueeRect {
                Divider()

                Text("선택 영역 위치 및 크기")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)

                if viewModel.activeMarqueeFreehandPoints == nil {
                    let maxW = max(10, Double(viewModel.document.canvasSize.width))
                    let maxH = max(10, Double(viewModel.document.canvasSize.height))
                    sliderRow("X 위치", value: Double(r.origin.x), range: 0...max(0, maxW - Double(r.width))) { v in
                        var nr = r
                        nr.origin.x = CGFloat(v)
                        viewModel.activeMarqueeRect = nr
                    }
                    sliderRow("Y 위치", value: Double(r.origin.y), range: 0...max(0, maxH - Double(r.height))) { v in
                        var nr = r
                        nr.origin.y = CGFloat(v)
                        viewModel.activeMarqueeRect = nr
                    }
                    sliderRow("너비 (W)", value: Double(r.width), range: 4...maxW) { v in
                        var nr = r
                        nr.size.width = CGFloat(min(v, maxW - Double(r.origin.x)))
                        viewModel.activeMarqueeRect = nr
                    }
                    sliderRow("높이 (H)", value: Double(r.height), range: 4...maxH) { v in
                        var nr = r
                        nr.size.height = CGFloat(min(v, maxH - Double(r.origin.y)))
                        viewModel.activeMarqueeRect = nr
                    }
                } else {
                    Text("자유형 영역: \(Int(r.width.rounded())) × \(Int(r.height.rounded())) px")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }

                Divider()

                Button {
                    viewModel.copyActiveMarqueeToClipboard()
                } label: {
                    Label("영역 복사 (⌘C)", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(theme.buttonBackground)
                        .foregroundColor(theme.primaryText)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.pasteActiveMarqueeAsLayer()
                } label: {
                    Label("복제하기 (⌘J)", systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(theme.accent)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.clearMarqueeSelection()
                } label: {
                    Text("영역 선택 해제 (ESC)")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(Color.secondary.opacity(0.12))
                        .foregroundColor(.secondary)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
            } else {
                Text("드래그해 영역을 지정한 뒤 크기·라운드 등의 속성을 조절하고 직접 복사/붙여넣기 하세요.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var mosaicToolInspectorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("모자이크 / 블러 도구")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            Text("영역 지정 방식")
                .font(.caption2)
                .foregroundColor(.secondary)
            VStack(spacing: 4) {
                ForEach(MosaicSelectionMode.allCases) { mode in
                    let isSelected = viewModel.activeMosaicSelectionMode == mode
                    Button {
                        viewModel.activeMosaicSelectionMode = mode
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 16)
                            Text(mode.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                            }
                        }
                        .foregroundColor(isSelected ? .white : theme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(isSelected ? theme.accent : theme.buttonBackground)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }

            Picker("효과", selection: $viewModel.activeMosaicMode) {
                ForEach(MosaicMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            sliderRow("강도", value: viewModel.activeMosaicIntensity, range: 4...45) { v in
                viewModel.activeMosaicIntensity = v
            }

            if viewModel.activeMosaicSelectionMode == .rectangle {
                Toggle("모서리 라운드", isOn: $viewModel.activeMosaicCornerRadiusEnabled)
                if viewModel.activeMosaicCornerRadiusEnabled {
                    sliderRow("라운드", value: viewModel.activeMosaicCornerRadius, range: 0...60) { v in
                        viewModel.activeMosaicCornerRadius = v
                    }
                }
            }

            if viewModel.activeMosaicSelectionMode == .lasso {
                Text("드래그로 자유 영역 지정 (꺾인 지점이 앵커로 생성됩니다)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else if viewModel.activeMosaicSelectionMode == .polygonalLasso {
                Text("클릭: 꼭짓점 추가 (⇧ 45°)\n시작점 클릭 · 더블클릭 · Enter: 완료\nDelete: 마지막 점 취소 · ESC: 취소")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func mosaicInspector(id: UUID, props: MosaicProperties) -> some View {
        let isPolygonMosaic = (viewModel.document.layers.first(where: { $0.id == id })?.controlPoints?.count ?? 0) >= 3
        return VStack(alignment: .leading, spacing: 8) {
            Text("모자이크 / 블러")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            Picker("효과", selection: Binding(
                get: { props.mode },
                set: { v in updateMosaic(id: id) { $0.mode = v } }
            )) {
                ForEach(MosaicMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)
            sliderRow("강도", value: props.intensity, range: 4...45) { v in
                updateMosaic(id: id) { $0.intensity = v }
            }
            if isPolygonMosaic {
                Text("선택 도구에서 앵커 드래그: 위치 이동 (⇧ 45°)\n선분 더블클릭/우클릭: 앵커 추가 · 앵커 우클릭: 삭제")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                Toggle("원형 영역", isOn: Binding(
                    get: { props.isEllipse },
                    set: { v in updateMosaic(id: id) { $0.isEllipse = v } }
                ))
                if !props.isEllipse {
                    Toggle("모서리 라운드", isOn: Binding(
                        get: { props.cornerRadiusEnabled },
                        set: { v in updateMosaic(id: id) { $0.cornerRadiusEnabled = v } }
                    ))
                    if props.cornerRadiusEnabled {
                        sliderRow("라운드", value: props.cornerRadius, range: 0...60) { v in
                            updateMosaic(id: id) { $0.cornerRadius = v }
                        }
                    }
                }
            }
        }
    }

    private func imageLayerInspector(id: UUID, image: NSImage, border: BorderStyle, shadow: ShadowStyle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("삽입 이미지 속성")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            Button {
                viewModel.beginSubjectSegmentation(forLayerID: id)
            } label: {
                Label("배경 제거 · 개체 인식", systemImage: "wand.and.stars")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(theme.accent.opacity(0.16))
                    .foregroundColor(theme.accent)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("이 이미지에서 개체를 인식해 복사하거나 배경을 제거합니다")

            Button {
                viewModel.saveImageLayer(id: id)
            } label: {
                Label("개별 이미지로 저장...", systemImage: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(theme.buttonBackground)
                    .foregroundColor(theme.primaryText)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("선택한 이미지 레이어만 별도 파일(PNG/JPG)로 저장합니다")

            borderEditor("테두리 & 라운드", border: border) { b in
                viewModel.updateLayer(id: id) { $0.content = .image(image, border: b, shadow: shadow) }
            }
            shadowEditor("그림자", shadow: shadow) { s in
                viewModel.updateLayer(id: id) { $0.content = .image(image, border: border, shadow: s) }
            }
        }
    }

    private func commonLayerSection(_ layer: CanvasLayer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow("불투명도", value: layer.opacity, range: 0.1...1.0) { v in
                viewModel.updateSelectedLayers { $0.opacity = v }
            }
            sliderRow("회전", value: layer.rotation, range: -180...180) { v in
                viewModel.updateSelectedLayers { $0.rotation = v }
            }

            Divider()
                .padding(.vertical, 2)

            Button {
                viewModel.registerSelectedLayersAsCustomIcon()
            } label: {
                Label("사용자 아이콘으로 등록", systemImage: "star.square.on.square")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(theme.accent.opacity(0.14))
                    .foregroundColor(theme.accent)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(theme.accent.opacity(0.45), lineWidth: 1)
                    )
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("선택한 개체를 사용자 아이콘 목록에 등록합니다")
        }
    }

    // MARK: - Document Level Inspector (When nothing is selected)

    private var cropInspectorSection: some View {
        let targetSize = viewModel.cropTargetRect.size
        let w = targetSize.width
        let h = targetSize.height
        let origW = Int(w.rounded())
        let origH = Int(h.rounded())
        let newW = Int(max(16, w - viewModel.cropLeft - viewModel.cropRight).rounded())
        let newH = Int(max(16, h - viewModel.cropTop - viewModel.cropBottom).rounded())
        let diffW = origW - newW
        let diffH = origH - newH

        return VStack(alignment: .leading, spacing: 12) {
            Text(viewModel.isCroppingLayer ? "선택 이미지 자르기" : "이미지 자르기 (Crop)")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("자르기 후 크기")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(newW) × \(newH) px")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundColor(theme.accent)
                }

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("너비 (W)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("\(newW) px")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(theme.surfaceBackground)
                    .cornerRadius(5)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("높이 (H)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("\(newH) px")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(theme.surfaceBackground)
                    .cornerRadius(5)
                }

                HStack {
                    Text("원본: \(origW) × \(origH) px")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                    Spacer()
                    if diffW > 0 || diffH > 0 {
                        Text("(-\(diffW) × -\(diffH))")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(8)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(7)

            Divider()

            sliderRow("상단 (Top)", value: Double(viewModel.cropTop), range: 0...Double(max(1, h - viewModel.cropBottom - 16))) { v in
                viewModel.cropTop = CGFloat(v)
            }
            sliderRow("하단 (Bottom)", value: Double(viewModel.cropBottom), range: 0...Double(max(1, h - viewModel.cropTop - 16))) { v in
                viewModel.cropBottom = CGFloat(v)
            }
            sliderRow("좌측 (Left)", value: Double(viewModel.cropLeft), range: 0...Double(max(1, w - viewModel.cropRight - 16))) { v in
                viewModel.cropLeft = CGFloat(v)
            }
            sliderRow("우측 (Right)", value: Double(viewModel.cropRight), range: 0...Double(max(1, w - viewModel.cropLeft - 16))) { v in
                viewModel.cropRight = CGFloat(v)
            }

            Text("캔버스 테두리·모서리를 직접 드래그해 조절할 수 있습니다.\nEnter: 적용 · ESC: 취소")
                .font(.caption2)
                .foregroundColor(.secondary)

            HStack {
                Button("취소") {
                    viewModel.cancelCrop()
                }
                .frame(maxWidth: .infinity)

                Button("적용") {
                    viewModel.applyCrop()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var expandInspectorSection: some View {
        let doc = viewModel.document
        let exp = doc.canvasExpansion
        let currentW = Int(doc.canvasSize.width.rounded())
        let currentH = Int(doc.canvasSize.height.rounded())
        let origW = max(1, Int(doc.originalCanvasSize.width.rounded()))
        let origH = max(1, Int(doc.originalCanvasSize.height.rounded()))
        let pctW = (doc.canvasSize.width / max(1, doc.originalCanvasSize.width) * 100.0).rounded()
        let pctH = (doc.canvasSize.height / max(1, doc.originalCanvasSize.height) * 100.0).rounded()
        let maxPxRange = Double(max(2000, max(origW, origH)))

        return VStack(alignment: .leading, spacing: 10) {
            Text("캔버스 확장 (Expand)")
                .font(.headline)

            Text("캔버스 가장자리나 모서리를 드래그하거나 크기 값을 입력해 확장합니다. 확장된 배경은 흰색으로 채워집니다.")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack {
                Text("현재 크기")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(currentW) × \(currentH) px")
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            Text("원본: \(origW) × \(origH) px (\(Int(pctW))% × \(Int(pctH))%)")
                .font(.caption2.monospacedDigit())
                .foregroundColor(.secondary)

            Picker("단위", selection: $expandUnit) {
                ForEach(CanvasExpandUnit.allCases) { unit in
                    Text(unit.displayName).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if expandUnit == .pixels {
                HStack(spacing: 6) {
                    CanvasDimensionField(label: "너비", value: Double(currentW), minValue: Double(origW), maxValue: 20000, unitSuffix: "px") { newW in
                        viewModel.setCanvasTargetSize(width: CGFloat(newW))
                    }
                    CanvasDimensionField(label: "높이", value: Double(currentH), minValue: Double(origH), maxValue: 20000, unitSuffix: "px") { newH in
                        viewModel.setCanvasTargetSize(height: CGFloat(newH))
                    }
                }

                HStack(spacing: 4) {
                    ForEach([50, 100, 200], id: \.self) { delta in
                        Button("+\(delta)px") {
                            viewModel.expandCanvasUniformly(by: CGFloat(delta))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(4)
                        .buttonStyle(.plain)
                        .help("상하좌우 모두 \(delta)px 확장")
                    }
                }

                sliderRow("상단 (Top)", value: Double(exp.top), range: 0...maxPxRange) { v in
                    viewModel.setCanvasExpansion(top: CGFloat(v))
                }
                sliderRow("하단 (Bottom)", value: Double(exp.bottom), range: 0...maxPxRange) { v in
                    viewModel.setCanvasExpansion(bottom: CGFloat(v))
                }
                sliderRow("좌측 (Left)", value: Double(exp.left), range: 0...maxPxRange) { v in
                    viewModel.setCanvasExpansion(left: CGFloat(v))
                }
                sliderRow("우측 (Right)", value: Double(exp.right), range: 0...maxPxRange) { v in
                    viewModel.setCanvasExpansion(right: CGFloat(v))
                }
            } else {
                HStack(spacing: 6) {
                    CanvasDimensionField(label: "너비", value: pctW, minValue: 100, maxValue: 1000, unitSuffix: "%") { newPct in
                        viewModel.setCanvasTargetPercent(widthPercent: newPct)
                    }
                    CanvasDimensionField(label: "높이", value: pctH, minValue: 100, maxValue: 1000, unitSuffix: "%") { newPct in
                        viewModel.setCanvasTargetPercent(heightPercent: newPct)
                    }
                }

                HStack(spacing: 4) {
                    ForEach([110, 125, 150, 200], id: \.self) { pct in
                        Button("\(pct)%") {
                            viewModel.expandCanvasToPercent(Double(pct))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(4)
                        .buttonStyle(.plain)
                        .help("원본 대비 \(pct)% 크기로 확장")
                    }
                }

                let topPct = Double(exp.top / max(1, doc.originalCanvasSize.height) * 100.0)
                let bottomPct = Double(exp.bottom / max(1, doc.originalCanvasSize.height) * 100.0)
                let leftPct = Double(exp.left / max(1, doc.originalCanvasSize.width) * 100.0)
                let rightPct = Double(exp.right / max(1, doc.originalCanvasSize.width) * 100.0)

                sliderRow("상단 (%)", value: topPct, range: 0...200) { v in
                    viewModel.setCanvasExpansionPercent(top: v)
                }
                sliderRow("하단 (%)", value: bottomPct, range: 0...200) { v in
                    viewModel.setCanvasExpansionPercent(bottom: v)
                }
                sliderRow("좌측 (%)", value: leftPct, range: 0...200) { v in
                    viewModel.setCanvasExpansionPercent(left: v)
                }
                sliderRow("우측 (%)", value: rightPct, range: 0...200) { v in
                    viewModel.setCanvasExpansionPercent(right: v)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button("원본 크기로") {
                    viewModel.resetCanvasExpansion()
                }
                .buttonStyle(.bordered)
                .disabled(!exp.isExpanded)
                .frame(maxWidth: .infinity)

                Button("완료") {
                    viewModel.finishExpand()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
        }
        .disabled(!viewModel.hasContent)
        .opacity(viewModel.hasContent ? 1.0 : 0.5)
    }

    private var subjectSegmentationInspectorSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("배경 제거 · 개체 인식")
                    .font(.headline)
                Spacer()
                Text(viewModel.isSegmentingLayer ? "선택 레이어" : "기본 이미지")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(theme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.accent.opacity(0.14))
                    .cornerRadius(4)
            }

            if viewModel.isAnalyzingSubjects {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Apple Vision으로 개체를 인식하는 중...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            } else if let errorMsg = viewModel.subjectErrorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Label(errorMsg, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                    Button("다시 시도") {
                        viewModel.beginSubjectSegmentation(forLayerID: viewModel.subjectTargetLayerID)
                    }
                    .buttonStyle(.bordered)
                }
            } else if let result = viewModel.subjectResult {
                HStack {
                    Text("인식된 개체 (\(viewModel.selectedSubjectInstances.count)/\(result.instanceIDs.count) 선택)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    if result.instanceIDs.count > 1 {
                        Button("전체 선택") {
                            viewModel.selectAllSubjectInstances()
                        }
                        .font(.caption2.weight(.medium))
                        .buttonStyle(.plain)
                        .foregroundColor(theme.accent)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(result.instanceIDs.enumerated()), id: \.element) { orderIdx, instanceID in
                        let isSelected = viewModel.selectedSubjectInstances.contains(instanceID)
                        let isHovered = viewModel.hoveredSubjectInstance == instanceID
                        Button {
                            viewModel.toggleSubjectInstanceChip(instanceID)
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .topTrailing) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.secondary.opacity(0.14))
                                        if let thumb = result.instanceThumbnails[instanceID] {
                                            Image(nsImage: thumb)
                                                .resizable()
                                                .scaledToFit()
                                                .padding(4)
                                        } else {
                                            Image(systemName: "sparkles")
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    .frame(height: 62)

                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(isSelected ? theme.accent : .secondary)
                                        .padding(4)
                                }

                                Text("개체 \(orderIdx + 1)")
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .foregroundColor(isSelected ? theme.primaryText : .secondary)
                            }
                            .padding(5)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isSelected ? theme.accent.opacity(0.14) : theme.surfaceBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(
                                        isSelected ? theme.accent : (isHovered ? Color.yellow : theme.border),
                                        lineWidth: isSelected ? 1.5 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            viewModel.setHoveredSubjectInstance(hovering ? instanceID : nil)
                        }
                    }
                }

                Divider()

                // Preview & Edit Mode
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("작업 도구")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("투명 미리보기", isOn: Binding(
                            get: { viewModel.subjectShowCutoutPreview },
                            set: { viewModel.setSubjectShowCutoutPreview($0) }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.caption2)
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                        ForEach(SubjectEditMode.allCases) { mode in
                            let isActive = viewModel.subjectEditMode == mode
                            Button {
                                viewModel.subjectEditMode = mode
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 11, weight: .semibold))
                                        .frame(width: 14)
                                    Text(mode.displayName)
                                        .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                                    Spacer(minLength: 0)
                                }
                                .foregroundColor(isActive ? .white : theme.primaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(isActive ? theme.accent : theme.buttonBackground)
                                .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if viewModel.subjectEditMode == .erase || viewModel.subjectEditMode == .restore {
                        sliderRow("브러시 크기", value: viewModel.subjectBrushSize, range: 5...140) { v in
                            viewModel.subjectBrushSize = v
                        }
                        HStack(spacing: 6) {
                            Button {
                                viewModel.undoLastSubjectBrushStroke()
                            } label: {
                                Label("브러시 되돌리기", systemImage: "arrow.uturn.backward")
                                    .font(.caption2)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(viewModel.subjectBrushStrokes.isEmpty)
                        }
                    }

                    if result.regionOfInterest != nil {
                        Button {
                            viewModel.reanalyzeSubjects(regionOfInterest: nil)
                        } label: {
                            Label("전체 이미지 범위로 재인식", systemImage: "arrow.counterclockwise")
                                .font(.caption2)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Divider()

                // Fine Mask Refinement Sliders
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("경계 세부 보정")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if !viewModel.subjectRefinement.isDefault || !viewModel.subjectBrushStrokes.isEmpty {
                            Button("초기화") {
                                viewModel.resetSubjectRefinements()
                            }
                            .font(.caption2.weight(.medium))
                            .buttonStyle(.plain)
                            .foregroundColor(theme.accent)
                        }
                    }

                    sliderRow("경계 민감도", value: viewModel.subjectRefinement.threshold * 100.0, range: 5...95) { v in
                        viewModel.updateSubjectRefinement { $0.threshold = v / 100.0 }
                    }
                    sliderRow("외곽선 축소/확장", value: viewModel.subjectRefinement.edgeShift, range: -12...12) { v in
                        viewModel.updateSubjectRefinement { $0.edgeShift = v }
                    }
                    sliderRow("경계 부드럽게", value: viewModel.subjectRefinement.feather, range: 0...10) { v in
                        viewModel.updateSubjectRefinement { $0.feather = v }
                    }

                    Text("잔여 테두리가 남으면 민감도를 올리거나 외곽선을 음수(-)로 줄이고, 지우개 브러시로 바로 닦아낼 수 있습니다.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Divider()

                Toggle("배경 제거 시 여백 자동 자르기", isOn: $viewModel.subjectTrimAfterRemoval)
                    .font(.caption)

                VStack(spacing: 6) {
                    Button {
                        viewModel.applySubjectBackgroundRemoval()
                    } label: {
                        Label("배경 제거 (개체만 남기기)", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.selectedSubjectInstances.isEmpty && !viewModel.subjectBrushStrokes.contains(where: { !$0.isErase }))

                    Button {
                        viewModel.copySelectedSubjectsToClipboard()
                    } label: {
                        Label("선택 개체 복사 (⌘C)", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.selectedSubjectInstances.isEmpty && !viewModel.subjectBrushStrokes.contains(where: { !$0.isErase }))

                    Button {
                        viewModel.extractSelectedSubjectsAsLayer()
                    } label: {
                        Label("새 레이어로 추출", systemImage: "square.on.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.selectedSubjectInstances.isEmpty && !viewModel.subjectBrushStrokes.contains(where: { !$0.isErase }))

                    Button("취소") {
                        viewModel.cancelSubjectSegmentation(returnToSelect: true)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                Text("배경을 제거할 이미지를 불러온 뒤 실행해 주세요.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var documentInspectorSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("캔버스 설정")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("캔버스 배경")
                Picker("캔버스 배경", selection: $settings.model.canvasBackground) {
                    ForEach(CanvasBackgroundMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if viewModel.document.baseImage != nil {
                Button {
                    viewModel.beginSubjectSegmentation(forLayerID: nil)
                } label: {
                    Label("배경 제거 · 개체 인식", systemImage: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(theme.accent.opacity(0.16))
                        .foregroundColor(theme.accent)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help("이미지에서 개체를 자동 인식해 복사하거나 배경을 투명하게 제거합니다")
            }
            Divider()

            canvasSizeSection
            Divider()

            shadowEditor("창 그림자 (투명도 유지)", shadow: viewModel.document.baseShadow) { s in
                viewModel.setBaseShadow(s)
            }
            Divider()
            borderEditor("캡처 테두리 & 모서리 라운드", border: viewModel.document.baseBorder) { b in
                viewModel.setBaseBorder(b)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("워터마크 표시", isOn: $viewModel.document.showWatermark)

                DisclosureGroup("워터마크 설정", isExpanded: $isWatermarkSettingsExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("유형", selection: $settings.model.watermark.type) {
                            ForEach(WatermarkType.allCases) { t in
                                Text(t.displayName).tag(t)
                            }
                        }
                        .pickerStyle(.segmented)

                        if settings.model.watermark.type == .text {
                            TextField("워터마크 텍스트", text: $settings.model.watermark.text)
                                .textFieldStyle(.roundedBorder)
                            sliderRow("글자 크기", value: settings.model.watermark.fontSize, range: 10...72) { v in
                                settings.model.watermark.fontSize = v
                            }
                            colorRow("글자 색", color: settings.model.watermark.textColor) { c in
                                settings.model.watermark.textColor = c
                            }
                        } else {
                            HStack {
                                Text(settings.model.watermark.imagePath.isEmpty
                                     ? "선택된 이미지 없음"
                                     : (settings.model.watermark.imagePath as NSString).lastPathComponent)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Button("이미지 등록...") {
                                    pickWatermarkImage()
                                }
                                .controlSize(.small)
                            }
                            sliderRow("이미지 크기", value: settings.model.watermark.imageScale, range: 0.05...0.5) { v in
                                settings.model.watermark.imageScale = v
                            }
                        }

                        sliderRow("투명도", value: settings.model.watermark.opacity, range: 0.1...1.0) { v in
                            settings.model.watermark.opacity = v
                        }
                        Picker("위치", selection: $settings.model.watermark.position) {
                            Text("좌측 상단").tag(WatermarkPosition.topLeft)
                            Text("중앙 상단").tag(WatermarkPosition.topCenter)
                            Text("우측 상단").tag(WatermarkPosition.topRight)
                            Text("좌측 중앙").tag(WatermarkPosition.middleLeft)
                            Text("정중앙").tag(WatermarkPosition.center)
                            Text("우측 중앙").tag(WatermarkPosition.middleRight)
                            Text("좌측 하단").tag(WatermarkPosition.bottomLeft)
                            Text("중앙 하단").tag(WatermarkPosition.bottomCenter)
                            Text("우측 하단").tag(WatermarkPosition.bottomRight)
                        }
                        sliderRow("가로 여백 (X)", value: settings.model.watermark.marginX, range: -200...200) { v in
                            settings.model.watermark.marginX = v
                        }
                        sliderRow("세로 여백 (Y)", value: settings.model.watermark.marginY, range: -200...200) { v in
                            settings.model.watermark.marginY = v
                        }
                    }
                    .padding(.top, 6)
                }
            }
            Divider()
            Text("PNG 저장 시 투명도가 그대로 유지됩니다.")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private var canvasSizeSection: some View {
        let doc = viewModel.document
        let exp = doc.canvasExpansion
        let currentW = Int(doc.canvasSize.width.rounded())
        let currentH = Int(doc.canvasSize.height.rounded())
        let origW = Int(doc.originalCanvasSize.width.rounded())
        let origH = Int(doc.originalCanvasSize.height.rounded())

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("캔버스 크기 확장")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(currentW) × \(currentH) px")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            if exp.isExpanded {
                Text("원본 크기: \(origW) × \(origH) px")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            // Target width / height input
            HStack(spacing: 6) {
                CanvasDimensionField(label: "너비", value: Double(currentW), minValue: Double(origW)) { newW in
                    viewModel.setCanvasTargetSize(width: CGFloat(newW))
                }
                CanvasDimensionField(label: "높이", value: Double(currentH), minValue: Double(origH)) { newH in
                    viewModel.setCanvasTargetSize(height: CGFloat(newH))
                }
            }

            // Quick uniform expand buttons
            HStack(spacing: 4) {
                ForEach([50, 100, 200], id: \.self) { delta in
                    Button("+\(delta)px") {
                        viewModel.expandCanvasUniformly(by: CGFloat(delta))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .background(Color.secondary.opacity(0.12))
                    .cornerRadius(4)
                    .buttonStyle(.plain)
                    .help("상하좌우 모두 \(delta)px 확장")
                }
            }

            sliderRow("상단 (Top)", value: Double(exp.top), range: 0...2000) { v in
                viewModel.setCanvasExpansion(top: CGFloat(v))
            }
            sliderRow("하단 (Bottom)", value: Double(exp.bottom), range: 0...2000) { v in
                viewModel.setCanvasExpansion(bottom: CGFloat(v))
            }
            sliderRow("좌측 (Left)", value: Double(exp.left), range: 0...2000) { v in
                viewModel.setCanvasExpansion(left: CGFloat(v))
            }
            sliderRow("우측 (Right)", value: Double(exp.right), range: 0...2000) { v in
                viewModel.setCanvasExpansion(right: CGFloat(v))
            }

            Button {
                viewModel.selectedLayerIDs.removeAll()
                viewModel.croppingLayerID = nil
                viewModel.selectedTool = .expand
            } label: {
                HStack(spacing: 6) {
                    ExpandToolIcon()
                        .frame(width: 14, height: 14)
                    Text("확장 도구 열기 (드래그 / px · %)")
                }
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(theme.accent.opacity(0.14))
                    .foregroundColor(theme.accent)
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)

            Button {
                viewModel.resetCanvasExpansion()
            } label: {
                Label("원본 크기로 되돌리기", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(exp.isExpanded ? theme.accent.opacity(0.16) : Color.secondary.opacity(0.08))
                    .foregroundColor(exp.isExpanded ? theme.accent : .secondary)
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)
            .disabled(!exp.isExpanded)
        }
        .disabled(!viewModel.hasContent)
        .opacity(viewModel.hasContent ? 1.0 : 0.5)
    }

    // MARK: - Reusable Controls

    private func sliderRow(_ title: String, value: Double, range: ClosedRange<Double>, onChange: @escaping (Double) -> Void) -> some View {
        CompactSliderRow(title: title, value: value, range: range, onChange: onChange)
    }

    private func colorRow(_ title: String, color: CodableColor, onChange: @escaping (CodableColor) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            PhotoshopColorPickerButton(color: color, supportsOpacity: true, onChange: onChange)
        }
    }

    private func shadowEditor(_ title: String, shadow: ShadowStyle, onChange: @escaping (ShadowStyle) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: Binding(
                get: { shadow.isEnabled },
                set: { v in var s = shadow; s.isEnabled = v; onChange(s) }
            ))

            if shadow.isEnabled {
                Picker("형식", selection: Binding(
                    get: { shadow.mode },
                    set: { v in
                        var s = shadow
                        s.mode = v
                        onChange(s)
                    }
                )) {
                    ForEach(ShadowMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                sliderRow("농도", value: shadow.opacity, range: 0...1) { v in var s = shadow; s.opacity = v; onChange(s) }
                sliderRow("크기(블러)", value: shadow.radius, range: 0...60) { v in var s = shadow; s.radius = v; onChange(s) }
                if shadow.mode == .directional {
                    sliderRow("거리", value: shadow.distance, range: 0...60) { v in var s = shadow; s.distance = v; onChange(s) }
                    sliderRow("각도 (°)", value: shadow.angle, range: 0...360) { v in var s = shadow; s.angle = v; onChange(s) }
                }
                colorRow("그림자 색", color: shadow.color) { c in var s = shadow; s.color = c; onChange(s) }
            }
        }
    }

    private func borderEditor(_ title: String, border: BorderStyle, onChange: @escaping (BorderStyle) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: Binding(
                get: { border.isEnabled },
                set: { v in var b = border; b.isEnabled = v; onChange(b) }
            ))
            if border.isEnabled {
                sliderRow("모서리 라운드", value: border.cornerRadius, range: 0...60) { v in var b = border; b.cornerRadius = v; onChange(b) }
                sliderRow("테두리 두께", value: border.width, range: 0...20) { v in var b = border; b.width = v; onChange(b) }
                colorRow("테두리 색", color: border.color) { c in var b = border; b.color = c; onChange(b) }
                Toggle("점선", isOn: Binding(
                    get: { border.isDashed },
                    set: { v in var b = border; b.isDashed = v; onChange(b) }
                ))
            }
        }
    }

    // MARK: - Mutators

    private func selectedMatchingCount(for primaryID: UUID) -> Int {
        let selected = viewModel.document.layers.filter { viewModel.selectedLayerIDs.contains($0.id) }
        guard let primary = selected.first(where: { $0.id == primaryID }) else { return 1 }
        return selected.filter { isSameLayerCategory($0.content, primary.content) }.count
    }

    private func isSameLayerCategory(_ a: LayerContent, _ b: LayerContent) -> Bool {
        switch (a, b) {
        case (.shape, .shape), (.text, .text), (.stamp, .stamp),
             (.customIcon, .customIcon), (.mosaic, .mosaic), (.image, .image):
            return true
        default:
            return false
        }
    }

    private func targetLayerIDsForBulkEdit(primaryID: UUID) -> [UUID] {
        if viewModel.selectedLayerIDs.count > 1, viewModel.selectedLayerIDs.contains(primaryID) {
            return Array(viewModel.selectedLayerIDs)
        }
        return [primaryID]
    }

    private func updateShape(id: UUID, _ mutate: (inout ShapeProperties) -> Void) {
        let targetIDs = targetLayerIDsForBulkEdit(primaryID: id)
        viewModel.pushUndoSnapshot()
        for targetID in targetIDs {
            viewModel.updateLayer(id: targetID) { layer in
                if case .shape(var p) = layer.content {
                    mutate(&p)
                    layer.content = .shape(p)
                    if targetID == id {
                        viewModel.recordShapeDefaults(from: p)
                    }
                }
            }
        }
    }
    private func updateText(id: UUID, _ mutate: (inout TextProperties) -> Void) {
        let targetIDs = targetLayerIDsForBulkEdit(primaryID: id)
        viewModel.pushUndoSnapshot()
        for targetID in targetIDs {
            viewModel.updateLayer(id: targetID) { layer in
                if case .text(var p) = layer.content {
                    mutate(&p)
                    layer.content = .text(p)
                    let center = CGPoint(x: layer.frame.midX, y: layer.frame.midY)
                    layer.frame = CanvasRenderer.idealTextFrame(for: p, centeredAt: center)
                }
            }
        }
    }
    private func updateStamp(id: UUID, _ mutate: (inout StampProperties) -> Void) {
        let targetIDs = targetLayerIDsForBulkEdit(primaryID: id)
        viewModel.pushUndoSnapshot()
        for targetID in targetIDs {
            viewModel.updateLayer(id: targetID) { layer in
                if case .stamp(var p) = layer.content {
                    mutate(&p)
                    layer.content = .stamp(p)
                }
            }
        }
    }
    private func updateCustomIcon(id: UUID, _ mutate: (inout CustomIconProperties) -> Void) {
        let targetIDs = targetLayerIDsForBulkEdit(primaryID: id)
        viewModel.pushUndoSnapshot()
        for targetID in targetIDs {
            viewModel.updateLayer(id: targetID) { layer in
                if case .customIcon(var p) = layer.content {
                    mutate(&p)
                    layer.content = .customIcon(p)
                }
            }
        }
    }
    private func updateMosaic(id: UUID, _ mutate: (inout MosaicProperties) -> Void) {
        let targetIDs = targetLayerIDsForBulkEdit(primaryID: id)
        viewModel.pushUndoSnapshot()
        for targetID in targetIDs {
            viewModel.updateLayer(id: targetID) { layer in
                if case .mosaic(var p) = layer.content {
                    mutate(&p)
                    layer.content = .mosaic(p)
                }
            }
        }
    }

    private func pickWatermarkImage() {
        let panel = NSOpenPanel()
        panel.title = "워터마크 이미지 선택"
        var types: [UTType] = [.png, .jpeg, .svg]
        if let svg = UTType(filenameExtension: "svg"), !types.contains(svg) {
            types.append(svg)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            settings.model.watermark.imagePath = url.path
        }
    }
}

/// Categorized embedded-font picker popover with live "한글字KRgil" preview.
private struct EmbeddedFontPickerButton: View {
    let selectedFontName: String
    let onSelect: (String) -> Void

    @ObservedObject private var fontManager = EmbeddedFontManager.shared
    @State private var isPresented = false
    @State private var selectedCategory: String = "전체"

    private let previewSample = "한글字KRgil"
    private let panelBackground = Color(red: 0.13, green: 0.13, blue: 0.15)
    private let rowBackground = Color(red: 0.19, green: 0.19, blue: 0.22)
    private let highlightBlue = Color(red: 0.18, green: 0.58, blue: 1.0)
    private let categoryGold = Color(red: 1.0, green: 0.78, blue: 0.24)

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fontManager.displayName(for: selectedFontName))
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Text(previewSample)
                        .font(Font(fontManager.nsFont(for: selectedFontName, size: 14)))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.14))
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("내장 폰트 선택")
                        .font(.headline)
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(filteredCategories.reduce(0) { $0 + $1.families.count })종")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white.opacity(0.65))
                }

                // Category filter chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        categoryChip("전체")
                        ForEach(fontManager.categories) { cat in
                            categoryChip(cat.name)
                        }
                    }
                }

                // Column header
                HStack(spacing: 10) {
                    Text("폰트 이름")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.65))
                        .frame(width: 150, alignment: .leading)
                    Text("미리보기")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.65))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 8)

                Divider()
                    .background(Color.white.opacity(0.18))

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(filteredCategories) { cat in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(cat.name)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(categoryGold)
                                    .padding(.horizontal, 4)

                                ForEach(cat.families) { fam in
                                    let isSelected = fam.weights.contains { $0.postScriptName == selectedFontName }
                                    let representative = fam.weights.first(where: { $0.postScriptName == selectedFontName }) ?? fam.defaultFont
                                    Button {
                                        onSelect(representative.postScriptName)
                                        isPresented = false
                                    } label: {
                                        HStack(spacing: 10) {
                                            // Left column: font family name (+ weight count badge)
                                            HStack(spacing: 4) {
                                                Text(fam.name)
                                                    .font(.caption.weight(isSelected ? .bold : .medium))
                                                    .foregroundColor(isSelected ? .white : .white.opacity(0.88))
                                                    .lineLimit(1)
                                                if fam.weights.count > 1 {
                                                    Text("\(fam.weights.count)")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundColor(.white.opacity(0.85))
                                                        .padding(.horizontal, 4)
                                                        .padding(.vertical, 1)
                                                        .background(Color.white.opacity(0.16))
                                                        .cornerRadius(4)
                                                }
                                            }
                                            .frame(width: 150, alignment: .leading)

                                            Rectangle()
                                                .fill(Color.white.opacity(0.12))
                                                .frame(width: 1, height: 22)

                                            // Right column: left-aligned preview
                                            Text(previewSample)
                                                .font(Font(fontManager.nsFont(for: representative.postScriptName, size: 17)))
                                                .foregroundColor(.white)
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)

                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundColor(highlightBlue)
                                            }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(isSelected ? highlightBlue.opacity(0.32) : rowBackground)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6)
                                                .stroke(isSelected ? highlightBlue : Color.clear, lineWidth: 1.5)
                                        )
                                        .cornerRadius(6)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 420, height: 480)
            .background(panelBackground)
            .background(AccentScrollApplier(accentColor: highlightBlue))
            .preferredColorScheme(.dark)
        }
    }

    private var filteredCategories: [EmbeddedFontCategory] {
        if selectedCategory == "전체" {
            return fontManager.categories
        }
        return fontManager.categories.filter { $0.name == selectedCategory }
    }

    private func categoryChip(_ name: String) -> some View {
        Button {
            selectedCategory = name
        } label: {
            Text(name)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(selectedCategory == name ? highlightBlue : rowBackground)
                .foregroundColor(.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(selectedCategory == name ? highlightBlue : Color.white.opacity(0.15), lineWidth: 1)
                )
                .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }
}

/// Compact single-line Inspector slider row:
/// Single-line right-aligned numeric NSTextField wrapper that avoids macOS SwiftUI
/// plain TextField blank/clipped rendering bugs after pressing Enter.
private struct NumericInputField: NSViewRepresentable {
    let value: Double
    let range: ClosedRange<Double>
    let isFractional: Bool
    let textColor: NSColor
    let onCommit: (Double) -> Void
    let onFocusChange: (Bool) -> Void

    private var formattedValue: String {
        Self.format(value, isFractional: isFractional)
    }

    private static func format(_ v: Double, isFractional: Bool) -> String {
        isFractional ? String(format: "%.2f", v) : String(format: "%.0f", v)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.alignment = .right
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        field.textColor = textColor
        field.stringValue = formattedValue
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = textColor
        if !context.coordinator.isEditing {
            let formatted = formattedValue
            if nsView.stringValue != formatted {
                nsView.stringValue = formatted
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NumericInputField
        var isEditing = false

        init(parent: NumericInputField) {
            self.parent = parent
        }

        private func commit(from field: NSTextField) -> String {
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let parsed = Double(trimmed) else {
                let fallback = NumericInputField.format(parent.value, isFractional: parent.isFractional)
                field.stringValue = fallback
                return fallback
            }
            let raw = parent.isFractional ? parsed : parsed.rounded()
            let clamped = min(parent.range.upperBound, max(parent.range.lowerBound, raw))
            let formatted = NumericInputField.format(clamped, isFractional: parent.isFractional)
            parent.onCommit(clamped)
            field.stringValue = formatted
            return formatted
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
            parent.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if isEditing {
                isEditing = false
                _ = commit(from: field)
                parent.onFocusChange(false)
            }
            // Ensure the cell redraws cleanly without a stale scroll offset.
            field.needsDisplay = true
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                isEditing = false
                let formatted = commit(from: field)
                parent.onFocusChange(false)
                field.window?.makeFirstResponder(nil)
                field.stringValue = formatted
                field.needsDisplay = true
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                isEditing = false
                let fallback = NumericInputField.format(parent.value, isFractional: parent.isFractional)
                field.stringValue = fallback
                parent.onFocusChange(false)
                field.window?.makeFirstResponder(nil)
                field.needsDisplay = true
                return true
            }
            return false
        }
    }
}

/// [Label]  [=== slim track ===]  [editable numeric field]
/// - Supports clearing the text field completely and typing a value directly.
/// - Commits on Enter (Return).
private struct CompactSliderRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var isEditing: Bool = false

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var isFractional: Bool {
        range.upperBound <= 1.5
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .frame(width: 84, alignment: .leading)

            // Slim custom drag bar
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let span = max(0.0001, range.upperBound - range.lowerBound)
                let ratio = min(1, max(0, (value - range.lowerBound) / span))
                let knobX = CGFloat(ratio) * width

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.sliderTrack)
                        .frame(height: 3)

                    Capsule()
                        .fill(theme.accent)
                        .frame(width: max(0, knobX), height: 3)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .overlay(
                            Circle()
                                .stroke(theme.isDark ? Color.clear : theme.accent.opacity(0.6), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.25), radius: 1.5, x: 0, y: 0.5)
                        .offset(x: knobX - 5.5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let t = min(1, max(0, Double(gesture.location.x / width)))
                            let newVal = range.lowerBound + t * span
                            let rounded = isFractional ? (newVal * 100).rounded() / 100 : newVal.rounded()
                            onChange(rounded)
                        }
                )
            }
            .frame(height: 18)

            NumericInputField(
                value: value,
                range: range,
                isFractional: isFractional,
                textColor: NSColor(theme.primaryText),
                onCommit: onChange,
                onFocusChange: { isEditing = $0 }
            )
            .frame(width: 34, height: 15)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(theme.surfaceBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isEditing ? theme.accent : theme.border, lineWidth: 1)
            )
            .cornerRadius(4)
        }
        .frame(height: 22)
    }
}

/// Compact labeled numeric field for entering target canvas width/height.
private struct CanvasDimensionField: View {
    let label: String
    let value: Double
    let minValue: Double
    var maxValue: Double = 20000
    var unitSuffix: String = ""
    let onCommit: (Double) -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var isEditing: Bool = false

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            HStack(spacing: 2) {
                NumericInputField(
                    value: value,
                    range: minValue...maxValue,
                    isFractional: false,
                    textColor: NSColor(theme.primaryText),
                    onCommit: onCommit,
                    onFocusChange: { isEditing = $0 }
                )
                .frame(height: 15)
                if !unitSuffix.isEmpty {
                    Text(unitSuffix)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .background(theme.surfaceBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isEditing ? theme.accent : theme.border, lineWidth: 1)
            )
            .cornerRadius(4)
        }
    }
}
