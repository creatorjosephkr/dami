import AppKit
import SwiftUI

private enum RecentProjectViewMode: String, CaseIterable, Identifiable {
    case icon
    case list

    var id: String { rawValue }

    var label: String {
        switch self {
        case .icon: return "아이콘"
        case .list: return "목록"
        }
    }

    var systemImage: String {
        switch self {
        case .icon: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

private enum RecentProjectSortOrder: String, CaseIterable, Identifiable {
    case recentDate
    case name

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recentDate: return "최근 날짜"
        case .name: return "이름"
        }
    }
}

struct OpenProjectWindowView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var recentStore = RecentProjectsStore.shared
    @ObservedObject var settings = AppSettings.shared
    let onClose: () -> Void

    @State private var hoveredID: UUID? = nil
    @State private var selectedID: UUID? = nil
    @State private var viewMode: RecentProjectViewMode = .icon
    @State private var sortOrder: RecentProjectSortOrder = .recentDate
    @State private var searchText: String = ""

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var filteredAndSortedItems: [RecentProjectEntry] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = trimmed.isEmpty
            ? recentStore.items
            : recentStore.items.filter {
                $0.name.lowercased().contains(trimmed) || $0.path.lowercased().contains(trimmed)
            }
        switch sortOrder {
        case .recentDate:
            return filtered.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        case .name:
            return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private var selectedEntry: RecentProjectEntry? {
        guard let selectedID else { return nil }
        guard let entry = recentStore.items.first(where: { $0.id == selectedID }),
              entry.fileExists else {
            return nil
        }
        return entry
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(theme.accent)
                Text("최근 프로젝트")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(theme.primaryText)
                Text("\(filteredAndSortedItems.count)개")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.buttonBackground)
                    .cornerRadius(10)

                Spacer()

                // Search box
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.secondaryText)
                    TextField("프로젝트 검색...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 170)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(theme.border, lineWidth: 1)
                )
                .cornerRadius(7)

                // Sort picker
                Picker("정렬", selection: $sortOrder) {
                    ForEach(RecentProjectSortOrder.allCases) { order in
                        Text(order.label).tag(order)
                    }
                }
                .labelsHidden()
                .frame(width: 100)

