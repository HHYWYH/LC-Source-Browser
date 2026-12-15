import SwiftUI
import UIKit

/// Called from the dylib constructor (see DylibBootstrap.m) in every
/// process LiveContainer injects global tweaks into.
@_cdecl("LCSourcesPluginDylibStart")
public func lcsourcesPluginDylibStart() {
    // Host check first: in a guest app this returns immediately and
    // nothing is installed — no timer, no observers, no UI.
    guard DylibCoordinator.isLiveContainerHost else { return }
    DispatchQueue.main.async {
        DylibCoordinator.shared.start()
    }
}

/// Mounts the source-browser overlay on LiveContainer's Sources tab.
///
/// Event-driven only (no polling timer anywhere):
/// - UIScene connect/activate notifications locate the tab bar
///   controller once LiveContainer's window exists.
/// - KVO on `UITabBarController.selectedIndex` shows/hides the
///   overlay as the user switches tabs, and triggers the
///   installed-scan + throttled source refresh on entering Sources.
@MainActor
final class DylibCoordinator {
    static let shared = DylibCoordinator()

    /// True only in the LiveContainer host process.
    ///
    /// In a guest app, LiveContainer spoofs the main bundle to the
    /// guest's own bundle, so the bundle-id check already fails there.
    /// The LC_HOME_PATH vs HOME check is a second guard: in the host
    /// they are the same directory, in a guest LC_HOME_PATH points at
    /// LiveContainer's home while HOME is the guest container.
    /// (SideStore-signed LiveContainer bundle ids look like
    /// `com.kdt.livecontainer.<team>`, hence `contains`.)
    nonisolated static var isLiveContainerHost: Bool {
        let bundleID = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        guard bundleID.contains("livecontainer") else { return false }
        let environment = ProcessInfo.processInfo.environment
        if let lcHome = environment["LC_HOME_PATH"],
           let home = environment["HOME"],
           lcHome != home {
            return false
        }
        return true
    }

    private var started = false
    private weak var tabBarController: UITabBarController?
    private var selectedIndexObservation: NSKeyValueObservation?
    private var hostingController: UIHostingController<DylibRootView>?
    /// User tapped "LC 原生源页": keep the overlay hidden until they
    /// leave the Sources tab and come back.
    private var hiddenForThisVisit = false
    private var didInitialLoad = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        SourceService.configureSharedURLCache()
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(sceneBecameAvailable),
            name: UIScene.didActivateNotification, object: nil)
        center.addObserver(
            self, selector: #selector(sceneBecameAvailable),
            name: UIScene.willConnectNotification, object: nil)
        // The window may already exist (tweak loaded into a running
        // host, or scene activated before we registered).
        attachIfPossible()
    }

    @objc private func sceneBecameAvailable() {
        attachIfPossible()
        // Re-entering the foreground on the Sources tab: refresh the
        // installed scan (e.g. returning after an install).
        if isSourcesTabSelected, hostingController?.view.isHidden == false {
            refreshOnEnter()
        }
    }

    // MARK: Tab bar discovery

    private func attachIfPossible() {
        guard tabBarController == nil,
              let found = Self.findTabBarController() else { return }
        tabBarController = found
        selectedIndexObservation = found.observe(
            \.selectedIndex, options: [.initial, .new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.tabSelectionChanged() }
        }
    }

    private static func findTabBarController() -> UITabBarController? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let root = window.rootViewController,
                   let found = findTabBarController(in: root) {
                    return found
                }
            }
        }
        return nil
    }

    private static func findTabBarController(
        in viewController: UIViewController
    ) -> UITabBarController? {
        if let tabBarController = viewController as? UITabBarController {
            return tabBarController
        }
        for child in viewController.children {
            if let found = findTabBarController(in: child) { return found }
        }
        if let presented = viewController.presentedViewController {
            return findTabBarController(in: presented)
        }
        return nil
    }

    /// Primary LiveContainer tabs: Sources / Apps / Tweaks / Settings.
    /// Secondary instances hide Sources (and Tweaks), so requiring at
    /// least 4 tabs keeps the overlay out of LC2/LC3.
    private var isSourcesTabSelected: Bool {
        guard let tabBarController else { return false }
        let tabCount = tabBarController.tabBar.items?.count ?? 0
        return tabCount >= 4 && tabBarController.selectedIndex == 0
    }

    // MARK: Overlay mount / visibility

    private func tabSelectionChanged() {
        guard let tabBarController else { return }
        if isSourcesTabSelected {
            if !hiddenForThisVisit {
                mountOverlayIfNeeded(in: tabBarController)
                hostingController?.view.isHidden = false
                if let overlayView = hostingController?.view {
                    tabBarController.view.bringSubviewToFront(overlayView)
                }
                refreshOnEnter()
            }
        } else {
            hiddenForThisVisit = false
            hostingController?.view.isHidden = true
        }
    }

    private func mountOverlayIfNeeded(in tabBarController: UITabBarController) {
        guard hostingController == nil else { return }
        let rootView = DylibRootView(state: AppState.shared) { [weak self] in
            self?.hiddenForThisVisit = true
            self?.hostingController?.view.isHidden = true
        }
        let hosting = UIHostingController(rootView: rootView)
        hosting.view.backgroundColor = .systemGroupedBackground
        tabBarController.addChild(hosting)
        tabBarController.view.addSubview(hosting.view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(
                equalTo: tabBarController.view.topAnchor),
            hosting.view.leadingAnchor.constraint(
                equalTo: tabBarController.view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(
                equalTo: tabBarController.view.trailingAnchor),
            // Stop above the tab bar so tab switching stays reachable.
            hosting.view.bottomAnchor.constraint(
                equalTo: tabBarController.tabBar.topAnchor),
        ])
        hosting.didMove(toParent: tabBarController)
        hostingController = hosting
    }

    /// Entering the Sources tab: first time loads sources (cache-first),
    /// later entries re-scan installed apps and do the throttled
    /// source refresh — this is the dylib edition's update check.
    private func refreshOnEnter() {
        let state = AppState.shared
        if didInitialLoad {
            Task { await state.handleSceneBecameActive() }
        } else {
            didInitialLoad = true
            Task { await state.load() }
        }
    }
}

/// Overlay root: the same ContentView as the IPA edition, plus a small
/// escape hatch back to LiveContainer's native source management page
/// (the overlay covers it).
struct DylibRootView: View {
    @ObservedObject var state: AppState
    let onShowNativeSources: () -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ContentView()
                .environmentObject(state)
            Button {
                onShowNativeSources()
            } label: {
                Label("LC 原生源页", systemImage: "eye.slash")
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.trailing, 12)
            .padding(.bottom, 12)
        }
    }
}
