import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.openURL) private var openURL
    @State private var showingInstallGuide = false
    @State private var showingInstalledDiagnostics = false
    @State private var installFailureEntry: AppEntry?
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var selectedSource: String? // nil = all sources
    @State private var selectedCategory: String? // nil = all categories
    @State private var onlyUpdates = false
    @State private var selectedEntry: AppEntry?
    @State private var showingAddSource = false
    @State private var showingHistory = false
    @State private var showingDeleteSourceHint = false
    @State private var ignoreAllCount: Int?
    @State private var clearIgnoresCount: Int?
    @State private var showingFolderImporter = false
    @State private var folderError: String?

    #if LCS_DYLIB
    /// dylib edition: no large title (it pushed the toolbar buttons
    /// into a separate row above the title); the title sits in the
    /// toolbar's leading item instead, level with the buttons.
    private static let navTitle = ""
    private static let titleDisplayMode: NavigationBarItem.TitleDisplayMode = .inline
    #else
    private static let navTitle = L10n.t("源浏览器", "Source Browser")
    private static let titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large
    #endif

    /// Sentinel selection for the leading "已安装" chip (not a real category).
    private static let installedCategory = "__installed__"
    private static let favoritesCategory = "__favorites__"

    /// Everything the list UI needs, derived in ONE pass over entries.
    /// Previously baseEntries/categoryCounts/installedCount/
    /// favoritesCount/filteredEntries each re-filtered the whole list
    /// (and rebuilt search haystacks) on every body evaluation, which
    /// froze scrolling while sources refreshed.
    private struct Derived {
        var baseCount = 0
        var installedCount = 0
        var favoritesCount = 0
        var categoryCounts: [(name: String, count: Int)] = []
        var filtered: [AppEntry] = []
    }

    private func derive() -> Derived {
        var derived = Derived()
        var counts: [String: Int] = [:]
        var base: [AppEntry] = []
        base.reserveCapacity(state.entries.count)
        let query = searchText.lowercased()
        for entry in state.entries {
            if onlyUpdates && entry.updateInfo == nil { continue }
            if let selectedSource, entry.sourceName != selectedSource { continue }
            if !query.isEmpty && !entry.searchHaystack.contains(query) { continue }
            base.append(entry)
            if entry.isInstalled { derived.installedCount += 1 }
            if entry.isFavorite { derived.favoritesCount += 1 }
            if let category = entry.categoryName {
                counts[category, default: 0] += 1
            }
        }
        derived.baseCount = base.count
        derived.categoryCounts = counts
            .map { (name: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.name < $1.name
            }
        let filtered: [AppEntry]
        switch selectedCategory {
        case nil:
            filtered = base
        case Self.installedCategory:
            filtered = base.filter(\.isInstalled)
        case Self.favoritesCategory:
            filtered = base.filter(\.isFavorite)
        default:
            filtered = base.filter { $0.categoryName == selectedCategory }
        }
        derived.filtered = EntrySorting.sorted(filtered, order: state.sortOrder)
        return derived
    }

    var body: some View {
        let derived = derive()
        return NavigationStack {
            Group {
                #if LCS_DYLIB
                // Custom header row (title level with the action
                // buttons); the system navigation bar is hidden.
                // A toolbar leading item does not work here: iOS 26
                // collapses wide leading text into an overflow "…".
                mainStack(derived)
                    .toolbar(.hidden, for: .navigationBar)
                #else
                mainStack(derived)
                    .navigationTitle(L10n.t("源浏览器", "Source Browser"))
                    .searchable(text: $searchText, prompt: Text(L10n.t("搜索 App、开发者或 Bundle ID", "Search apps, developers, or Bundle ID")))
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            headerActions
                        }
                    }
                #endif
            }
            .sheet(isPresented: $showingInstalledDiagnostics) {
                InstalledDiagnosticsView()
            }
            .sheet(item: $selectedEntry) { entry in
                AppDetailView(entry: entry)
            }
            .sheet(isPresented: $showingHistory) {
                HistoryView()
                    .environmentObject(state)
            }
            .alert(L10n.t("删除源", "Remove Source"),
                   isPresented: $showingDeleteSourceHint) {
                Button(L10n.t("好", "OK"), role: .cancel) {}
            } message: {
                Text(L10n.t("源与 LiveContainer 原生源页共用同一份列表，删除源请点「LC 原生源页」在原生页面操作。",
                            "Sources are shared with LiveContainer's native Sources page. To remove one, tap \"LC Sources\" and delete it there."))
            }
            .alert(L10n.t("忽略所有更新", "Ignore All Updates"), isPresented: Binding(
                get: { ignoreAllCount != nil },
                set: { if !$0 { ignoreAllCount = nil } }
            )) {
                Button(L10n.t("忽略", "Ignore")) {
                    state.ignoreAllUpdates()
                    ignoreAllCount = nil
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                    ignoreAllCount = nil
                }
            } message: {
                Text(L10n.t("忽略当前 \(ignoreAllCount ?? 0) 个更新？之后这些 App 发布更新的版本时仍会提示。",
                            "Ignore the current \(ignoreAllCount ?? 0) update(s)? Newer releases of these apps will still prompt."))
            }
            .alert(L10n.t("清除全部忽略", "Clear All Ignored"), isPresented: Binding(
                get: { clearIgnoresCount != nil },
                set: { if !$0 { clearIgnoresCount = nil } }
            )) {
                Button(L10n.t("清除", "Clear"), role: .destructive) {
                    state.clearAllIgnoredUpdates()
                    clearIgnoresCount = nil
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                    clearIgnoresCount = nil
                }
            } message: {
                Text(L10n.t("清除全部 \(clearIgnoresCount ?? 0) 条忽略记录？仍为最新版本的更新会重新提示。",
                            "Clear all \(clearIgnoresCount ?? 0) ignored record(s)? Updates that are still the latest version will prompt again."))
            }
            .sheet(isPresented: $showingAddSource) {
                AddSourceView { url in
                    Task { await state.addManualSource(url) }
                }
            }
            .fileImporter(isPresented: $showingFolderImporter,
                          allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    Task {
                        do { try await state.setManualFolder(url) }
                        catch { folderError = error.localizedDescription }
                    }
                case .failure(let error):
                    folderError = error.localizedDescription
                }
            }
            .alert(L10n.t("选择文件夹失败", "Couldn't Select Folder"), isPresented: Binding(
                get: { folderError != nil },
                set: { if !$0 { folderError = nil } }
            )) {
                Button(L10n.t("好", "OK"), role: .cancel) { folderError = nil }
            } message: {
                Text(folderError ?? "")
            }
            .alert(L10n.t("安装使用说明", "How to Install"), isPresented: $showingInstallGuide) {
                Button(L10n.t("好", "OK"), role: .cancel) {}
            } message: {
                Text(InstallLauncher.guidanceText)
            }
            .alert(selfUpdateAlertTitle, isPresented: Binding(
                get: { state.selfUpdateAlert != nil },
                set: { if !$0 { state.selfUpdateAlert = nil } }
            )) {
                if case .updateAvailable(let info) = state.selfUpdateAlert {
                    Button(L10n.t("前往下载", "Download")) {
                        openURL(info.preferredDownloadURL)
                        state.selfUpdateAlert = nil
                    }
                    Button(L10n.t("忽略此版本", "Ignore This Version")) {
                        state.ignoreSelfUpdate(version: info.version)
                    }
                    Button(L10n.t("稍后", "Later"), role: .cancel) { state.selfUpdateAlert = nil }
                } else {
                    Button(L10n.t("好", "OK"), role: .cancel) { state.selfUpdateAlert = nil }
                }
            } message: {
                Text(selfUpdateAlertMessage)
            }
            .alert(L10n.t("无法调起安装", "Couldn't Start Install"), isPresented: Binding(
                get: { installFailureEntry != nil },
                set: { if !$0 { installFailureEntry = nil } }
            )) {
                Button(L10n.t("复制下载链接", "Copy Download Link")) {
                    if let url = installFailureEntry?.downloadURL {
                        UIPasteboard.general.string = url.absoluteString
                    }
                    installFailureEntry = nil
                }
                Button(L10n.t("好", "OK"), role: .cancel) { installFailureEntry = nil }
            } message: {
                Text(L10n.t("未能调起主 LiveContainer 安装。\n\n\(InstallLauncher.guidanceText)\n\n也可以复制下载链接后手动在主 LiveContainer 中安装。", "Couldn't start installation in the primary LiveContainer.\n\n\(InstallLauncher.guidanceText)\n\nYou can also copy the download link and install manually in the primary LiveContainer."))
            }
        }
    }

    /// Dismiss the keyboard when the search field is empty, so
    /// scrolling the list or leaving the Sources tab does not leave
    /// the keyboard covering the screen. With text entered the
    /// keyboard stays, since the user is mid-search.
    private func dismissKeyboardIfSearchEmpty() {
        guard searchText.isEmpty else { return }
        searchFocused = false
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
    }

    @ViewBuilder
    private func mainStack(_ derived: Derived) -> some View {
        VStack(spacing: 0) {
            #if LCS_DYLIB
            dylibHeader
            dylibSearchField
            #endif
            filterBar
            if state.isRefreshing && !state.entries.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("正在更新源…", "Updating sources…"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 4)
            }
            if state.installedAppsFromCache {
                Text(L10n.t("已安装列表包含上次在主 LiveContainer 同步的缓存，在主 LiveContainer 打开一次可刷新", "Installed list includes cache from the last sync in the primary LiveContainer; open there once to refresh"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }
            if state.sourceURLsFromCache {
                Text(L10n.t("源列表来自上次同步（副实例无法直接读取主 LC 源）", "Source list from last sync (secondary instances can't read the primary LC sources directly)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }
            if derived.baseCount > 0 {
                categoryChips(derived)
            }
            content(derived)
                // Horizontal swipe cycles categories (wrapping both
                // ways). Simultaneous so list scrolling and card taps
                // keep working; only a clearly horizontal drag counts.
                // Attached to content (list AND empty states) so an
                // empty category can be swiped out of; the chip strip
                // above keeps its own horizontal scrolling.
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30)
                        .onEnded { value in
                            switchCategory(translation: value.translation,
                                           derived: derived)
                        }
                )
        }
        .background(Color(.systemGroupedBackground))
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("LCSOverlayWillHide"))) { _ in
            dismissKeyboardIfSearchEmpty()
        }
    }

    /// Menu (+) and refresh actions, shared by the IPA toolbar and
    /// the dylib custom header.
    @ViewBuilder
    private var headerActions: some View {
        Menu {
            Button {
                showingAddSource = true
            } label: {
                Label(L10n.t("手动添加源 URL", "Add Source URL Manually"), systemImage: "link.badge.plus")
            }
            Button {
                showingFolderImporter = true
            } label: {
                Label(L10n.t("选择 LiveContainer 文件夹", "Choose LiveContainer Folder"), systemImage: "folder")
            }
            if state.hasManualFolder {
                Button(role: .destructive) {
                    Task { await state.clearManualFolder() }
                } label: {
                    Label(L10n.t("清除已选文件夹", "Clear Selected Folder"), systemImage: "folder.badge.minus")
                }
            }
            if !state.manualSourceURLs.isEmpty {
                Divider()
                ForEach(state.manualSourceURLs, id: \.absoluteString) { url in
                    Button(role: .destructive) {
                        Task { await state.removeManualSource(url) }
                    } label: {
                        Label(L10n.t("移除未同步手动源 \(url.host ?? url.absoluteString)", "Remove Unsynced Source \(url.host ?? url.absoluteString)"),
                              systemImage: "trash")
                    }
                }
            }
            Divider()
            Button {
                showingHistory = true
            } label: {
                Label(L10n.t("历史记录（备份/恢复）", "History (Backup / Restore)"),
                      systemImage: "clock.arrow.circlepath")
            }
            if state.updateCount > 0 {
                Button {
                    ignoreAllCount = state.updateCount
                } label: {
                    Label(L10n.t("忽略所有更新（\(state.updateCount)）", "Ignore All Updates (\(state.updateCount))"),
                          systemImage: "bell.slash")
                }
            }
            if !state.ignoredVersions.isEmpty {
                Button {
                    clearIgnoresCount = state.ignoredVersions.count
                } label: {
                    Label(L10n.t("清除全部忽略（\(state.ignoredVersions.count)）", "Clear All Ignored (\(state.ignoredVersions.count))"),
                          systemImage: "bell")
                }
            }
            #if LCS_DYLIB
            Button {
                showingDeleteSourceHint = true
            } label: {
                Label(L10n.t("删除源（在原生源页）", "Remove Source (Native Page)"),
                      systemImage: "trash")
            }
            #endif
            Button {
                showingInstalledDiagnostics = true
            } label: {
                Label(L10n.t("已安装识别诊断", "Installed Detection Diagnostics"), systemImage: "stethoscope")
            }
            Button {
                showingInstallGuide = true
            } label: {
                Label(L10n.t("安装使用说明", "How to Install"), systemImage: "arrow.up.forward.app")
            }
            #if !LCS_DYLIB
            Button {
                Task { await state.checkSelfUpdate(manual: true) }
            } label: {
                Label(state.isCheckingSelfUpdate ? L10n.t("正在检查更新…", "Checking for Updates…") : L10n.t("检查更新", "Check for Updates"),
                      systemImage: "arrow.down.circle")
            }
            .disabled(state.isCheckingSelfUpdate)
            #endif
            Divider()
            Button {
                if let url = URL(string: "https://github.com/HHYWYH/LC-Source-Browser") {
                    openURL(url)
                }
            } label: {
                Label(L10n.t("支持作者 · GitHub 点 Star", "Support the Author · Star on GitHub"), systemImage: "star.fill")
            }
        } label: {
            Image(systemName: "plus.circle")
        }
        Button {
            Task { await state.load(forceNetwork: true) }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .disabled(state.isLoading)
    }

    #if LCS_DYLIB
    private var dylibHeader: some View {
        HStack(alignment: .center) {
            Text(L10n.t("源浏览器", "Source Browser"))
                .font(.largeTitle.weight(.bold))
            Spacer()
            HStack(spacing: 20) {
                headerActions
            }
            .font(.title3)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var dylibSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(text: $searchText, prompt: Text(L10n.t("搜索 App、开发者或 Bundle ID", "Search apps, developers, or Bundle ID"))) { EmptyView() }
                .autocorrectionDisabled()
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemFill), in: Capsule())
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
    #endif

    private var selfUpdateAlertTitle: String {
        switch state.selfUpdateAlert {
        case .updateAvailable(let info): return L10n.t("发现新版本 v\(info.version)", "Version v\(info.version) Available")
        case .upToDate: return L10n.t("已是最新版本", "You're Up to Date")
        case .failed: return L10n.t("检查更新失败", "Update Check Failed")
        case nil: return ""
        }
    }

    private var selfUpdateAlertMessage: String {
        switch state.selfUpdateAlert {
        case .updateAvailable(let info):
            var text = L10n.t("源浏览器有新版本 v\(info.version) 可用。", "A new version of Source Browser, v\(info.version), is available.")
            if let notes = info.notesExcerpt, !notes.isEmpty {
                text += "\n\n" + notes
            }
            if !text.contains("dylib") {
                text += L10n.t("\n\n另有 dylib 版可用：覆盖 LiveContainer「源」页面浏览与检测更新，带可更新数量角标，详见 Release 说明。", "\n\nA dylib edition is also available: it overlays LiveContainer's Sources tab for browsing and update checks, with an update-count badge. See the release notes.")
            }
            return text
        case .upToDate(let current, _):
            return L10n.t("当前版本 v\(current) 已是最新版本。", "Version v\(current) is the latest version.")
        case .failed(let message):
            return message
        case nil:
            return ""
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button(L10n.t("全部源", "All Sources")) { selectedSource = nil }
                ForEach(state.sourceNames, id: \.self) { name in
                    Button(name) { selectedSource = name }
                }
            } label: {
                Label(selectedSource ?? L10n.t("全部源", "All Sources"), systemImage: "line.3.horizontal.decrease.circle")
                    .lineLimit(1)
            }
            Menu {
                ForEach(EntrySortOrder.allCases, id: \.self) { order in
                    Button {
                        state.setSortOrder(order)
                    } label: {
                        if state.sortOrder == order {
                            Label(order.title, systemImage: "checkmark")
                        } else {
                            Text(order.title)
                        }
                    }
                }
            } label: {
                Label(state.sortOrder.title, systemImage: "arrow.up.arrow.down")
                    .lineLimit(1)
            }
            Spacer()
            Toggle(isOn: $onlyUpdates) { Text(L10n.t("仅看可更新", "Updates Only")) }
                .toggleStyle(.switch)
                .fixedSize()
        }
        .font(.subheadline)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// Stable ScrollViewReader ids for the category chips.
    private func chipID(for category: String?) -> String {
        switch category {
        case Self.installedCategory: return "chip-installed"
        case Self.favoritesCategory: return "chip-favorites"
        case nil: return "chip-all"
        default: return "chip-category-\(category ?? "")"
        }
    }

    /// Swipe left/right to move through [已安装, 收藏, 全部, categories…],
    /// wrapping around at both ends (past the last category wraps back
    /// to 已安装, and vice versa).
    private func switchCategory(translation: CGSize, derived: Derived) {
        let dx = translation.width, dy = translation.height
        guard abs(dx) > 60, abs(dx) > abs(dy) * 1.5 else { return }
        let tabs: [String?] = [Self.installedCategory, Self.favoritesCategory, nil]
            + derived.categoryCounts.map { $0.name as String? }
        guard tabs.count > 1 else { return }
        let index = tabs.firstIndex(of: selectedCategory) ?? 2
        let next = (index + (dx < 0 ? 1 : -1) + tabs.count) % tabs.count
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedCategory = tabs[next]
        }
    }

    private func categoryChips(_ derived: Derived) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip(title: L10n.t("已安装", "Installed"), count: derived.installedCount,
                                 isSelected: selectedCategory == Self.installedCategory) {
                        selectedCategory = Self.installedCategory
                    }
                    .id(chipID(for: Self.installedCategory))
                    categoryChip(title: L10n.t("收藏", "Favorites"), count: derived.favoritesCount,
                                 isSelected: selectedCategory == Self.favoritesCategory) {
                        selectedCategory = Self.favoritesCategory
                    }
                    .id(chipID(for: Self.favoritesCategory))
                    categoryChip(title: L10n.t("全部", "All"), count: derived.baseCount,
                                 isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    .id(chipID(for: nil))
                    ForEach(derived.categoryCounts, id: \.name) { item in
                        categoryChip(title: item.name, count: item.count,
                                     isSelected: selectedCategory == item.name) {
                            selectedCategory = item.name
                        }
                        .id(chipID(for: item.name))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .onChange(of: selectedCategory) { newValue in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(chipID(for: newValue), anchor: .center)
                }
            }
        }
    }

    private func categoryChip(title: String, count: Int, isSelected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("\(title) (\(count))")
                .font(.subheadline)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(isSelected ? Color.accentColor
                                       : Color.secondary.opacity(0.12),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func content(_ derived: Derived) -> some View {
        if state.isLoading && state.entries.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text(L10n.t("正在读取源…", "Loading sources…")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.sourceURLs.isEmpty {
            emptyState(
                icon: "tray",
                title: L10n.t("没有找到源", "No Sources Found"),
                message: state.homePath == nil
                    ? L10n.t("未检测到 LiveContainer 环境（LC_HOME_PATH）。请在 LiveContainer 里运行本 App，或手动选择 LiveContainer 的 Documents 文件夹 / 添加源 URL。", "No LiveContainer environment detected (LC_HOME_PATH). Run this app inside LiveContainer, or manually choose LiveContainer's Documents folder / add a source URL.")
                    : L10n.t("LiveContainer 里还没有添加源，或未能读取到源列表。若在副 LiveContainer（灰色图标）中打开，副实例无法直接读取主 LiveContainer 的源列表：请先在主 LiveContainer 中打开一次本 App 同步源列表，之后副实例即可显示；或手动选择文件夹 / 添加源 URL。", "No sources have been added in LiveContainer, or the source list couldn't be read. In a secondary LiveContainer (gray icon), the primary instance's sources can't be read directly: open this app once in the primary LiveContainer to sync the source list, then it will show here; or manually choose a folder / add a source URL."))
        } else if derived.filtered.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                title: onlyUpdates ? L10n.t("没有可更新的 App", "No Updates Available") : L10n.t("没有符合条件的 App", "No Matching Apps"),
                message: state.errors.isEmpty
                    ? L10n.t("试试调整搜索或筛选条件。", "Try adjusting your search or filters.")
                    : L10n.t("部分源读取失败：\n", "Some sources failed to load:\n") + state.errors.joined(separator: "\n"))
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(derived.filtered) { entry in
                        AppCard(entry: entry,
                                downloadPhase: downloads.phase(
                                    for: entry.app.bundleIdentifier),
                                onOpen: { selectedEntry = entry },
                                onInstall: { install(entry) })
                            .equatable()
                            .contextMenu {
                                Button {
                                    state.toggleFavorite(entry)
                                } label: {
                                    Label(entry.isFavorite ? L10n.t("取消收藏", "Unfavorite") : L10n.t("收藏", "Favorites"),
                                          systemImage: entry.isFavorite
                                              ? "star.slash" : "star")
                                }
                                if entry.rawUpdateInfo != nil {
                                    if entry.updateIgnored {
                                        Button {
                                            state.unignoreUpdate(entry)
                                        } label: {
                                            Label(L10n.t("取消忽略此版本", "Unignore This Version"),
                                                  systemImage: "bell")
                                        }
                                    } else {
                                        Button {
                                            state.ignoreUpdate(entry)
                                        } label: {
                                            Label(L10n.t("忽略此版本", "Ignore This Version"),
                                                  systemImage: "bell.slash")
                                        }
                                    }
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .refreshable { await state.load(forceNetwork: true) }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { _ in dismissKeyboardIfSearchEmpty() }
            )
            .overlay(alignment: .bottom) {
                if !state.errors.isEmpty {
                    Text(L10n.t("\(state.errors.count) 个源读取失败，下拉可重试", "\(state.errors.count) source(s) failed to load — pull to retry"))
                        .font(.caption)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 8)
                }
            }
        }
    }

    /// Card install button: install/update jumps straight to LiveContainer;
    /// an up-to-date installed app (or one without a download link) opens
    /// the detail sheet instead.
    private func install(_ entry: AppEntry) {
        // An in-flight download / ready file takes the tap first
        // (cancel / install), even for an up-to-date installed app.
        let phase = downloads.phase(for: entry.app.bundleIdentifier)
        if phase == nil, entry.isInstalled, entry.updateInfo == nil {
            selectedEntry = entry
        } else if let downloadURL = entry.downloadURL {
            InstallFlow.start(
                bundleIdentifier: entry.app.bundleIdentifier,
                downloadURL: downloadURL,
                noteLaunched: {
                    state.noteInstallLaunched(
                        bundleIdentifier: entry.app.bundleIdentifier,
                        expectedVersion: entry.latestVersion?.version,
                        expectedBuildVersion: entry.latestVersion?.buildVersion)
                },
                onFailure: { installFailureEntry = entry })
        } else {
            selectedEntry = entry
        }
    }

    private func emptyState(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button(L10n.t("选择文件夹", "Choose Folder")) { showingFolderImporter = true }
                Button(L10n.t("添加源 URL", "Add Source URL")) { showingAddSource = true }
                Button(L10n.t("重试", "Retry")) { Task { await state.load(forceNetwork: true) } }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Circular download progress: accent ring with the percentage in
/// the middle. Fraction 0 means no Content-Length (progress
/// unknown), so the ring spins as an indeterminate arc instead of
/// sitting at 0%.
struct DownloadProgressRing: View {
    let fraction: Double
    var color: Color = .accentColor
    var size: CGFloat = 32
    @State private var spinAngle = 0.0

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0,
                      to: fraction > 0
                          ? min(max(fraction, 0.02), 1) : 0.25)
                .stroke(color, style: StrokeStyle(
                    lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(fraction > 0 ? -90 : spinAngle))
                .animation(.linear(duration: 0.2), value: fraction)
            if fraction > 0 {
                Text("\(Int(fraction * 100))")
                    .font(.system(size: size * 0.32, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.linear(duration: 1)
                .repeatForever(autoreverses: false)) {
                spinAngle = 360
            }
        }
        .accessibilityLabel(fraction > 0
            ? L10n.t("下载中 \(Int(fraction * 100))%，点按取消",
                     "Downloading \(Int(fraction * 100))%, tap to cancel")
            : L10n.t("下载中，点按取消", "Downloading, tap to cancel"))
    }
}

struct AppCard: View, Equatable {
    let entry: AppEntry
    var downloadPhase: DownloadManager.Phase?
    var onOpen: () -> Void
    var onInstall: () -> Void

    /// Closures capture the same entry, so entry + download phase
    /// decide: unchanged cards skip re-rendering during
    /// refresh/scroll, progress ticks still re-render their card.
    static func == (lhs: AppCard, rhs: AppCard) -> Bool {
        lhs.entry == rhs.entry && lhs.downloadPhase == rhs.downloadPhase
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AppIcon(url: entry.iconURL, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.app.name)
                            .font(.headline)
                            .lineLimit(1)
                        if entry.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                        }
                        if entry.showsNewBadge {
                            Text(L10n.t("新", "New"))
                                .font(.caption2)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red, in: Capsule())
                        }
                    }
                    if let developer = entry.app.developerName, !developer.isEmpty {
                        Text(developer)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let version = entry.latestVersion?.version {
                    Text("v\(version)")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }

            if let description = entry.shortDescription {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if entry.updateIgnored, let update = entry.rawUpdateInfo {
                Label(L10n.t("已忽略 \(update.latestVersion) 更新", "Ignored \(update.latestVersion)"),
                      systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            } else if let update = entry.updateInfo {
                Label(L10n.t("可更新 \(update.installedVersion) → \(update.latestVersion)", "Update \(update.installedVersion) → \(update.latestVersion)"),
                      systemImage: "arrow.up.circle.fill")
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.15), in: Capsule())
            }

            HStack(alignment: .center, spacing: 8) {
                metaLine
                Spacer(minLength: 8)
                installButton
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture { onOpen() }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(
                        colors: [tintColor.opacity(0.07), Color.clear],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 2)
    }

    private var tintColor: Color {
        entry.updateInfo != nil ? .orange : .accentColor
    }

    private var metaLine: some View {
        HStack(spacing: 4) {
            if let category = entry.categoryName {
                Text(category)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                Text("· " + entry.metaText)
                    .foregroundStyle(.secondary)
            } else {
                Text(entry.metaText)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
    }

    private var installButton: some View {
        Button(action: onInstall) {
            if case .downloading(let fraction) = downloadPhase {
                HStack(spacing: 6) {
                    DownloadProgressRing(fraction: fraction, size: 28)
                    Text(L10n.t("取消", "Cancel"))
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(installButtonForeground)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .background(installButtonBackground, in: Capsule())
            } else {
                Text(installButtonTitle)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(installButtonForeground)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(installButtonBackground, in: Capsule())
            }
        }
        .buttonStyle(.plain)
    }

    private var installButtonTitle: String {
        switch downloadPhase {
        case .downloading:
            // Ring button handles this state; title unused.
            return L10n.t("取消", "Cancel")
        case .ready:
            return L10n.t("安装", "Install")
        case .failed:
            return L10n.t("重试", "Retry")
        case nil:
            break
        }
        if entry.updateInfo != nil { return L10n.t("更新", "Update") }
        if entry.isInstalled { return L10n.t("已安装", "Installed") }
        return entry.downloadURL == nil ? L10n.t("详情", "Details") : L10n.t("+ 安装", "+ Install")
    }

    private var installButtonBackground: Color {
        if downloadPhase != nil { return Color.accentColor.opacity(0.14) }
        if entry.updateInfo != nil { return Color.orange.opacity(0.18) }
        if entry.isInstalled { return Color.secondary.opacity(0.12) }
        return Color.accentColor.opacity(0.14)
    }

    private var installButtonForeground: Color {
        if downloadPhase != nil { return .accentColor }
        if entry.updateInfo != nil { return .orange }
        if entry.isInstalled { return .secondary }
        return .accentColor
    }
}

struct AppIcon: View {
    let url: URL?
    var size: CGFloat = 48

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "app")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.22)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct AddSourceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    var onAdd: (URL) -> Void

    private var parsedURL: URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme == "http" || url.scheme == "https" else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(L10n.t("源 URL", "Source URL"))) {
                    TextField("https://example.com/source.json", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    #if LCS_DYLIB
                    Text(L10n.t("添加的源会同步到 LiveContainer 原生源页，与原生页面共用同一份列表。", "Added sources sync to LiveContainer's native Sources page — one shared list."))
                        .font(.footnote).foregroundStyle(.secondary)
                    #else
                    Text(L10n.t("手动添加的源会与 LiveContainer 中已添加的源合并显示。", "Manually added sources are merged with the sources added in LiveContainer."))
                        .font(.footnote).foregroundStyle(.secondary)
                    #endif
                }
            }
            .navigationTitle(L10n.t("添加源", "Add Source"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("添加", "Add")) {
                        if let parsedURL { onAdd(parsedURL) }
                        dismiss()
                    }
                    .disabled(parsedURL == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct InstalledDiagnosticsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(L10n.t("识别概况", "Detection Summary"))) {
                    LabeledContent { Text(L10n.t("\(state.scannedInstalledCount) 个", "\(state.scannedInstalledCount)")) } label: { Text(L10n.t("本次扫描识别", "Found in This Scan")) }
                    LabeledContent { Text(L10n.t("\(state.cachedInstalledCount) 个", "\(state.cachedInstalledCount)")) } label: { Text(L10n.t("缓存补充", "From Cache")) }
                    LabeledContent { Text(L10n.t("\(state.installedApps.count) 个", "\(state.installedApps.count)")) } label: { Text(L10n.t("已安装合计", "Total Installed")) }
                    Text(L10n.t("若有 App 未被识别为已安装，请把下方列表与缺失的 App 名称反馈给作者。若在副 LiveContainer 中打开，请先在主 LiveContainer 打开一次本 App 同步已安装缓存。", "If an app isn't detected as installed, please report the list below and the missing app's name to the author. In a secondary LiveContainer, open this app once in the primary LiveContainer first to sync the installed-apps cache."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section(header: Text(L10n.t("路径诊断", "Path Diagnostics"))) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("App Group 路径", "App Group Path")).font(.headline)
                        Text(state.appGroupPath ?? L10n.t("未解析到（LCSharedUtils 不可用）", "Not resolved (LCSharedUtils unavailable)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    ForEach(state.scanLocations, id: \.path) { location in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(location.exists
                                 ? L10n.t("扫描到 \(location.count) 个", "Found \(location.count)")
                                 : L10n.t("目录不存在", "Folder doesn't exist"))
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Text(location.path)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                Section(header: Text(L10n.t("已识别的已安装 App", "Detected Installed Apps"))) {
                    if state.installedApps.isEmpty {
                        Text(L10n.t("未识别到任何已安装 App", "No installed apps detected"))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(state.installedApps, id: \.bundlePath) { app in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.headline)
                            Text(versionLine(app))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(app.bundleIdentifier)
                                .font(.caption)
                                .textSelection(.enabled)
                            let aliases = app.allBundleIdentifiers
                                .filter { BundleID.normalized($0)
                                    != BundleID.normalized(app.bundleIdentifier) }
                            if !aliases.isEmpty {
                                Text(L10n.t("别名：\(aliases.joined(separator: ", "))", "Aliases: \(aliases.joined(separator: ", "))"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Text(app.bundlePath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle(L10n.t("已安装识别诊断", "Installed Detection Diagnostics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private func versionLine(_ app: InstalledApp) -> String {
        var parts: [String] = []
        if let version = app.version { parts.append(L10n.t("版本 \(version)", "Version \(version)")) }
        if let build = app.buildVersion { parts.append(L10n.t("构建 \(build)", "Build \(build)")) }
        return parts.isEmpty ? L10n.t("版本未知", "Unknown version") : parts.joined(separator: " · ")
    }
}
