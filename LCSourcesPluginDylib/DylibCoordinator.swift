import Combine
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
/// - KVO on `UITabBarController.selectedIndex` (plus
///   `selectedViewController` as a fallback signal) shows/hides the
///   overlay as the user switches tabs, and triggers the
///   installed-scan + throttled source refresh on entering Sources.
/// - `UserDefaults.didChangeNotification` on the host defaults
///   reloads when sources are added/removed on LC's native page.
/// - A throttled background check keeps an update-count badge on
///   the Sources tab item, visible without opening the tab.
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
    private var selectedControllerObservation: NSKeyValueObservation?
    private var hostingController: UIHostingController<DylibRootView>?
    /// Full-frame background behind the overlay, covering the strip
    /// above the safe area that the hosting view no longer occupies.
    private var overlayBackgroundView: UIView?
    /// Index of LC's Sources tab, identified by title when possible
    /// (see `identifySourcesTabIndex`), not just assumed to be 0.
    private var sourcesTabIndex = 0
    /// Last tab index we reacted to; dedupes the two KVO signals.
    private var lastKnownSelectedIndex: Int?
    private var updateCountCancellable: AnyCancellable?
    private var defaultsReloadTask: Task<Void, Never>?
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
        // Sources added/removed on LC's native page write the host
        // defaults; reload so the overlay matches without waiting
        // for the next tab entry. Filtered to the standard defaults
        // (our own suite posts with itself as the object).
        center.addObserver(
            self, selector: #selector(hostDefaultsChanged(_:)),
            name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard)
        updateCountCancellable = AppState.shared.$updateCount
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                self?.applyBadge(count: count)
            }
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
        } else {
            // Keep the Sources-tab badge honest without a network
            // fetch on every foregrounding.
            refreshBadgeIfStale()
        }
    }

    @objc private func hostDefaultsChanged(_ notification: Notification) {
        // didChange fires for every host-defaults write; only react
        // when the source list itself actually changed, debounced.
        let current = LiveContainerDiscovery.hostSourceURLs() ?? []
        // AppState.sourceURLs also includes manually added sources;
        // exclude those so they do not look like a host-side change.
        let known = Set(AppState.shared.sourceURLs)
            .subtracting(LiveContainerDiscovery.manualSourceURLs)
        guard Set(current) != known else { return }
        defaultsReloadTask?.cancel()
        defaultsReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.didInitialLoad = true
            await AppState.shared.load()
        }
    }

    // MARK: Tab bar discovery

    private func attachIfPossible() {
        // Re-attach if LC rebuilt its interface (old controller gone
        // or no longer in a window).
        if let existing = tabBarController, existing.view.window != nil {
            return
        }
        guard let found = Self.findTabBarController() else { return }
        tabBarController = found
        sourcesTabIndex = Self.identifySourcesTabIndex(in: found)
        lastKnownSelectedIndex = nil
        selectedIndexObservation = found.observe(
            \.selectedIndex, options: [.initial, .new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.tabSelectionChanged() }
        }
        // Fallback signal: SwiftUI's TabView does not always drive
        // selectedIndex through KVO, but selectedViewController
        // changes on every tab switch.
        selectedControllerObservation = found.observe(
            \.selectedViewController, options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.tabSelectionChanged() }
        }
        applyBadge(count: AppState.shared.updateCount)
        refreshBadgeIfStale()
    }

    /// Identify the Sources tab by its title so an LC update that
    /// reorders tabs does not break the overlay. Falls back to 0,
    /// LC's long-standing layout (Sources / Apps / Tweaks / Settings).
    private static func identifySourcesTabIndex(
        in tabBarController: UITabBarController
    ) -> Int {
        let titles: Set<String> = ["源", "Sources", "Source"]
        if let items = tabBarController.tabBar.items,
           let index = items.firstIndex(where: {
               titles.contains($0.title ?? "")
           }) {
            return index
        }
        return 0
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
        return tabCount >= 4
            && tabBarController.selectedIndex == sourcesTabIndex
    }

    // MARK: Sources-tab update badge

    private func applyBadge(count: Int) {
        guard let tabBarController,
              let items = tabBarController.tabBar.items,
              items.indices.contains(sourcesTabIndex) else { return }
        items[sourcesTabIndex].badgeValue = count > 0 ? "\(count)" : nil
    }

    /// Background update check for the badge: first attach loads
    /// cache-first, later foregrounds refetch at most every 30 min.
    private func refreshBadgeIfStale() {
        let state = AppState.shared
        if didInitialLoad {
            Task { await state.loadIfStale(minInterval: 30 * 60) }
        } else {
            didInitialLoad = true
            Task { await state.load() }
        }
    }

    // MARK: Overlay mount / visibility

    private func tabSelectionChanged() {
        guard let tabBarController else { return }
        // Both KVO signals fire per switch; react once.
        let index = tabBarController.selectedIndex
        guard index != lastKnownSelectedIndex else { return }
        lastKnownSelectedIndex = index
        if isSourcesTabSelected {
            if !hiddenForThisVisit {
                mountOverlayIfNeeded(in: tabBarController)
                setOverlayHidden(false)
                if let overlayView = hostingController?.view {
                    tabBarController.view.bringSubviewToFront(overlayView)
                    tabBarController.view.bringSubviewToFront(
                        tabBarController.tabBar)
                }
                refreshOnEnter()
            }
        } else {
            hiddenForThisVisit = false
            setOverlayHidden(true)
        }
    }

    private func setOverlayHidden(_ hidden: Bool) {
        if hidden {
            // Leaving the Sources tab: let the overlay dismiss the
            // keyboard if its search field is empty.
            NotificationCenter.default.post(
                name: Notification.Name("LCSOverlayWillHide"),
                object: nil)
        }
        hostingController?.view.isHidden = hidden
        overlayBackgroundView?.isHidden = hidden
    }

    private func mountOverlayIfNeeded(in tabBarController: UITabBarController) {
        guard hostingController == nil else { return }
        // Cover the full frame (including under the status bar) so
        // LC's native page never peeks out above the overlay.
        let background = UIView()
        background.backgroundColor = .systemGroupedBackground
        background.translatesAutoresizingMaskIntoConstraints = false
        tabBarController.view.addSubview(background)
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(
                equalTo: tabBarController.view.topAnchor),
            background.leadingAnchor.constraint(
                equalTo: tabBarController.view.leadingAnchor),
            background.trailingAnchor.constraint(
                equalTo: tabBarController.view.trailingAnchor),
            // Extend behind the floating tab bar too: stopping at
            // tabBar.topAnchor left LC's white native page showing
            // around the liquid-glass pill on iOS 27.3.1.
            background.bottomAnchor.constraint(
                equalTo: tabBarController.view.bottomAnchor),
        ])
        overlayBackgroundView = background
        let rootView = DylibRootView(state: AppState.shared) { [weak self] in
            self?.hiddenForThisVisit = true
            self?.setOverlayHidden(true)
        }
        let hosting = UIHostingController(rootView: rootView)
        hosting.view.backgroundColor = .systemGroupedBackground
        tabBarController.addChild(hosting)
        tabBarController.view.addSubview(hosting.view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            // Pin to the safe area, not the physical top: pinned to
            // the top, the hosting view reports a zero top inset and
            // SwiftUI puts the toolbar buttons up in the status bar,
            // overlapping the Dynamic Island and untappable.
            hosting.view.topAnchor.constraint(
                equalTo: tabBarController.view.safeAreaLayoutGuide.topAnchor),
            hosting.view.leadingAnchor.constraint(
                equalTo: tabBarController.view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(
                equalTo: tabBarController.view.trailingAnchor),
            // Stop above the tab bar so tab switching stays reachable.
            // The floating liquid-glass pill visually extends above
            // tabBar's frame top, so leave clearance or it clips the
            // overlay's bottom row (LC Sources button).
            hosting.view.bottomAnchor.constraint(
                equalTo: tabBarController.tabBar.topAnchor, constant: -28),
        ])
        // Keep the tab bar above the full-height background layer.
        tabBarController.view.bringSubviewToFront(tabBarController.tabBar)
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
                Label(L10n.t("LC 原生源页", "LC Sources"), systemImage: "eye.slash")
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
