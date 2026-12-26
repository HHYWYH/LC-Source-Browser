import Foundation
import UIKit

/// Route B (dylib edition): the plugin downloads the IPA itself so
/// progress shows on the source page, then hands the local file to
/// LiveContainer via the existing install deep link
/// (`livecontainer://install?url=file://…`). LC skips its own
/// download for a file URL and goes straight to the official
/// install/replace options on the App tab — that handoff is what
/// this build verifies on-device. The IPA edition never uses this:
/// a file in its guest sandbox is not reliably readable by the host,
/// so it keeps the remote-URL deep link (see `InstallFlow`).
@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    enum Phase: Equatable {
        /// Fraction 0...1; stays 0 when the server sends no
        /// Content-Length (fractionCompleted is then unreliable).
        case downloading(Double)
        /// Downloaded, waiting for / returned from LC's install
        /// options. Kept (file included) so cancelling the official
        /// prompt leaves an "安装" button that re-triggers install.
        case ready(URL)
        case failed
    }

    struct Handlers {
        /// Called when the file is handed to LiveContainer (the
        /// moment install polling / queue timeouts should start).
        var onHandoff: () -> Void = {}
        /// The install deep link could not be opened.
        var onLaunchFailure: () -> Void = {}
    }

    @Published private(set) var phases: [String: Phase] = [:]

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var observers: [String: NSKeyValueObservation] = [:]
    private var handlers: [String: Handlers] = [:]
    private var readyExpiry: [String: DispatchWorkItem] = [:]

    private init() {
        cleanupStaleDownloads()
    }

    func phase(for bundleIdentifier: String) -> Phase? {
        phases[BundleID.normalized(bundleIdentifier)]
    }

    /// Install-button tap semantics shared by list card, detail page
    /// and version rows: downloading → cancel, ready → install,
    /// failed / idle → (re)download.
    func handleTap(bundleIdentifier: String, downloadURL: URL,
                   handlers: Handlers, toggleCancel: Bool = true) {
        let id = BundleID.normalized(bundleIdentifier)
        switch phases[id] {
        case .downloading:
            // Queue callers pass toggleCancel=false: attach to the
            // in-flight download instead of cancelling it.
            if toggleCancel {
                cancel(id)
            } else {
                self.handlers[id] = handlers
            }
        case .ready:
            self.handlers[id] = handlers
            install(id)
        case .failed, nil:
            start(id: id, url: downloadURL, handlers: handlers)
        }
    }

    func start(id: String, url: URL, handlers: Handlers) {
        let id = BundleID.normalized(id)
        guard tasks[id] == nil else { return }
        self.handlers[id] = handlers
        let directory = Self.downloadsDirectory
        let file = directory.appendingPathComponent(
            UUID().uuidString + ".ipa")
        var task: URLSessionDownloadTask!
        task = URLSession.shared.downloadTask(with: url) {
            [weak self] temp, response, error in
            // The temp file is deleted when this callback returns,
            // so move it out first, synchronously.
            var moved: URL?
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let temp, error == nil, (200..<300).contains(code) {
                try? FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true)
                if (try? FileManager.default.moveItem(
                    at: temp, to: file)) != nil {
                    moved = file
                }
            }
            let cancelled = (error as? URLError)?.code == .cancelled
            Task { @MainActor in
                self?.finish(id: id, task: task, file: moved,
                             cancelled: cancelled)
            }
        }
        tasks[id] = task
        phases[id] = .downloading(0)
        observers[id] = task.progress.observe(\.fractionCompleted) {
            [weak self] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in
                guard let self, self.tasks[id] === task,
                      case .downloading = self.phases[id] else { return }
                // Unknown total: fraction can be negative or jump;
                // clamp and let the UI show an indeterminate label.
                self.phases[id] = .downloading(min(1, max(0, value)))
            }
        }
        task.resume()
    }

    func cancel(_ bundleIdentifier: String) {
        let id = BundleID.normalized(bundleIdentifier)
        tasks[id]?.cancel()
        tasks[id] = nil
        observers[id] = nil
        handlers[id] = nil
        if case .downloading = phases[id] {
            phases[id] = nil
        }
    }

    /// Hand the downloaded file to LiveContainer. Phase stays
    /// `.ready`: if the user cancels LC's install/replace prompt,
    /// the button still offers 安装； scan-confirmed installation
    /// clears it via `clearReady`.
    func install(_ bundleIdentifier: String) {
        let id = BundleID.normalized(bundleIdentifier)
        guard case .ready(let file) = phases[id] else { return }
        handlers[id]?.onHandoff()
        InstallLauncher.launch(downloadURL: file) { [weak self] in
            Task { @MainActor in
                self?.handlers[id]?.onLaunchFailure()
            }
        }
    }

    /// Installation scan-confirmed: drop the ready file and phase.
    func clearReady(_ bundleIdentifier: String) {
        let id = BundleID.normalized(bundleIdentifier)
        guard case .ready(let file) = phases[id] else { return }
        try? FileManager.default.removeItem(at: file)
        phases[id] = nil
        handlers[id] = nil
        readyExpiry[id]?.cancel()
        readyExpiry[id] = nil
    }

    /// Remove leftovers from previous sessions. Files backing a
    /// current `.ready` phase are kept; anything else in the
    /// directory is stale (LC does not clean this folder).
    func cleanupStaleDownloads() {
        let directory = Self.downloadsDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil) else { return }
        let keep = Set(phases.values.compactMap { phase -> URL? in
            if case .ready(let file) = phase { return file }
            return nil
        })
        for file in contents where !keep.contains(file) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func finish(id: String, task: URLSessionDownloadTask,
                        file: URL?, cancelled: Bool) {
        // A cancel() already cleared state; a newer task for the
        // same id must not be clobbered by this stale callback.
        guard tasks[id] === task else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        tasks[id] = nil
        observers[id] = nil
        if cancelled {
            phases[id] = nil
            handlers[id] = nil
            return
        }
        guard let file else {
            phases[id] = .failed
            return
        }
        phases[id] = .ready(file)
        scheduleReadyExpiry(id)
        if UIApplication.shared.applicationState == .active {
            install(id)
        }
    }

    /// A ready file the user never installs should not sit in tmp
    /// forever; after an hour drop phase + file (button returns to
    /// 安装/更新 and re-downloads). Trade-off vs. keeping it until
    /// scan-confirmed: bounded disk use.
    private func scheduleReadyExpiry(_ id: String) {
        readyExpiry[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.clearReady(id) }
        }
        readyExpiry[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3600,
                                      execute: work)
    }

    private static var downloadsDirectory: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("LCSDownloads", isDirectory: true)
    }
}

/// Single entry point for every Install/Update tap.
/// dylib: self-download + file handoff (DownloadManager).
/// IPA: unchanged remote-URL deep link.
@MainActor
enum InstallFlow {
    static func start(bundleIdentifier: String, downloadURL: URL,
                      noteLaunched: @escaping () -> Void,
                      onFailure: @escaping () -> Void,
                      toggleCancel: Bool = true) {
        #if LCS_DYLIB
        DownloadManager.shared.handleTap(
            bundleIdentifier: bundleIdentifier,
            downloadURL: downloadURL,
            handlers: .init(onHandoff: noteLaunched,
                            onLaunchFailure: onFailure),
            toggleCancel: toggleCancel)
        #else
        noteLaunched()
        InstallLauncher.launch(downloadURL: downloadURL,
                               onFailure: onFailure)
        #endif
    }
}