                // View mode toggle (Icon / List)
                Picker("보기", selection: $viewMode) {
                    ForEach(RecentProjectViewMode.allCases) { mode in
                        Image(systemName: mode.systemImage)
                            .help(mode.label)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 72)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            // Scrollable Recent project list / grid (unlimited)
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
                } else if filteredAndSortedItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 30, weight: .light))
                            .foregroundColor(theme.secondaryText.opacity(0.55))
                        Text("'\(searchText)' 검색 결과가 없습니다.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        if viewMode == .icon {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 130, maximum: 152), spacing: 12)],
                                spacing: 12
                            ) {
                                ForEach(filteredAndSortedItems) { entry in
                                    recentProjectCard(entry)
                                }
                            }
                            .padding(18)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(filteredAndSortedItems) { entry in
                                    recentProjectRow(entry)
                                }
                            }
                            .padding(16)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider()

            // Footer action buttons
            HStack(spacing: 10) {
                Text("목록 선택 후 열기 · 없는 파일은 선택 불가")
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
        .frame(minWidth: 740, minHeight: 460)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }

    private func recentProjectCard(_ entry: RecentProjectEntry) -> some View {
        let exists = entry.fileExists
        let isHovered = hoveredID == entry.id
        let isSelected = exists && selectedID == entry.id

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
                            .opacity(exists ? 1.0 : 0.35)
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
                                .background(Color.black.opacity(0.72))
                                .cornerRadius(4)
                                .padding(.bottom, 6)
                        }
                    }
                }
                .frame(height: 92)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isSelected ? theme.accent : (isHovered && exists ? theme.accent.opacity(0.55) : theme.border),
                            lineWidth: isSelected ? 2.5 : (isHovered && exists ? 1.5 : 1)
                        )
                )

                VStack(spacing: 2) {
                    Text(entry.name)
                        .font(.system(size: 11.5, weight: isSelected ? .bold : .semibold))
                        .foregroundColor(exists ? theme.primaryText : theme.secondaryText.opacity(0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(entry.formattedDate)
                        .font(.system(size: 10))
                        .foregroundColor(theme.secondaryText.opacity(exists ? 1.0 : 0.6))
                }
            }
            .padding(8)
            .opacity(exists ? 1.0 : 0.58)
            .background(
                isSelected
                    ? theme.accent.opacity(0.16)
                    : (isHovered && exists ? theme.accent.opacity(0.08) : Color.clear)
            )
            .cornerRadius(10)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard exists else { return }
                selectedID = entry.id
                openRecent(entry)
            }
            .onTapGesture(count: 1) {
                guard exists else { return }
                selectedID = entry.id
            }
            .help(exists ? entry.path : "파일을 찾을 수 없습니다: \(entry.path)")
            .contextMenu {
                if exists {
                    Button("열기") {
                        selectedID = entry.id
                        openRecent(entry)
                    }
                    Button("Finder에서 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                    }
                    Divider()
                }
                Button("최근 목록에서 제거", role: .destructive) {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                }
            }

            if !exists || isHovered {
                Button {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                    hoveredID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 18, height: 18)
                        .background(exists ? Color.black.opacity(0.72) : Color.red.opacity(0.85))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(5)
                .help("목록에서 제거")
            }
        }
        .onHover { hovering in
            hoveredID = hovering ? entry.id : (hoveredID == entry.id ? nil : hoveredID)
        }
    }

    private func recentProjectRow(_ entry: RecentProjectEntry) -> some View {
        let exists = entry.fileExists
        let isHovered = hoveredID == entry.id
        let isSelected = exists && selectedID == entry.id

        return ZStack(alignment: .topTrailing) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.surfaceBackground)
                    if let thumb = recentStore.thumbnail(for: entry) {
                        Image(nsImage: thumb)
                            .resizable()
                            .scaledToFit()
                            .padding(3)
                            .opacity(exists ? 1.0 : 0.35)
                    } else {
                        Image(systemName: "doc")
                            .font(.system(size: 16, weight: .light))
                            .foregroundColor(theme.secondaryText.opacity(0.6))
                    }
                }
                .frame(width: 48, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(theme.border, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(size: 12.5, weight: isSelected ? .bold : .semibold))
                            .foregroundColor(exists ? theme.primaryText : theme.secondaryText.opacity(0.6))
                            .lineLimit(1)
                        if !exists {
                            Text("파일 없음")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.black.opacity(0.65))
                                .cornerRadius(4)
                        }
                    }
                    Text(entry.path)
                        .font(.system(size: 10.5))
                        .foregroundColor(theme.secondaryText.opacity(exists ? 0.85 : 0.55))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 10)

                Text(entry.formattedDate)
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText.opacity(exists ? 1.0 : 0.6))
                    .padding(.trailing, (!exists || isHovered) ? 26 : 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .opacity(exists ? 1.0 : 0.58)
            .background(
                isSelected
                    ? theme.accent.opacity(0.16)
                    : (isHovered && exists ? theme.accent.opacity(0.08) : theme.panelBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? theme.accent : theme.border.opacity(0.6), lineWidth: isSelected ? 1.5 : 1)
            )
            .cornerRadius(8)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard exists else { return }
                selectedID = entry.id
                openRecent(entry)
            }
            .onTapGesture(count: 1) {
                guard exists else { return }
                selectedID = entry.id
            }
            .help(exists ? entry.path : "파일을 찾을 수 없습니다: \(entry.path)")
            .contextMenu {
                if exists {
                    Button("열기") {
                        selectedID = entry.id
                        openRecent(entry)
                    }
                    Button("Finder에서 보기") {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                    }
                    Divider()
                }
                Button("최근 목록에서 제거", role: .destructive) {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                }
            }

            if !exists || isHovered {
                Button {
                    if selectedID == entry.id { selectedID = nil }
                    recentStore.remove(id: entry.id)
                    hoveredID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 18, height: 18)
                        .background(exists ? Color.black.opacity(0.72) : Color.red.opacity(0.85))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("목록에서 제거")
            }
        }
        .onHover { hovering in
            hoveredID = hovering ? entry.id : (hoveredID == entry.id ? nil : hoveredID)
        }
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
