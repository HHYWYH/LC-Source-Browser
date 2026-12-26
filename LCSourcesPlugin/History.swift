import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Source URL normalization

/// LiveContainer may rewrite a source URL when it stores it (trailing
/// slash, host casing, percent-encoding), so identity comparisons for
/// "did the deep link land?" go through this normalization on both sides.
enum SourceURLNormalizer {
    static func normalized(_ url: URL) -> String {
        normalized(url.absoluteString)
    }

    static func normalized(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let decoded = value.removingPercentEncoding {
            value = decoded
        }
        if var components = URLComponents(string: value),
           let scheme = components.scheme?.lowercased() {
            components.scheme = scheme
            components.host = components.host?.lowercased()
            if (scheme == "http" && components.port == 80)
                || (scheme == "https" && components.port == 443) {
                components.port = nil
            }
            value = components.string ?? value
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    static func contains(_ urls: [URL], _ target: URL) -> Bool {
        let wanted = normalized(target)
        return urls.contains { normalized($0) == wanted }
    }
}

// MARK: - History records

struct HistorySourceRecord: Codable, Identifiable, Equatable {
    var name: String
    var url: String
    var id: String { SourceURLNormalizer.normalized(url) }
}

struct HistoryAppRecord: Codable, Identifiable, Equatable {
    var bundleIdentifier: String
    var name: String
    var version: String
    var sourceName: String = ""
    var sourceURL: String = ""
    var downloadURL: String = ""
    // Display-only extras (not exported; re-fetched from sources).
    var iconURL: String = ""
    var developerName: String = ""
    var shortDescription: String = ""
    var id: String { BundleID.normalized(bundleIdentifier) }
}

/// Compact backup file: short keys, positional arrays, no pretty
/// printing. Icons/screenshots are deliberately omitted — they are
/// re-fetched from the sources after import.
struct HistoryBackup: Codable {
    var v: Int = 1
    /// [name, sourceURL]
    var s: [[String]] = []
    /// [bundleID, name, version, sourceURL, downloadURL]
    var a: [[String]] = []
}

// MARK: - History store

/// History of every source ever added and every app ever confirmed
/// installed (by scanning, never by merely tapping Install). Records
/// persist after the app/source is removed, until the user deletes
/// them; deletions are blacklisted so the next scan does not silently
/// re-add them. Persisted in AppDefaults.store (the dylib suite in
/// the dylib edition).
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var sources: [HistorySourceRecord] = []
    @Published private(set) var apps: [HistoryAppRecord] = []
    /// Deleted install records, kept whole so the blacklist is visible
    /// and restorable instead of a hidden set of bundle IDs.
    @Published private(set) var blacklistedApps: [HistoryAppRecord] = []

    private var deletedSourceKeys: Set<String> = []

    /// Bundle IDs purged from the blacklist ("彻底删除"): every
    /// record is gone and the app is back to unrecorded, as if it
    /// had never been installed. While it is still installed, scans
    /// must not immediately re-record it; once a scan finds it gone
    /// (uninstalled), the suppression clears itself, so a later
    /// reinstall is recorded like a first install. Re-importing a
    /// backup also clears the suppression.
    private var purgedBundleIDs: Set<String> = []

    /// Bundle IDs a scan must not re-add to install history:
    /// visible blacklist records plus purged ones.
    private var deletedBundleIDs: Set<String> {
        Set(blacklistedApps.map(\.id)).union(purgedBundleIDs)
    }

    private static let sourcesKey = "HistorySourcesV1"
    private static let appsKey = "HistoryAppsV1"
    private static let deletedSourcesKey = "HistoryDeletedSourcesV1"
    private static let deletedAppsKey = "HistoryDeletedAppsV1"
    private static let blacklistedAppsKey = "HistoryBlacklistedAppsV1"
    private static let purgedAppsKey = "HistoryPurgedAppsV1"

    private init() {
        let defaults = AppDefaults.store
        if let data = defaults.data(forKey: Self.sourcesKey) {
            sources = (try? JSONDecoder().decode(
                [HistorySourceRecord].self, from: data)) ?? []
        }
        if let data = defaults.data(forKey: Self.appsKey) {
            apps = (try? JSONDecoder().decode(
                [HistoryAppRecord].self, from: data)) ?? []
        }
        deletedSourceKeys = Set(
            defaults.stringArray(forKey: Self.deletedSourcesKey) ?? [])
        if let data = defaults.data(forKey: Self.blacklistedAppsKey) {
            blacklistedApps = (try? JSONDecoder().decode(
                [HistoryAppRecord].self, from: data)) ?? []
        }
        purgedBundleIDs = Set(
            defaults.stringArray(forKey: Self.purgedAppsKey) ?? [])
        // Migrate the pre-blacklist-list format, which stored only
        // bundle IDs: they become placeholder records (name = bundle
        // ID) that a scan enriches if the app is still installed.
        // Purged IDs are in that legacy list too (kept in sync) but
        // must not come back as visible blacklist cards.
        let known = deletedBundleIDs
        var migrated = false
        for id in defaults.stringArray(forKey: Self.deletedAppsKey) ?? []
        where !known.contains(id) {
            blacklistedApps.append(HistoryAppRecord(
                bundleIdentifier: id, name: id, version: ""))
            migrated = true
        }
        sortBlacklistedApps()
        if migrated { persist() }
    }

    private func persist() {
        let defaults = AppDefaults.store
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: Self.sourcesKey)
        }
        if let data = try? JSONEncoder().encode(apps) {
            defaults.set(data, forKey: Self.appsKey)
        }
        if let data = try? JSONEncoder().encode(blacklistedApps) {
            defaults.set(data, forKey: Self.blacklistedAppsKey)
        }
        defaults.set(Array(deletedSourceKeys).sorted(),
                     forKey: Self.deletedSourcesKey)
        defaults.set(Array(purgedBundleIDs).sorted(),
                     forKey: Self.purgedAppsKey)
        // Kept in sync for downgrade compatibility with builds that
        // only knew the ID-only blacklist.
        defaults.set(Array(deletedBundleIDs).sorted(),
                     forKey: Self.deletedAppsKey)
    }

    // MARK: Recording

    /// Record sources that are (or were just) added. A real source
    /// name learned later replaces a placeholder host name.
    func recordSources(_ items: [(name: String, url: URL)]) {
        var changed = false
        for item in items {
            let key = SourceURLNormalizer.normalized(item.url)
            guard !deletedSourceKeys.contains(key) else { continue }
            let name = item.name.isEmpty
                ? (item.url.host ?? item.url.absoluteString) : item.name
            if let index = sources.firstIndex(where: { $0.id == key }) {
                if sources[index].name != name,
                   sources[index].name == (item.url.host ?? "") {
                    sources[index].name = name
                    changed = true
                }
            } else {
                sources.append(HistorySourceRecord(
                    name: name, url: item.url.absoluteString))
                changed = true
            }
        }
        if changed {
            sources.sort {
                $0.name.localizedCaseInsensitiveCompare($1.name)
                    == .orderedAscending
            }
            persist()
        }
    }

    /// Explicitly (re-)adding a source clears any deletion blacklist.
    func noteSourceExplicitlyAdded(_ url: URL) {
        if deletedSourceKeys.remove(
            SourceURLNormalizer.normalized(url)) != nil {
            persist()
        }
        recordSources([(name: "", url: url)])
    }

    /// Record apps a scan confirmed installed. Matching source entries
    /// supply the source/download/icon data used for display and for
    /// one-tap reinstall; apps from no known source are still kept.
    func recordInstalled(installedApps: [InstalledApp], entries: [AppEntry]) {
        var entryByID: [String: AppEntry] = [:]
        for entry in entries {
            let key = BundleID.normalized(entry.app.bundleIdentifier)
            if entryByID[key] == nil { entryByID[key] = entry }
        }
        var changed = false
        // Purged ("彻底删除") apps return to unrecorded: suppression
        // lasts only while the app is still installed. Once a scan
        // no longer finds it, clear the suppression so a later
        // reinstall is recorded like a first install.
        if !purgedBundleIDs.isEmpty {
            var installedKeys: Set<String> = []
            for installed in installedApps {
                installedKeys.insert(
                    BundleID.normalized(installed.bundleIdentifier))
                for id in installed.allBundleIdentifiers {
                    installedKeys.insert(BundleID.normalized(id))
                }
            }
            let stillInstalled = purgedBundleIDs.intersection(installedKeys)
            if stillInstalled != purgedBundleIDs {
                purgedBundleIDs = stillInstalled
                changed = true
            }
        }
        let blacklisted = deletedBundleIDs
        for installed in installedApps {
            let key = BundleID.normalized(installed.bundleIdentifier)
            guard !key.isEmpty else { continue }
            let entry = installed.allBundleIdentifiers
                .lazy
                .compactMap { entryByID[BundleID.normalized($0)] }
                .first
            var record = HistoryAppRecord(
                bundleIdentifier: installed.bundleIdentifier,
                name: entry?.app.name ?? installed.name,
                version: installed.version ?? entry?.latestVersion?.version ?? "",
                sourceName: entry?.sourceName ?? "",
                sourceURL: entry?.sourceURL.absoluteString ?? "",
                downloadURL: entry?.downloadURL?.absoluteString ?? "",
                iconURL: entry?.iconURL?.absoluteString ?? "",
                developerName: entry?.app.developerName ?? "",
                shortDescription: entry?.shortDescription ?? "")
            if blacklisted.contains(key) {
                // Never re-add to install history, but keep the
                // blacklist record itself current (name/icon/version)
                // so the user can recognize what they deleted. This
                // also enriches migrated ID-only placeholders.
                if let index = blacklistedApps.firstIndex(
                    where: { $0.id == key }) {
                    let merged = Self.merged(record, keeping: blacklistedApps[index])
                    if merged != blacklistedApps[index] {
                        blacklistedApps[index] = merged
                        changed = true
                    }
                }
                continue
            }
            if let index = apps.firstIndex(where: { $0.id == key }) {
                let merged = Self.merged(record, keeping: apps[index])
                if merged != apps[index] {
                    apps[index] = merged
                    changed = true
                }
            } else {
                apps.append(record)
                changed = true
            }
        }
        if changed {
            sortApps()
            sortBlacklistedApps()
            persist()
        }
    }

    /// Keep previously learned source/download data when the current
    /// scan has no matching entry. A placeholder name (the bundle ID
    /// itself, from a migrated ID-only blacklist entry) never wins
    /// over a real name.
    private static func merged(_ record: HistoryAppRecord,
                               keeping old: HistoryAppRecord)
        -> HistoryAppRecord {
        var record = record
        if record.name == record.id, old.name != old.id {
            record.name = old.name
        }
        if record.version.isEmpty { record.version = old.version }
        if record.sourceURL.isEmpty { record.sourceURL = old.sourceURL }
        if record.sourceName.isEmpty { record.sourceName = old.sourceName }
        if record.downloadURL.isEmpty { record.downloadURL = old.downloadURL }
        if record.iconURL.isEmpty { record.iconURL = old.iconURL }
        if record.developerName.isEmpty {
            record.developerName = old.developerName
        }
        if record.shortDescription.isEmpty {
            record.shortDescription = old.shortDescription
        }
        return record
    }

    private func sortApps() {
        apps.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
    }

    private func sortBlacklistedApps() {
        blacklistedApps.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
    }

    // MARK: Deletion (blacklisted against scan re-adding)

    func deleteSource(_ record: HistorySourceRecord) {
        sources.removeAll { $0.id == record.id }
        deletedSourceKeys.insert(record.id)
        persist()
    }

    /// Deleting moves the whole record to the blacklist, so it stays
    /// visible and restorable; scans skip it until restored.
    func deleteApp(_ record: HistoryAppRecord) {
        apps.removeAll { $0.id == record.id }
        blacklistedApps.removeAll { $0.id == record.id }
        blacklistedApps.append(record)
        sortBlacklistedApps()
        persist()
    }

    func deleteAllApps() {
        for record in apps {
            blacklistedApps.removeAll { $0.id == record.id }
            blacklistedApps.append(record)
        }
        apps = []
        sortBlacklistedApps()
        persist()
    }

    /// Cancel the blacklist for one record: it returns to install
    /// history as-is (installed or not), and scans may update it
    /// again from then on.
    func restoreApp(_ record: HistoryAppRecord) {
        blacklistedApps.removeAll { $0.id == record.id }
        if !apps.contains(where: { $0.id == record.id }) {
            apps.append(record)
            sortApps()
        }
        persist()
    }

    func restoreAllBlacklistedApps() {
        for record in blacklistedApps
        where !apps.contains(where: { $0.id == record.id }) {
            apps.append(record)
        }
        blacklistedApps = []
        sortApps()
        persist()
    }

    /// Purge one blacklisted record back to unrecorded: the card
    /// leaves the blacklist and any install-history record goes
    /// too. The bundle ID stays suppressed only while the app is
    /// still installed, so it is not immediately re-recorded; a
    /// scan that finds it uninstalled clears the suppression.
    func purgeApp(_ record: HistoryAppRecord) {
        blacklistedApps.removeAll { $0.id == record.id }
        apps.removeAll { $0.id == record.id }
        purgedBundleIDs.insert(record.id)
        persist()
    }

    // MARK: Export / import

    func exportData() -> Data {
        let backup = HistoryBackup(
            v: 1,
            s: sources.map { [$0.name, $0.url] },
            a: apps.map { [$0.bundleIdentifier, $0.name, $0.version,
                           $0.sourceURL, $0.downloadURL] })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(backup)) ?? Data()
    }

    /// Merge a backup file into history. Imported records clear their
    /// deletion blacklist (the user explicitly brought them back).
    /// Returns how many source/app records the file contained.
    @discardableResult
    func importData(_ data: Data) throws -> (sources: Int, apps: Int) {
        let backup = try JSONDecoder().decode(HistoryBackup.self, from: data)
        for row in backup.s where row.count >= 2 {
            let key = SourceURLNormalizer.normalized(row[1])
            deletedSourceKeys.remove(key)
            if !sources.contains(where: { $0.id == key }) {
                sources.append(HistorySourceRecord(name: row[0], url: row[1]))
            }
        }
        for row in backup.a where row.count >= 3 {
            let key = BundleID.normalized(row[0])
            blacklistedApps.removeAll { $0.id == key }
            purgedBundleIDs.remove(key)
            if !apps.contains(where: { $0.id == key }) {
                apps.append(HistoryAppRecord(
                    bundleIdentifier: row[0], name: row[1], version: row[2],
                    sourceURL: row.count > 3 ? row[3] : "",
                    downloadURL: row.count > 4 ? row[4] : ""))
            }
        }
        sources.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
        apps.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
        persist()
        return (backup.s.count, backup.a.count)
    }

    // MARK: Sequential reinstall queue

    enum ReinstallDecision { case skip, retry, stop }

    @Published private(set) var isReinstalling = false
    @Published private(set) var reinstallStatus: String?
    /// True when the queue is paused on a timeout/failure and waiting
    /// for the user to choose skip / retry / stop.
    @Published private(set) var reinstallAwaitingDecision = false

    private var reinstallTask: Task<Void, Never>?
    private var decisionContinuation: CheckedContinuation<ReinstallDecision, Never>?
    private var launchFailed = false
    /// Bundle id the queue is currently downloading/installing, so
    /// stop/skip can cancel its DownloadManager task (dylib).
    private var currentReinstallID: String?

    /// Reinstall records one at a time. LiveContainer ignores a new
    /// install request while one is already running, so each next
    /// launch waits until a scan confirms the previous app installed
    /// (or the user skips/retries after a timeout).
    func startReinstall(_ records: [HistoryAppRecord]) {
        guard !isReinstalling, !records.isEmpty else { return }
        isReinstalling = true
        reinstallTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runReinstallQueue(records)
            self.isReinstalling = false
            self.reinstallAwaitingDecision = false
            self.reinstallTask = nil
        }
    }

    func reinstallDecision(_ decision: ReinstallDecision) {
        decisionContinuation?.resume(returning: decision)
        decisionContinuation = nil
    }

    func stopReinstall() {
        if reinstallAwaitingDecision {
            reinstallDecision(.stop)
        } else {
            if let currentReinstallID {
                DownloadManager.shared.cancel(currentReinstallID)
            }
            reinstallTask?.cancel()
            isReinstalling = false
            reinstallStatus = nil
        }
    }

    private func runReinstallQueue(_ records: [HistoryAppRecord]) async {
        let state = AppState.shared
        for (offset, record) in records.enumerated() {
            if Task.isCancelled { break }
            // Prefer the source's current latest download link; the
            // recorded link is only a fallback.
            let entry = state.entries.first {
                BundleID.normalized($0.app.bundleIdentifier) == record.id
            }
            let downloadURL = entry?.downloadURL
                ?? URL(string: record.downloadURL)
            let expectedVersion = entry?.latestVersion?.version
                ?? (record.version.isEmpty ? nil : record.version)
            guard let downloadURL else {
                reinstallStatus = L10n.t(
                    "跳过 \(record.name)：没有可用下载链接（\(offset + 1)/\(records.count)）",
                    "Skipped \(record.name): no download link (\(offset + 1)/\(records.count))")
                continue
            }
            if isSatisfied(record: record, expectedVersion: expectedVersion,
                           state: state) {
                reinstallStatus = L10n.t(
                    "\(record.name) 已安装，跳过（\(offset + 1)/\(records.count)）",
                    "\(record.name) already installed, skipped (\(offset + 1)/\(records.count))")
                continue
            }

            var attempt = 0
            attemptLoop: while true {
                attempt += 1
                launchFailed = false
                reinstallAwaitingDecision = false
                currentReinstallID = record.bundleIdentifier
                reinstallStatus = L10n.t(
                    "正在重装 \(record.name)（\(offset + 1)/\(records.count)）…",
                    "Reinstalling \(record.name) (\(offset + 1)/\(records.count))…")
                // dylib: DownloadManager downloads first; the
                // install note + 240s timeout start at file
                // handoff to LC, not at download start. Retry
                // after a timeout re-hands the ready file; retry
                // after a download failure re-downloads.
                var handedOffAt: Date?
                InstallFlow.start(
                    bundleIdentifier: record.bundleIdentifier,
                    downloadURL: downloadURL,
                    noteLaunched: {
                        handedOffAt = Date()
                        state.noteInstallLaunched(
                            bundleIdentifier: record.bundleIdentifier,
                            expectedVersion: expectedVersion)
                    },
                    onFailure: { [weak self] in
                        Task { @MainActor in self?.launchFailed = true }
                    },
                    toggleCancel: false)
                #if !LCS_DYLIB
                handedOffAt = Date()
                #endif
                // Poll: download phase (dylib), then scan-confirm
                // installation until satisfied, launch/download
                // failure, or the post-handoff timeout.
                var satisfied = false
                var downloadFailed = false
                while true {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    #if LCS_DYLIB
                    switch DownloadManager.shared.phase(
                        for: record.bundleIdentifier) {
                    case .downloading(let fraction):
                        reinstallStatus = fraction > 0
                            ? L10n.t(
                                "正在下载 \(record.name) \(Int(fraction * 100))%（\(offset + 1)/\(records.count)）…",
                                "Downloading \(record.name) \(Int(fraction * 100))% (\(offset + 1)/\(records.count))…")
                            : L10n.t(
                                "正在下载 \(record.name)（\(offset + 1)/\(records.count)）…",
                                "Downloading \(record.name) (\(offset + 1)/\(records.count))…")
                        continue
                    case .failed:
                        downloadFailed = true
                    case .ready:
                        // Finished while app inactive: hand off now.
                        if handedOffAt == nil {
                            DownloadManager.shared.install(
                                record.bundleIdentifier)
                        }
                    case nil:
                        break
                    }
                    if downloadFailed { break }
                    #endif
                    await state.refreshInstalledOnly()
                    if isSatisfied(record: record,
                                   expectedVersion: expectedVersion,
                                   state: state) {
                        satisfied = true
                        break
                    }
                    if launchFailed { break }
                    if let handedOffAt,
                       Date() > handedOffAt.addingTimeInterval(240) {
                        break
                    }
                }
                if satisfied { break attemptLoop }
                if Task.isCancelled { return }
                reinstallStatus = downloadFailed
                    ? L10n.t("\(record.name) 下载失败，可重试或跳过",
                             "Download of \(record.name) failed; retry or skip")
                    : launchFailed
                    ? L10n.t("未能调起 \(record.name) 的安装，可重试或跳过",
                             "Couldn't start installing \(record.name); retry or skip")
                    : L10n.t("\(record.name) 等待安装超时（可能还在下载或等待确认），可继续等待重试或跳过",
                             "Timed out waiting for \(record.name) (still downloading or awaiting confirmation); retry to keep waiting, or skip")
                reinstallAwaitingDecision = true
                let decision = await withCheckedContinuation {
                    (continuation: CheckedContinuation<ReinstallDecision, Never>) in
                    decisionContinuation = continuation
                }
                reinstallAwaitingDecision = false
                switch decision {
                case .skip:
                    DownloadManager.shared.cancel(record.bundleIdentifier)
                    break attemptLoop
                case .retry: continue attemptLoop
                case .stop:
                    DownloadManager.shared.cancel(record.bundleIdentifier)
                    reinstallStatus = nil
                    return
                }
            }
        }
        reinstallStatus = L10n.t("重装队列已完成", "Reinstall queue finished")
    }

    private func isSatisfied(record: HistoryAppRecord,
                             expectedVersion: String?,
                             state: AppState) -> Bool {
        let installed = InstalledAppMatching.match(
            sourceBundleIdentifier: record.bundleIdentifier,
            in: InstalledAppMatching.index(state.installedApps))
        return PendingInstall(bundleIdentifier: record.bundleIdentifier,
                              expectedVersion: expectedVersion)
            .isSatisfied(by: installed)
    }
}

