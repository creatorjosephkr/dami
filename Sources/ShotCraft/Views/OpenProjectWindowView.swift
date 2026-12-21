import AppKit
import SwiftUI

struct OpenProjectWindowView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var recentStore = RecentProjectsStore.shared
    @ObservedObject var settings = AppSettings.shared
    let onClose: () -> Void

    @State private var hoveredID: UUID? = nil
    @State private var selectedID: UUID? = nil

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var selectedEntry: RecentProjectEntry? {
        guard let selectedID else { return nil }
        return recentStore.items.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text("최근 프로젝트")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(theme.primaryText)
                Text("\(recentStore.items.count) / \(RecentProjectsStore.maxCount)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.buttonBackground)
                    .cornerRadius(10)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            // Recent project icon grid (up to 5 items)
            Group {
                if recentStore.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "folder.badge.questionmark")
                            .font(.system(size: 36, weight: .light))
                            .foregroundColor(theme.secondaryText.opacity(0.6))
                        Text("최근 열어본 프로젝트가 없습니다.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(theme.primaryText.opacity(0.85))
                        Text("아래 '프로젝트 찾기' 버튼을 눌러 .dami 파일을 선택하세요.")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(recentStore.items.prefix(RecentProjectsStore.maxCount)) { entry in
                            recentProjectCard(entry)
                        }
                        if recentStore.items.count < RecentProjectsStore.maxCount {
                            ForEach(0..<(RecentProjectsStore.maxCount - recentStore.items.count), id: \.self) { _ in
                                placeholderCard
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }

            Divider()

            // Footer action buttons
            HStack(spacing: 10) {
                Text("목록 선택 후 열기")
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText)

                Spacer()

                Button("닫기") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)

                Button {
                    if viewModel.openProjectFromPanel() {
                        onClose()
                    }
                } label: {
                    Label("프로젝트 찾기", systemImage: "folder")
                }
                .controlSize(.large)

                Button {
                    if let entry = selectedEntry {
                        openRecent(entry)
                    }
                } label: {
                    Text("프로젝트 열기")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedEntry == nil)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 720, height: 320)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }

    private func recentProjectCard(_ entry: RecentProjectEntry) -> some View {
        let isHovered = hoveredID == entry.id
        let isSelected = selectedID == entry.id
        let exists = entry.fileExists

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.surfaceBackground)
                    if let thumb = recentStore.thumbnail(for: entry) {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFit()
                            .padding(6)
                            .opacity(exists ? 1.0 : 0.45)
                    } else {
                        Image(systemName: "doc")
                            .font(.system(size: 28, weight: .light))
                            .foregroundColor(theme.secondaryText.opacity(0.6))
                    }
                    if !exists {
                        VStack {
                            Spacer()
                            Text("파일 없음")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.7))
                                .cornerRadius(4)
                                .padding(.bottom, 6)
                        }
                    }
                }
                .frame(width: 112, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isSelected ? theme.accent : (isHovered ? theme.accent.opacity(0.55) : theme.border),
                            lineWidth: isSelected ? 2.5 : (isHovered ? 1.5 : 1)
                        )
                )

                VStack(spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 11.5, weight: isSelected ? .bold : .semibold))
                        .foregroundColor(exists ? theme.primaryText : theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: 112)
                    Text(entry.formattedDate)
                        .font(.system(size: 10))
                        .foregroundColor(theme.secondaryText)
                }
            }
            .padding(8)
            .background(
                isSelected
                    ? theme.accent.opacity(0.16)
                    : (isHovered ? theme.accent.opacity(0.08) : Color.clear)
            )
            .cornerRadius(10)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                selectedID = entry.id
                openRecent(entry)
            }
            .onTapGesture(count: 1) {
                selectedID = entry.id
            }
            .help(entry.path)
            .contextMenu {
                Button("열기") {
                    selectedID = entry.id
                    openRecent(entry)
                }
                if exists {
                    Button("Finder에서 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                    }
                }
                Divider()
                Button("최근 목록에서 제거", role: .destructive) {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                }
            }

            if isHovered {
                Button {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                    hoveredID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 16, height: 16)
                        .background(Color.black.opacity(0.7))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("목록에서 제거")
            }
        }
        .onHover { hovering in
            hoveredID = hovering ? entry.id : (hoveredID == entry.id ? nil : hoveredID)
        }
    }

    private var placeholderCard: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundColor(theme.border.opacity(0.65))
                .frame(width: 112, height: 92)
                .overlay(
                    Image(systemName: "plus.rectangle.on.folder")
                        .font(.system(size: 18, weight: .light))
                        .foregroundColor(theme.secondaryText.opacity(0.35))
                )
            Text("비어 있음")
                .font(.system(size: 10.5))
                .foregroundColor(theme.secondaryText.opacity(0.45))
                .frame(height: 28, alignment: .top)
        }
        .padding(8)
        .allowsHitTesting(false)
    }

    private func openRecent(_ entry: RecentProjectEntry) {
        let resolvedURL = recentStore.resolveURL(for: entry)
        guard FileManager.default.fileExists(atPath: resolvedURL.path) else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "프로젝트 파일을 찾을 수 없습니다."
            alert.informativeText = "\(entry.path)\n\n파일이 이동되었거나 삭제되었습니다. 최근 목록에서 제거하시겠습니까?"
            alert.addButton(withTitle: "목록에서 제거")
            alert.addButton(withTitle: "닫기")
            if alert.runModal() == .alertFirstButtonReturn {
                recentStore.remove(id: entry.id)
            }
            return
        }
        if viewModel.openProject(from: resolvedURL) {
            onClose()
        }
    }
}
