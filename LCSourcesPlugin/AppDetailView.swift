import SwiftUI
import UIKit

struct AppDetailView: View {
    let entry: AppEntry
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var showInstallFailure = false
    @State private var screenshotSelection: ScreenshotSelection?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if !infoChips.isEmpty {
                        chipsRow
                    }
                    installButtons
                    if !entry.screenshotURLs.isEmpty {
                        section("截图") {
                            screenshotsCarousel
                        }
                    }
                    if let introduction = entry.introduction,
                       introduction != entry.app.subtitle {
                        section("简介") {
                            Text(introduction)
                                .font(.body)
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    section("信息") {
                        VStack(spacing: 0) {
                            infoRow("来源源", entry.sourceName)
                            infoRow("Bundle ID", entry.app.bundleIdentifier)
                            if let category = entry.categoryName {
                                infoRow("分类", category)
                            }
                            if let version = entry.latestVersion {
                                infoRow("最新版本", versionText(version))
                                if let date = version.date {
                                    infoRow("发布日期", date.formatted(date: .abbreviated, time: .omitted))
                                }
                                if let size = entry.formattedSize {
                                    infoRow("大小", size)
                                }
                                if let minOS = version.minOSVersion {
                                    infoRow("最低系统", "iOS \(minOS)")
                                }
                            }
                            infoRow("已安装", installedText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .background(Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(entry.app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fullScreenCover(item: $screenshotSelection) { selection in
                ScreenshotViewer(urls: entry.screenshotURLs,
                                 initialIndex: selection.id)
            }
            .alert("无法调起安装", isPresented: $showInstallFailure) {
                Button("复制下载链接") {
                    if let downloadURL = entry.downloadURL {
                        UIPasteboard.general.string = downloadURL.absoluteString
                        copied = true
                    }
                }
                Button("好", role: .cancel) {}
            } message: {
                Text("未能调起主 LiveContainer 安装。安装只能由主 LiveContainer 完成，副 LiveContainer（灰色图标）只能启动 App、不能安装。请先在主 LiveContainer 里把「源浏览器」转换为共享 App（Shared App），再从副 LiveContainer 启动它，或在主 LiveContainer 里以多任务（Multitask）方式启动；之后点「安装/更新」会调起主 LiveContainer 完成安装。若直接在主 LiveContainer 里普通启动本 App，点安装时 LiveContainer 可能会提示重启后安装。也可以复制下载链接后手动在主 LiveContainer 中安装。")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            AppIcon(url: entry.iconURL, size: 88)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.app.developerName ?? entry.sourceName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                Text(entry.app.name)
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let subtitle = entry.app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                if let update = entry.updateInfo {
                    Label("可更新 \(update.installedVersion) → \(update.latestVersion)",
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
        if let category = entry.categoryName {
            chips.append((text: category, isAccent: true))
        }
        if let version = entry.latestVersion {
            chips.append((text: "v\(version.version)", isAccent: false))
            if let minOS = version.minOSVersion, !minOS.isEmpty {
                chips.append((text: "iOS \(minOS)+", isAccent: false))
            }
        }
        if let size = entry.formattedSize {
            chips.append((text: size, isAccent: false))
        }
        if let date = entry.formattedDate {
            chips.append((text: "更新于 \(date)", isAccent: false))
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
                    if let downloadURL = entry.downloadURL {
                        InstallLauncher.launch(downloadURL: downloadURL) {
                            showInstallFailure = true
                        }
                    }
                } label: {
                    Label(primaryButtonTitle, systemImage: "arrow.down.app")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(entry.downloadURL == nil
                                        ? Color.secondary.opacity(0.4)
                                        : Color.accentColor,
                                    in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(entry.downloadURL == nil)

                Button {
                    if let downloadURL = entry.downloadURL {
                        UIPasteboard.general.string = downloadURL.absoluteString
                        copied = true
                    }
                } label: {
                    Label(copied ? "已复制" : "复制链接",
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
                .disabled(entry.downloadURL == nil)
            }

            if entry.downloadURL == nil {
                Text("该源未提供此 App 的下载链接。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var primaryButtonTitle: String {
        if entry.updateInfo != nil { return "更新" }
        if entry.isInstalled { return "重新安装" }
        return "+ 安装"
    }

    private var screenshotsCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(entry.screenshotURLs.enumerated()),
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
        guard let installed = entry.installed else { return "未安装" }
        var text = "已安装"
        if let version = installed.version { text += " \(version)" }
        if let build = installed.buildVersion { text += " (\(build))" }
        if entry.updateInfo != nil { text += "，有新版本可用" }
        return text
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
