import SwiftUI
import UIKit

struct AppDetailView: View {
    let entry: AppEntry
    @EnvironmentObject private var state: AppState
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    /// Live copy from AppState (same id), so installed status in this
    /// sheet updates when the post-install auto-refresh re-matches.
    private var currentEntry: AppEntry {
        state.entries.first { $0.id == entry.id } ?? entry
    }
    @State private var copied = false
    @State private var showInstallFailure = false
    @State private var screenshotSelection: ScreenshotSelection?
    @State private var isDownloadingIPA = false
    @State private var shareItem: ShareItem?
    @State private var downloadError: String?
    /// Version-history row indices whose release notes are expanded.
    @State private var expandedVersionNotes: Set<Int> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if !infoChips.isEmpty {
                        chipsRow
                    }
                    installButtons
                    if !currentEntry.screenshotURLs.isEmpty {
                        section(L10n.t("截图", "Screenshots")) {
                            screenshotsCarousel
                        }
                    }
                    if let introduction = currentEntry.introduction,
                       introduction != ReleaseNotes.cleaned(currentEntry.app.subtitle) {
                        section(L10n.t("简介", "About")) {
                            Text(introduction)
                                .font(.body)
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if let notes = currentEntry.latestReleaseNotes,
                       let version = currentEntry.latestVersion {
                        section(L10n.t("发布说明 · v\(version.version)", "What's New · v\(version.version)")) {
                            ReleaseNotesText(text: notes)
                        }
                    }
                    section(L10n.t("信息", "Information")) {
                        VStack(spacing: 0) {
                            infoRow(L10n.t("来源源", "Source"), currentEntry.sourceName)
                            infoRow("Bundle ID", currentEntry.app.bundleIdentifier)
                            if let category = currentEntry.categoryName {
                                infoRow(L10n.t("分类", "Category"), category)
                            }
                            if let version = currentEntry.latestVersion {
                                infoRow(L10n.t("最新版本", "Latest Version"), versionText(version))
                                if let date = version.date {
                                    infoRow(L10n.t("发布日期", "Release Date"), date.formatted(date: .abbreviated, time: .omitted))
                                }
                                if let size = currentEntry.formattedSize {
                                    infoRow(L10n.t("大小", "Size"), size)
                                }
                                if let minOS = version.minOSVersion {
                                    infoRow(L10n.t("最低系统", "Requires"), "iOS \(minOS)")
                                }
                            }
                            infoRow(L10n.t("已安装", "Installed"), installedText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .background(Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16))
                    }
                    if currentEntry.versionsDescending.count > 1 {
                        section(L10n.t("版本历史", "Version History")) {
                            versionHistory
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(currentEntry.app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        state.toggleFavorite(currentEntry)
                    } label: {
                        Image(systemName: currentEntry.isFavorite
                              ? "star.fill" : "star")
                            .foregroundStyle(currentEntry.isFavorite
                                             ? Color.yellow : Color.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("完成", "Done")) { dismiss() }
                }
            }
            .fullScreenCover(item: $screenshotSelection) { selection in
                ScreenshotViewer(urls: currentEntry.screenshotURLs,
                                 initialIndex: selection.id)
            }
            .sheet(item: $shareItem) { item in
                ActivityView(activityItems: [item.url])
                    .presentationDetents([.medium, .large])
            }
            .alert(L10n.t("下载 IPA 失败", "IPA Download Failed"), isPresented: Binding(
                get: { downloadError != nil },
                set: { if !$0 { downloadError = nil } }
            )) {
                Button(L10n.t("好", "OK"), role: .cancel) { downloadError = nil }
            } message: {
                Text(downloadError ?? "")
            }
            .alert(L10n.t("无法调起安装", "Couldn't Start Install"), isPresented: $showInstallFailure) {
                Button(L10n.t("复制下载链接", "Copy Download Link")) {
                    if let downloadURL = currentEntry.downloadURL {
                        UIPasteboard.general.string = downloadURL.absoluteString
                        copied = true
                    }
                }
                Button(L10n.t("好", "OK"), role: .cancel) {}
            } message: {
                Text(L10n.t("未能调起主 LiveContainer 安装。\n\n\(InstallLauncher.guidanceText)\n\n也可以复制下载链接后手动在主 LiveContainer 中安装。", "Couldn't start installation in the primary LiveContainer.\n\n\(InstallLauncher.guidanceText)\n\nYou can also copy the download link and install manually in the primary LiveContainer."))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            AppIcon(url: currentEntry.iconURL, size: 88)
            VStack(alignment: .leading, spacing: 4) {
                Text(currentEntry.app.developerName ?? currentEntry.sourceName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                Text(currentEntry.app.name)
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let subtitle = currentEntry.app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                if let update = currentEntry.updateInfo {
                    Label(L10n.t("可更新 \(update.installedVersion) → \(update.latestVersion)", "Update \(update.installedVersion) → \(update.latestVersion)"),
                          systemImage: "arrow.up.circle.fill")
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var infoChips: [(text: String, isAccent: Bool)] {
        var chips: [(text: String, isAccent: Bool)] = []
        if let category = currentEntry.categoryName {
            chips.append((text: category, isAccent: true))
        }
        if let version = currentEntry.latestVersion {
            chips.append((text: "v\(version.version)", isAccent: false))
            if let minOS = version.minOSVersion, !minOS.isEmpty {
                chips.append((text: "iOS \(minOS)+", isAccent: false))
            }
        }
        if let size = currentEntry.formattedSize {
            chips.append((text: size, isAccent: false))
        }
        if let date = currentEntry.formattedDate {
            chips.append((text: L10n.t("更新于 \(date)", "Updated \(date)"), isAccent: false))
        }
        return chips
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(infoChips.enumerated()), id: \.offset) { _, chip in
                    Text(chip.text)
                        .font(.subheadline)
                        .fontWeight(chip.isAccent ? .semibold : .medium)
                        .foregroundStyle(chip.isAccent ? Color.accentColor
                                                       : Color.primary.opacity(0.75))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(chip.isAccent
                                        ? Color.accentColor.opacity(0.12)
                                        : Color.secondary.opacity(0.12),
                                    in: Capsule())
                }
            }
        }
    }

    private var installButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    if let downloadURL = currentEntry.downloadURL {
                        InstallFlow.start(
                            bundleIdentifier: currentEntry.app.bundleIdentifier,
                            downloadURL: downloadURL,
                            noteLaunched: {
                                state.noteInstallLaunched(
                                    bundleIdentifier: currentEntry.app.bundleIdentifier,
                                    expectedVersion: currentEntry.latestVersion?.version,
                                    expectedBuildVersion: currentEntry.latestVersion?.buildVersion)
                            },
                            onFailure: { showInstallFailure = true })
                    }
                } label: {
                    primaryButtonLabel
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .padding(.vertical, 10)
                        .background(currentEntry.downloadURL == nil
                                        ? Color.secondary.opacity(0.4)
                                        : Color.accentColor,
                                    in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(currentEntry.downloadURL == nil)

                Button {
                    if let downloadURL = currentEntry.downloadURL {
                        UIPasteboard.general.string = downloadURL.absoluteString
                        copied = true
                    }
                } label: {
                    Label(copied ? L10n.t("已复制", "Copied") : L10n.t("复制链接", "Copy Link"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .background(Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(currentEntry.downloadURL == nil)
            }

            // Fallback that also works when this app runs normally
            // (non-multitask) in the primary LC, where the install deep
            // link is intercepted and never queued: download the IPA,
            // then share it to LiveContainer / Files.
            Button {
                downloadIPA()
            } label: {
                HStack(spacing: 8) {
                    if isDownloadingIPA {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                    Text(isDownloadingIPA ? L10n.t("正在下载 IPA…", "Downloading IPA…") : L10n.t("下载 IPA 并分享安装", "Download IPA & Share to Install"))
                }
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(currentEntry.downloadURL == nil || isDownloadingIPA)

            if currentEntry.rawUpdateInfo != nil {
                Button {
                    if currentEntry.updateIgnored {
                        state.unignoreUpdate(currentEntry)
                    } else {
                        state.ignoreUpdate(currentEntry)
                    }
                } label: {
                    Label(currentEntry.updateIgnored
                          ? L10n.t("已忽略此版本，点此取消忽略", "Version ignored — tap to unignore") : L10n.t("忽略此版本", "Ignore This Version"),
                          systemImage: currentEntry.updateIgnored
                              ? "bell" : "bell.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }

            if currentEntry.downloadURL == nil {
                Text(L10n.t("该源未提供此 App 的下载链接。", "This source doesn't provide a download link for this app."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var primaryButtonLabel: some View {
        if case .downloading(let fraction) = downloads.phase(
            for: currentEntry.app.bundleIdentifier) {
            HStack(spacing: 8) {
                DownloadProgressRing(fraction: fraction,
                                     color: .white, size: 26)
                Text(L10n.t("下载中 · 点按取消",
                            "Downloading · Tap to Cancel"))
            }
        } else {
            Label(primaryButtonTitle, systemImage: primaryButtonIcon)
        }
    }

    private var primaryButtonTitle: String {
        switch downloads.phase(for: currentEntry.app.bundleIdentifier) {
        case .downloading:
            return L10n.t("下载中 · 点按取消", "Downloading · Tap to Cancel")
        case .ready:
            return L10n.t("安装", "Install")
        case .failed:
            return L10n.t("重试", "Retry")
        case nil:
            break
        }
        if currentEntry.updateInfo != nil { return L10n.t("更新", "Update") }
        if currentEntry.isInstalled { return L10n.t("重新安装", "Reinstall") }
        return L10n.t("+ 安装", "+ Install")
    }

    private var primaryButtonIcon: String {
        if case .downloading = downloads.phase(
            for: currentEntry.app.bundleIdentifier) {
            return "xmark.circle"
        }
        return "arrow.down.app"
    }

    private func downloadIPA() {
        guard let downloadURL = currentEntry.downloadURL, !isDownloadingIPA else { return }
        isDownloadingIPA = true
        let fallbackName = "\(currentEntry.app.name)-\(currentEntry.latestVersion?.version ?? "latest").ipa"
        Task {
            do {
                let (tempURL, response) = try await URLSession.shared.download(from: downloadURL)
                if let http = response as? HTTPURLResponse,
                   !(200..<300).contains(http.statusCode) {
                    throw NSError(
                        domain: "LCSourcesPlugin.Download", code: http.statusCode,
                        userInfo: [NSLocalizedDescriptionKey:
                            L10n.t("服务器返回 HTTP \(http.statusCode)，未能下载 IPA。", "Server returned HTTP \(http.statusCode); couldn't download the IPA.")])
                }
                let suggested = response.suggestedFilename
                let fileName = Self.sanitizedIPAFileName(
                    (suggested?.lowercased().hasSuffix(".ipa") == true)
                        ? suggested! : fallbackName)
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent(fileName)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                await MainActor.run {
                    isDownloadingIPA = false
                    state.noteInstallLaunched(
                        bundleIdentifier: currentEntry.app.bundleIdentifier,
                        expectedVersion: currentEntry.latestVersion?.version,
                        expectedBuildVersion: currentEntry.latestVersion?.buildVersion)
                    shareItem = ShareItem(url: destination)
                }
            } catch {
                await MainActor.run {
                    isDownloadingIPA = false
                    downloadError = error.localizedDescription
                }
            }
        }
    }

    private static func sanitizedIPAFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty || cleaned == ".ipa" { return "app.ipa" }
        return cleaned.lowercased().hasSuffix(".ipa") ? cleaned : cleaned + ".ipa"
    }

    private var screenshotsCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(currentEntry.screenshotURLs.enumerated()),
                        id: \.offset) { index, url in
                    Button {
                        screenshotSelection = ScreenshotSelection(id: index)
                    } label: {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit()
                            default:
                                ZStack {
                                    Color.secondary.opacity(0.15)
                                    ProgressView()
                                }
                            }
                        }
                        .frame(width: 168, height: 336)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var installedText: String {
        guard let installed = currentEntry.installed else { return L10n.t("未安装", "Not Installed") }
        var text = L10n.t("已安装", "Installed")
        if let version = installed.version { text += " \(version)" }
        if let build = installed.buildVersion { text += " (\(build))" }
        if currentEntry.updateInfo != nil { text += L10n.t("，有新版本可用", ", update available") }
        return text
    }

    private var versionHistory: some View {
        VStack(spacing: 0) {
            ForEach(Array(currentEntry.versionsDescending.enumerated()),
                    id: \.offset) { index, version in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(versionText(version))
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            if index == 0 {
                                Text(L10n.t("最新", "Latest"))
                                    .font(.caption2).fontWeight(.bold)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.accentColor, in: Capsule())
                            }
                            if isInstalledVersion(version) {
                                Text(L10n.t("已安装", "Installed"))
                                    .font(.caption2).fontWeight(.bold)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15),
                                                in: Capsule())
                            }
                        }
                        Text(versionMeta(version))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if currentEntry.downloadURL(for: version) != nil {
                        Button(L10n.t("安装", "Install")) { install(version) }
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    }
                    if let notes = ReleaseNotes.cleaned(version.localizedDescription) {
                        Button {
                            if expandedVersionNotes.contains(index) {
                                expandedVersionNotes.remove(index)
                            } else {
                                expandedVersionNotes.insert(index)
                            }
                        } label: {
                            Label(expandedVersionNotes.contains(index)
                                  ? L10n.t("收起发布说明", "Hide Release Notes") : L10n.t("发布说明", "Release Notes"),
                                  systemImage: expandedVersionNotes.contains(index)
                                      ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .fontWeight(.semibold)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        if expandedVersionNotes.contains(index) {
                            ReleaseNotesText(
                                text: notes,
                                boxBackground: Color(.systemGroupedBackground))
                        }
                    }
                }
                .padding(.vertical, 8)
                if index < currentEntry.versionsDescending.count - 1 {
                    Divider()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private func versionMeta(_ version: AppVersion) -> String {
        var parts: [String] = []
        if let date = version.date {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let size = version.size {
            parts.append(ByteCountFormatter.string(
                fromByteCount: size, countStyle: .file))
        }
        if let minOS = version.minOSVersion, !minOS.isEmpty {
            parts.append("iOS \(minOS)+")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func isInstalledVersion(_ version: AppVersion) -> Bool {
        guard let installed = currentEntry.installed,
              let installedVersion = installed.version,
              VersionComparator.compare(installedVersion, version.version)
                  == .orderedSame else { return false }
        guard let build = version.buildVersion, !build.isEmpty,
              let installedBuild = installed.buildVersion, !installedBuild.isEmpty
        else { return true }
        return VersionComparator.compareBuild(installedBuild, build) == .orderedSame
    }

    private func install(_ version: AppVersion) {
        guard let downloadURL = currentEntry.downloadURL(for: version) else { return }
        InstallFlow.start(
            bundleIdentifier: currentEntry.app.bundleIdentifier,
            downloadURL: downloadURL,
            noteLaunched: {
                state.noteInstallLaunched(
                    bundleIdentifier: currentEntry.app.bundleIdentifier,
                    expectedVersion: version.version,
                    expectedBuildVersion: version.buildVersion,
                    exactVersionMatch: true)
            },
            onFailure: { showInstallFailure = true })
    }

    private func versionText(_ version: AppVersion) -> String {
        if let build = version.buildVersion, !build.isEmpty {
            return "\(version.version) (\(build))"
        }
        return version.version
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3).fontWeight(.bold)
            content()
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Release notes in a rounded card, rendered as Markdown (inline
/// syntax, line breaks preserved), with long notes collapsed until
/// expanded. Falls back to plain text if Markdown parsing fails, so
/// malformed notes from a source can never blank the section.
private struct ReleaseNotesText: View {
    let text: String
    /// Card background for the notes box. The detail-page section sits
    /// on the grouped page background, so it uses the secondary card
    /// color like the info section; notes expanded inside the version
    /// history card pass the page color instead so the inner box stays
    /// distinguishable from the outer card.
    var boxBackground: Color = Color(.secondarySystemGroupedBackground)
    @State private var expanded = false

    private var isLong: Bool { ReleaseNotes.isLong(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.attributed(text))
                .font(.body)
                .lineSpacing(4)
                .lineLimit(isLong && !expanded ? 12 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if isLong {
                Button(expanded ? L10n.t("收起", "Show Less") : L10n.t("展开全部", "Show All")) {
                    expanded.toggle()
                }
                .font(.subheadline)
                .fontWeight(.semibold)
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(boxBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    static func attributed(_ text: String) -> AttributedString {
        let linked = linkifyBareURLs(text)
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        if let parsed = try? AttributedString(markdown: linked, options: options),
           !parsed.characters.isEmpty {
            return parsed
        }
        return AttributedString(text)
    }

    /// Wrap bare http(s) URLs in Markdown link syntax so they stay
    /// tappable; URLs already inside []() or <> are left alone.
    private static func linkifyBareURLs(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "(?<![(\\[<])https?://[^\\s<>\\]\\)]+") else {
            return text
        }
        var result = text
        let matches = regex.matches(
            in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var url = String(result[range])
            // Trailing sentence punctuation is not part of the URL.
            while let last = url.last, ".,;:!?，。；：！？".contains(last) {
                url.removeLast()
            }
            guard url.contains("://"), url.count > 10 else { continue }
            let suffix = String(result[range].dropFirst(url.count))
            result.replaceSubrange(range, with: "[\(url)](\(url))\(suffix)")
        }
        return result
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    var url: URL
}

private struct ActivityView: UIViewControllerRepresentable {
    var activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems,
                                 applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController,
                                context: Context) {}
}

private struct ScreenshotSelection: Identifiable {
    var id: Int
}

private struct ScreenshotViewer: View {
    let urls: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Int

    init(urls: [URL], initialIndex: Int) {
        self.urls = urls
        _selection = State(initialValue: initialIndex)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                        default:
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 48)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.2), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .padding(.trailing, 16)
        }
    }
}
