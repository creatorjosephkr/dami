import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension NSPasteboard.PasteboardType {
    static let damiCustomIconID = NSPasteboard.PasteboardType("com.dami.custom-icon-id")
}

struct StampPanelView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var iconStore = CustomIconStore.shared
    @ObservedObject var settings = AppSettings.shared

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("기본 스탬프")
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(StampKind.allCases) { kind in
                    let isSelected = viewModel.selectedTool == .stamp && viewModel.activeStampKind == kind
                    Button {
                        viewModel.activeStampKind = kind
                        viewModel.selectedTool = .stamp
                    } label: {
                        Image(systemName: stampIcon(for: kind))
                            .font(.system(size: 19))
                            .foregroundColor(theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(isSelected ? theme.accent.opacity(0.16) : Color.clear)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? theme.accent.opacity(0.7) : Color.clear, lineWidth: 1.2)
                            )
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(Color.white)
            .cornerRadius(8)

            HStack {
                Text("다음 숫자")
                    .font(.caption)
                Spacer()
                Stepper("\(viewModel.nextStampNumber)", value: $viewModel.nextStampNumber, in: 1...99)
                    .font(.caption.monospacedDigit())
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("아이콘")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        let added = iconStore.presentImportPanel()
                        if let first = added.first {
                            viewModel.activeCustomIconID = first.id
                            viewModel.selectedTool = .customIcon
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .help("SVG 또는 PNG 아이콘 등록")
                }

                if iconStore.items.isEmpty {
                    Text("SVG / PNG\n+ 버튼 또는\n개체 드래그로 추가")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .background(Color.secondary.opacity(0.06))
                        .cornerRadius(6)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 50))], spacing: 6) {
                            ForEach(iconStore.items) { item in
                                CustomIconCell(
                                    item: item,
                                    isSelected: viewModel.selectedTool == .customIcon && viewModel.activeCustomIconID == item.id,
                                    onSelect: {
                                        viewModel.activeCustomIconID = item.id
                                        viewModel.selectedTool = .customIcon
                                    },
                                    onDelete: {
                                        iconStore.deleteIcon(id: item.id)
                                        if viewModel.activeCustomIconID == item.id {
                                            viewModel.activeCustomIconID = iconStore.items.first?.id
                                        }
                                    }
                                )
                            }
                        }
                        .padding(6)
                    }
                    .background(Color.white)
                    .cornerRadius(8)
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(ScreenRectDropZoneTracker(zoneID: "stampPanelCustomIcons"))
            .overlay(
                Group {
                    if iconStore.isCanvasDragHoveringDropZone {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.accent.opacity(0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            )
                            .overlay(
                                VStack(spacing: 4) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                    Text("놓아서 아이콘 등록")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .multilineTextAlignment(.center)
                                }
                                .foregroundColor(theme.accent)
                                .padding(8)
                                .background(Color.white.opacity(0.92))
                                .cornerRadius(8)
                                .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 2)
                            )
                            .allowsHitTesting(false)
                    }
                }
            )
            .animation(.easeOut(duration: 0.14), value: iconStore.isCanvasDragHoveringDropZone)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func stampIcon(for kind: StampKind) -> String {
        switch kind {
        case .circleNumber: return "1.circle.fill"
        case .squareNumber: return "1.square.fill"
        case .arrowRight: return "arrow.right.circle.fill"
        case .checkMark: return "checkmark.circle.fill"
        case .pin: return "mappin.circle.fill"
        case .exclamation: return "exclamationmark.circle.fill"
        case .settings: return "gearshape.fill"
        case .folder: return "folder.fill"
        case .search: return "magnifyingglass"
        case .copy: return "doc.on.doc.fill"
        case .thumbsUp: return "hand.thumbsup.fill"
        case .thumbsDown: return "hand.thumbsdown.fill"
        case .plus: return "plus.circle.fill"
        case .minus: return "minus.circle.fill"
        case .multiply: return "multiply.circle.fill"
        case .divide: return "divide.circle.fill"
        case .plusMinus: return "plusminus.circle.fill"
        case .equal: return "equal.circle.fill"
        }
    }
}

struct ScreenRectDropZoneTracker: NSViewRepresentable {
    let zoneID: String

    func makeNSView(context: Context) -> ScreenRectTrackerNSView {
        let view = ScreenRectTrackerNSView()
        view.zoneID = zoneID
        return view
    }

    func updateNSView(_ nsView: ScreenRectTrackerNSView, context: Context) {
        nsView.zoneID = zoneID
        nsView.registerIfNeeded()
    }

    static func dismantleNSView(_ nsView: ScreenRectTrackerNSView, coordinator: ()) {
        nsView.unregister()
    }
}

final class ScreenRectTrackerNSView: NSView {
    var zoneID: String = ""

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            registerIfNeeded()
        } else {
            unregister()
        }
    }

    func registerIfNeeded() {
        guard !zoneID.isEmpty else { return }
        let id = zoneID
        CustomIconStore.shared.registerDropZone(id: id) { [weak self] in
            guard let self, let window = self.window, window.isVisible, !window.isMiniaturized else {
                return nil
            }
            let rectInWindow = self.convert(self.bounds, to: nil)
            return window.convertToScreen(rectInWindow)
        }
    }

    func unregister() {
        guard !zoneID.isEmpty else { return }
        CustomIconStore.shared.unregisterDropZone(id: zoneID)
    }
}

private struct CustomIconCell: View {
    let item: CustomIconItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            if let img = CustomIconStore.shared.image(for: item.id) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
            } else {
                Image(systemName: "questionmark.square")
                    .font(.system(size: 22))
                    .frame(width: 30, height: 30)
            }
            Text(item.name)
                .font(.system(size: 9))
                .foregroundColor(.black.opacity(0.85))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .padding(3)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .cornerRadius(6)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .onDrag {
            NSItemProvider(object: ("DAMI_ICON:\(item.id.uuidString)") as NSString)
        }
        .contextMenu {
            Text("\(item.name) (\(item.format.displayName))")
            Divider()
            Button("삭제", role: .destructive, action: onDelete)
        }
    }
}