// MARK: - History UI

struct HistoryView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var selectedEntry: AppEntry?
    @State private var showingImporter = false
    @State private var exportFile: ExportFile?
    @State private var alertMessage: String?
    @State private var confirmingDeleteAll = false
    @State private var confirmingRestoreAllBlacklist = false
    @State private var confirmingPurge: HistoryAppRecord?
    @State private var addingSources = false
    @AppStorage("HistoryAppsCollapsed", store: AppDefaults.store)
    private var appsCollapsed = false
    @AppStorage("HistoryBlacklistCollapsed", store: AppDefaults.store)
    private var blacklistCollapsed = false

    private var entryByID: [String: AppEntry] {
        var map: [String: AppEntry] = [:]
        for entry in state.entries {
            let key = BundleID.normalized(entry.app.bundleIdentifier)
            if map[key] == nil { map[key] = entry }
        }
        return map
    }

    private var missingApps: [HistoryAppRecord] {
        let installedIDs = Set(state.installedApps.flatMap {
            $0.allBundleIdentifiers.map(BundleID.normalized)
        })
        return history.apps.filter { !installedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                actionsSection
                sourcesSection
                appsSection
                blacklistSection
            }
            .task {
                // Entering history re-scans installed apps (no throttle)
                // so records missed while on the App tab are backfilled
                // and migrated ID-only blacklist entries get real
                // names/icons. Returning to the Sources tab already
                // does this via handleSceneBecameActive.
                if !state.isLoading {
                    await state.refreshInstalledOnly()
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(L10n.t("历史记录", "History"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("完成", "Done")) { dismiss() }
                }
            }
            .sheet(item: $selectedEntry) { entry in
                AppDetailView(entry: entry)
            }
            .sheet(item: $exportFile) { file in
                ActivityShareView(items: [file.url])
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.json]) { result in
                handleImport(result)
            }
            .alert(L10n.t("历史记录", "History"), isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button(L10n.t("好", "OK"), role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
            .confirmationDialog(
                L10n.t("删除全部安装记录？", "Delete All Install Records?"),
                isPresented: $confirmingDeleteAll, titleVisibility: .visible
            ) {
                Button(L10n.t("全部删除", "Delete All"), role: .destructive) {
                    history.deleteAllApps()
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.t("删除后进入历史黑名单，扫描不会自动加回；可在下方黑名单中取消恢复。",
                            "Deleted records move to the history blacklist and won't be re-added by scanning; restore them from the blacklist below."))
            }
            .confirmationDialog(
                L10n.t("全部取消黑名单？", "Restore All Blacklisted?"),
                isPresented: $confirmingRestoreAllBlacklist,
                titleVisibility: .visible
            ) {
                Button(L10n.t("全部取消黑名单", "Restore All")) {
                    history.restoreAllBlacklistedApps()
                    Task { await state.refreshInstalledOnly() }
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(L10n.t("黑名单中的记录将全部恢复到历史安装，扫描也会重新记录这些应用。",
                            "All blacklisted records return to install history, and scans will record these apps again."))
            }
            .confirmationDialog(
                L10n.t("彻底删除这条记录？", "Delete This Record for Good?"),
                isPresented: Binding(
                    get: { confirmingPurge != nil },
                    set: { if !$0 { confirmingPurge = nil } }),
                titleVisibility: .visible
            ) {
                Button(L10n.t("彻底删除", "Delete for Good"),
                       role: .destructive) {
                    if let record = confirmingPurge {
                        history.purgeApp(record)
                    }
                    confirmingPurge = nil
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                    confirmingPurge = nil
                }
            } message: {
                Text(L10n.t("将清除与该应用有关的所有安装记录，回到未收录状态，等同从来没安装过。当前已安装的在卸载前不会重新收录，卸载后再安装会重新记录。重新导入备份也可以恢复。",
                            "All install records for this app will be cleared, returning it to unrecorded, as if it had never been installed. If it is currently installed, it won't be recorded again until after it is uninstalled; reinstalling after that records it anew. Re-importing a backup can also restore it."))
            }
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                exportBackup()
            } label: {
                Label(L10n.t("导出备份（源 + 安装记录）", "Export Backup (Sources + Installs)"),
                      systemImage: "square.and.arrow.up")
            }
            Button {
                showingImporter = true
            } label: {
                Label(L10n.t("导入备份", "Import Backup"),
                      systemImage: "square.and.arrow.down")
            }
            Button {
                addAllSources()
            } label: {
                Label(addingSources
                        ? L10n.t("正在逐个添加源…", "Adding sources one by one…")
                        : L10n.t("一键添加全部历史源（\(history.sources.count)）",
                                 "Add All History Sources (\(history.sources.count))"),
                      systemImage: "link.badge.plus")
            }
            .disabled(history.sources.isEmpty || addingSources)
            Button {
                history.startReinstall(missingApps)
            } label: {
                Label(L10n.t("一键逐个重装未安装（\(missingApps.count)）",
                             "Reinstall Missing One by One (\(missingApps.count))"),
                      systemImage: "arrow.down.app")
                    .foregroundStyle(Color.accentColor)
            }
            .disabled(missingApps.isEmpty || history.isReinstalling)
            if let status = history.reinstallStatus {
                VStack(alignment: .leading, spacing: 8) {
                    Text(status).font(.subheadline)
                    if history.reinstallAwaitingDecision {
                        HStack {
                            Button(L10n.t("重试/继续等待", "Retry / Keep Waiting")) {
                                history.reinstallDecision(.retry)
                            }
                            Button(L10n.t("跳过", "Skip")) {
                                history.reinstallDecision(.skip)
                            }
                            Button(L10n.t("停止", "Stop"), role: .destructive) {
                                history.reinstallDecision(.stop)
                            }
                        }
                        .buttonStyle(.bordered)
                    } else if history.isReinstalling {
                        Button(L10n.t("停止重装队列", "Stop Reinstall Queue"),
                               role: .destructive) {
                            history.stopReinstall()
                        }
                    }
                }
            }
        } footer: {
            Text(L10n.t("安装记录在扫描确认装上后自动记录，删除应用也不会消失。重装逐个进行：等上一个装好再发下一个。",
                        "Install records are saved once a scan confirms installation and remain after uninstall. Reinstalls run one at a time, waiting for each to finish."))
        }
    }

    private var sourcesSection: some View {
        Section(header: Text(L10n.t("历史源（\(history.sources.count)）",
                                     "History Sources (\(history.sources.count))"))) {
            if history.sources.isEmpty {
                Text(L10n.t("暂无历史源", "No history sources yet"))
                    .foregroundStyle(.secondary)
            }
            ForEach(history.sources) { record in
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name).font(.headline).lineLimit(1)
                    Text(record.url)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        history.deleteSource(record)
                    } label: {
                        Label(L10n.t("删除", "Delete"), systemImage: "trash")
                    }
                }
            }
        }
    }

    /// Section header that collapses/expands its list, with an
    /// optional trailing action kept outside the toggle button.
    private func collapsibleHeader<Trailing: View>(
        title: String, collapsed: Binding<Bool>,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    collapsed.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: collapsed.wrappedValue
                          ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(collapsed.wrappedValue
                ? L10n.t("已收起", "Collapsed")
                : L10n.t("已展开", "Expanded"))
            Spacer()
            trailing()
        }
    }

    private var appsSection: some View {
        Section(header: collapsibleHeader(
            title: L10n.t("历史安装（\(history.apps.count)）",
                          "Install History (\(history.apps.count))"),
            collapsed: $appsCollapsed,
            trailing: {
            if !history.apps.isEmpty {
                Button(L10n.t("全部删除", "Delete All"), role: .destructive) {
                    confirmingDeleteAll = true
                }
                .font(.caption)
            }
            })) {
            if !appsCollapsed {
                if history.apps.isEmpty {
                    Text(L10n.t("暂无安装记录", "No install records yet"))
                        .foregroundStyle(.secondary)
                }
                ForEach(history.apps) { record in
                    appRow(record)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                                  bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                history.deleteApp(record)
                            } label: {
                                Label(L10n.t("删除", "Delete"),
                                      systemImage: "trash")
                            }
                        }
                }
            }
        }
    }

    private var blacklistSection: some View {
        Section(header: collapsibleHeader(
            title: L10n.t("历史黑名单（\(history.blacklistedApps.count)）",
                          "History Blacklist (\(history.blacklistedApps.count))"),
            collapsed: $blacklistCollapsed,
            trailing: {
            if !history.blacklistedApps.isEmpty {
                Button(L10n.t("全部取消黑名单", "Restore All")) {
                    confirmingRestoreAllBlacklist = true
                }
                .font(.caption)
            }
            }), footer: Text(L10n.t(
            "删除的安装记录会进入黑名单，扫描不会自动加回。左滑取消黑名单即可恢复到历史安装。",
            "Deleted install records land here and scans won't re-add them. Swipe to restore one back to install history."))) {
            if !blacklistCollapsed {
                if history.blacklistedApps.isEmpty {
                    Text(L10n.t("暂无黑名单记录", "No blacklisted records"))
                        .foregroundStyle(.secondary)
                }
                ForEach(history.blacklistedApps) { record in
                    appRow(record, isBlacklisted: true)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16,
                                                  bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing) {
                            Button {
                                confirmingPurge = record
                            } label: {
                                Label(L10n.t("彻底删除", "Delete for Good"),
                                      systemImage: "trash")
                            }
                            .tint(.red)
                            Button {
                                history.restoreApp(record)
                                Task { await state.refreshInstalledOnly() }
                            } label: {
                                Label(L10n.t("取消黑名单", "Restore"),
                                      systemImage: "arrow.uturn.backward")
                            }
                            .tint(Color.accentColor)
                        }
                }
            }
        }
    }

    /// Same card as the 已安装 page when the app is in a current
    /// source; otherwise a plain card built from the record.
    @ViewBuilder
    private func appRow(_ record: HistoryAppRecord,
                        isBlacklisted: Bool = false) -> some View {
        if let entry = entryByID[record.id] {
            AppCard(entry: entry,
                    downloadPhase: downloads.phase(for: record.id),
                    onOpen: { selectedEntry = entry },
                    onInstall: { reinstall(record, isBlacklisted: isBlacklisted) })
        } else {
            HStack(alignment: .top, spacing: 12) {
                AppIcon(url: URL(string: record.iconURL), size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.name).font(.headline).lineLimit(1)
                    if !record.developerName.isEmpty {
                        Text(record.developerName)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(metaText(record))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !record.downloadURL.isEmpty {
                    Button {
                        reinstall(record, isBlacklisted: isBlacklisted)
                    } label: {
                        Text(L10n.t("重装", "Reinstall"))
                            .font(.subheadline).fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 16).padding(.vertical, 7)
                            .background(Color.accentColor.opacity(0.14),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(history.isReinstalling)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    /// Reinstalling a blacklisted app restores its record first, so
    /// the scan that confirms the install can record it again.
    private func reinstall(_ record: HistoryAppRecord,
                           isBlacklisted: Bool) {
        if isBlacklisted { history.restoreApp(record) }
        history.startReinstall([record])
    }

    private func metaText(_ record: HistoryAppRecord) -> String {
        var parts: [String] = []
        if !record.version.isEmpty { parts.append("v\(record.version)") }
        if !record.sourceName.isEmpty { parts.append(record.sourceName) }
        parts.append(record.bundleIdentifier)
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func exportBackup() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("source-browser-backup.json")
        do {
            try history.exportData().write(to: url, options: [.atomic])
            exportFile = ExportFile(url: url)
        } catch {
            alertMessage = L10n.t("导出失败：\(error.localizedDescription)",
                                  "Export failed: \(error.localizedDescription)")
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let counts = try history.importData(Data(contentsOf: url))
                alertMessage = L10n.t(
                    "已导入 \(counts.sources) 个源、\(counts.apps) 条安装记录。可点「一键添加全部历史源」和「一键逐个重装未安装」恢复。",
                    "Imported \(counts.sources) sources and \(counts.apps) install records. Use \"Add All History Sources\" and \"Reinstall Missing\" to restore.")
            } catch {
                alertMessage = L10n.t("导入失败：\(error.localizedDescription)",
                                      "Import failed: \(error.localizedDescription)")
            }
        case .failure(let error):
            alertMessage = L10n.t("导入失败：\(error.localizedDescription)",
                                  "Import failed: \(error.localizedDescription)")
        }
    }

    private func addAllSources() {
        addingSources = true
        Task { @MainActor in
            let urls = history.sources.compactMap { URL(string: $0.url) }
            await state.addSourcesBatch(urls)
            addingSources = false
            alertMessage = L10n.t("历史源已逐个添加完成。",
                                  "History sources added one by one.")
        }
    }
}

struct ExportFile: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}

/// Share sheet that also works from the dylib overlay's hosting
/// controller (presented as a SwiftUI sheet like the other sheets).
struct ActivityShareView: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items,
                                 applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController,
                                context: Context) {}
}
