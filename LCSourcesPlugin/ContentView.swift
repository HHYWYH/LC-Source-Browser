import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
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
    @State private var showingFolderImporter = false
    @State private var folderError: String?

    #if LCS_DYLIB
    /// dylib edition: no large title (it pushed the toolbar buttons
    /// into a separate row above the title); the title sits in the
    /// toolbar's leading item instead, level with the buttons.
    private static let navTitle = ""
    private static let titleDisplayMode: NavigationBarItem.TitleDisplayMode = .inline
    #else
    private static let navTitle = "源浏览器"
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
                    .navigationTitle("源浏览器")
                    .searchable(text: $searchText, prompt: "搜索 App、开发者或 Bundle ID")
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
            .alert("选择文件夹失败", isPresented: Binding(
                get: { folderError != nil },
                set: { if !$0 { folderError = nil } }
            )) {
                Button("好", role: .cancel) { folderError = nil }
            } message: {
                Text(folderError ?? "")
            }
            .alert("安装使用说明", isPresented: $showingInstallGuide) {
                Button("好", role: .cancel) {}
            } message: {
                Text(InstallLauncher.guidanceText)
            }
            .alert(selfUpdateAlertTitle, isPresented: Binding(
                get: { state.selfUpdateAlert != nil },
                set: { if !$0 { state.selfUpdateAlert = nil } }
            )) {
                if case .updateAvailable(let info) = state.selfUpdateAlert {
                    Button("前往下载") {
                        openURL(info.preferredDownloadURL)
                        state.selfUpdateAlert = nil
                    }
                    Button("忽略此版本") {
                        state.ignoreSelfUpdate(version: info.version)
                    }
                    Button("稍后", role: .cancel) { state.selfUpdateAlert = nil }
                } else {
                    Button("好", role: .cancel) { state.selfUpdateAlert = nil }
                }
            } message: {
                Text(selfUpdateAlertMessage)
            }
            .alert("无法调起安装", isPresented: Binding(
                get: { installFailureEntry != nil },
                set: { if !$0 { installFailureEntry = nil } }
            )) {
                Button("复制下载链接") {
                    if let url = installFailureEntry?.downloadURL {
                        UIPasteboard.general.string = url.absoluteString
                    }
                    installFailureEntry = nil
                }
                Button("好", role: .cancel) { installFailureEntry = nil }
            } message: {
                Text("未能调起主 LiveContainer 安装。\n\n\(InstallLauncher.guidanceText)\n\n也可以复制下载链接后手动在主 LiveContainer 中安装。")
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
                    Text("正在更新源…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 4)
            }
            if state.installedAppsFromCache {
                Text("已安装列表包含上次在主 LiveContainer 同步的缓存，在主 LiveContainer 打开一次可刷新")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }
            if state.sourceURLsFromCache {
                Text("源列表来自上次同步（副实例无法直接读取主 LC 源）")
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
                Label("手动添加源 URL", systemImage: "link.badge.plus")
            }
            Button {
                showingFolderImporter = true
            } label: {
                Label("选择 LiveContainer 文件夹", systemImage: "folder")
            }
            if state.hasManualFolder {
                Button(role: .destructive) {
                    Task { await state.clearManualFolder() }
                } label: {
                    Label("清除已选文件夹", systemImage: "folder.badge.minus")
                }
            }
            if !state.manualSourceURLs.isEmpty {
                Divider()
                ForEach(state.manualSourceURLs, id: \.absoluteString) { url in
                    Button(role: .destructive) {
                        Task { await state.removeManualSource(url) }
                    } label: {
                        Label("移除手动源 \(url.host ?? url.absoluteString)",
                              systemImage: "trash")
                    }
                }
            }
            Divider()
            Button {
                showingInstalledDiagnostics = true
            } label: {
                Label("已安装识别诊断", systemImage: "stethoscope")
            }
            Button {
                showingInstallGuide = true
            } label: {
                Label("安装使用说明", systemImage: "arrow.up.forward.app")
            }
            #if !LCS_DYLIB
            Button {
                Task { await state.checkSelfUpdate(manual: true) }
            } label: {
                Label(state.isCheckingSelfUpdate ? "正在检查更新…" : "检查更新",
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
                Label("支持作者 · GitHub 点 Star", systemImage: "star.fill")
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
            Text("源浏览器")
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
            TextField("搜索 App、开发者或 Bundle ID", text: $searchText)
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
        case .updateAvailable(let info): return "发现新版本 v\(info.version)"
        case .upToDate: return "已是最新版本"
        case .failed: return "检查更新失败"
        case nil: return ""
        }
    }

    private var selfUpdateAlertMessage: String {
        switch state.selfUpdateAlert {
        case .updateAvailable(let info):
            var text = "源浏览器有新版本 v\(info.version) 可用。"
            if let notes = info.notesExcerpt, !notes.isEmpty {
                text += "\n\n" + notes
            }
            if !text.contains("dylib") {
                text += "\n\n另有 dylib 版可用：覆盖 LiveContainer「源」页面浏览与检测更新，带可更新数量角标，详见 Release 说明。"
            }
            return text
        case .upToDate(let current, _):
            return "当前版本 v\(current) 已是最新版本。"
        case .failed(let message):
            return message
        case nil:
            return ""
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("全部源") { selectedSource = nil }
                ForEach(state.sourceNames, id: \.self) { name in
                    Button(name) { selectedSource = name }
                }
            } label: {
                Label(selectedSource ?? "全部源", systemImage: "line.3.horizontal.decrease.circle")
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
            if state.updateCount > 0 {
                Text("\(state.updateCount) 个可更新")
                    .font(.caption).foregroundStyle(.orange)
            }
            Toggle("仅看可更新", isOn: $onlyUpdates)
                .toggleStyle(.switch)
                .fixedSize()
        }
        .font(.subheadline)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func categoryChips(_ derived: Derived) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "已安装", count: derived.installedCount,
                             isSelected: selectedCategory == Self.installedCategory) {
                    selectedCategory = Self.installedCategory
                }
                categoryChip(title: "收藏", count: derived.favoritesCount,
                             isSelected: selectedCategory == Self.favoritesCategory) {
                    selectedCategory = Self.favoritesCategory
                }
                categoryChip(title: "全部", count: derived.baseCount,
                             isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(derived.categoryCounts, id: \.name) { item in
                    categoryChip(title: item.name, count: item.count,
                                 isSelected: selectedCategory == item.name) {
                        selectedCategory = item.name
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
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
                Text("正在读取源…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.sourceURLs.isEmpty {
            emptyState(
                icon: "tray",
                title: "没有找到源",
                message: state.homePath == nil
                    ? "未检测到 LiveContainer 环境（LC_HOME_PATH）。请在 LiveContainer 里运行本 App，或手动选择 LiveContainer 的 Documents 文件夹 / 添加源 URL。"
                    : "LiveContainer 里还没有添加源，或未能读取到源列表。若在副 LiveContainer（灰色图标）中打开，副实例无法直接读取主 LiveContainer 的源列表：请先在主 LiveContainer 中打开一次本 App 同步源列表，之后副实例即可显示；或手动选择文件夹 / 添加源 URL。")
        } else if derived.filtered.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                title: onlyUpdates ? "没有可更新的 App" : "没有符合条件的 App",
                message: state.errors.isEmpty
                    ? "试试调整搜索或筛选条件。"
                    : "部分源读取失败：\n" + state.errors.joined(separator: "\n"))
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(derived.filtered) { entry in
                        AppCard(entry: entry,
                                onOpen: { selectedEntry = entry },
                                onInstall: { install(entry) })
                            .equatable()
                            .contextMenu {
                                Button {
                                    state.toggleFavorite(entry)
                                } label: {
                                    Label(entry.isFavorite ? "取消收藏" : "收藏",
                                          systemImage: entry.isFavorite
                                              ? "star.slash" : "star")
                                }
                                if entry.rawUpdateInfo != nil {
                                    if entry.updateIgnored {
                                        Button {
                                            state.unignoreUpdate(entry)
                                        } label: {
                                            Label("取消忽略此版本",
                                                  systemImage: "bell")
                                        }
                                    } else {
                                        Button {
                                            state.ignoreUpdate(entry)
                                        } label: {
                                            Label("忽略此版本",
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
                    Text("\(state.errors.count) 个源读取失败，下拉可重试")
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
        if entry.isInstalled && entry.updateInfo == nil {
            selectedEntry = entry
        } else if let downloadURL = entry.downloadURL {
            state.noteInstallLaunched(
                bundleIdentifier: entry.app.bundleIdentifier,
                expectedVersion: entry.latestVersion?.version,
                expectedBuildVersion: entry.latestVersion?.buildVersion)
            InstallLauncher.launch(downloadURL: downloadURL) {
                installFailureEntry = entry
            }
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
                Button("选择文件夹") { showingFolderImporter = true }
                Button("添加源 URL") { showingAddSource = true }
                Button("重试") { Task { await state.load(forceNetwork: true) } }
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AppCard: View, Equatable {
    let entry: AppEntry
    var onOpen: () -> Void
    var onInstall: () -> Void

    /// Closures capture the same entry, so entry equality decides:
    /// unchanged cards skip re-rendering during refresh/scroll.
    static func == (lhs: AppCard, rhs: AppCard) -> Bool {
        lhs.entry == rhs.entry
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
                            Text("新")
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
                Label("已忽略 \(update.latestVersion) 更新",
                      systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            } else if let update = entry.updateInfo {
                Label("可更新 \(update.installedVersion) → \(update.latestVersion)",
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
            Text(installButtonTitle)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(installButtonForeground)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(installButtonBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var installButtonTitle: String {
        if entry.updateInfo != nil { return "更新" }
        if entry.isInstalled { return "已安装" }
        return entry.downloadURL == nil ? "详情" : "+ 安装"
    }

    private var installButtonBackground: Color {
        if entry.updateInfo != nil { return Color.orange.opacity(0.18) }
        if entry.isInstalled { return Color.secondary.opacity(0.12) }
        return Color.accentColor.opacity(0.14)
    }

    private var installButtonForeground: Color {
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
                Section("源 URL") {
                    TextField("https://example.com/source.json", text: $text)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("手动添加的源会与 LiveContainer 中已添加的源合并显示。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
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
                Section("识别概况") {
                    LabeledContent("本次扫描识别", value: "\(state.scannedInstalledCount) 个")
                    LabeledContent("缓存补充", value: "\(state.cachedInstalledCount) 个")
                    LabeledContent("已安装合计", value: "\(state.installedApps.count) 个")
                    Text("若有 App 未被识别为已安装，请把下方列表与缺失的 App 名称反馈给作者。若在副 LiveContainer 中打开，请先在主 LiveContainer 打开一次本 App 同步已安装缓存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("路径诊断") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("App Group 路径").font(.headline)
                        Text(state.appGroupPath ?? "未解析到（LCSharedUtils 不可用）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    ForEach(state.scanLocations, id: \.path) { location in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(location.exists
                                 ? "扫描到 \(location.count) 个"
                                 : "目录不存在")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Text(location.path)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                Section("已识别的已安装 App") {
                    if state.installedApps.isEmpty {
                        Text("未识别到任何已安装 App")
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
                                Text("别名：\(aliases.joined(separator: ", "))")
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
            .navigationTitle("已安装识别诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func versionLine(_ app: InstalledApp) -> String {
        var parts: [String] = []
        if let version = app.version { parts.append("版本 \(version)") }
        if let build = app.buildVersion { parts.append("构建 \(build)") }
        return parts.isEmpty ? "版本未知" : parts.joined(separator: " · ")
    }
}
