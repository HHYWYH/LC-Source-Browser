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
    private var hostingController: OverlayHostingController?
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
    /// Non-interactive download speed/ETA pill (progress probe).
    private var progressPill: UILabel?
    private var progressHideWork: DispatchWorkItem?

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
        // Progress probe: hook LC's download delegate if present;
        // no-ops (official UI unchanged) when it cannot be found.
        DownloadProgressProbe.installIfPossible()
        center.addObserver(
            self, selector: #selector(downloadProgress(_:)),
            name: DownloadProgressProbe.notificationName, object: nil)
        updateCountCancellable = AppState.shared.$updateCount
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                self?.applyBadge(count: count)
            }
        // The window may already exist (tweak loaded into a running
        // host, or scene activated before we registered).
        attachIfPossible()
        // Migrate pre-1.16.1 manually added sources into
        // LiveContainer's own list (confirmed one by one).
        Task { @MainActor in
            await AppState.shared.migrateManualSourcesToLiveContainer()
        }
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

    /// Show speed/ETA in a small pill at the top of the App page,
    /// beside — never covering — LiveContainer's official download
    /// card (its cancel button and replace confirmation stay usable).
    /// The pill ignores touches and hides itself when updates stop.
    @objc private func downloadProgress(_ notification: Notification) {
        guard let tabBarController, !isSourcesTabSelected,
              let info = notification.userInfo,
              let done = info["done"] as? Int64,
              let total = info["total"] as? Int64 else { return }
        if total > 0, done >= total {
            progressPill?.isHidden = true
            return
        }
        let speed = info["speed"] as? Double ?? 0
        let eta = info["eta"] as? Double ?? -1
        func megabytes(_ bytes: Double) -> String {
            String(format: "%.1f MB", bytes / 1_000_000)
        }
        var text = total > 0
            ? "\(megabytes(Double(done))) / \(megabytes(Double(total)))"
            : megabytes(Double(done))
        if speed > 0 {
            text += " · \(megabytes(speed))/s"
        }
        if eta >= 0 {
            text += eta >= 60
                ? " · " + L10n.t("约 \(Int(eta) / 60) 分钟", "~\(Int(eta) / 60) min left")
                : " · " + L10n.t("约 \(Int(eta)) 秒", "~\(Int(eta))s left")
        }
        let pill: UILabel
        if let existing = progressPill {
            pill = existing
        } else {
            pill = UILabel()
            pill.font = .preferredFont(forTextStyle: .footnote)
            pill.textColor = .label
            pill.backgroundColor = UIColor.secondarySystemBackground
                .withAlphaComponent(0.92)
            pill.layer.cornerRadius = 14
            pill.layer.masksToBounds = true
            pill.textAlignment = .center
            pill.isUserInteractionEnabled = false
            pill.translatesAutoresizingMaskIntoConstraints = false
            progressPill = pill
        }
        if pill.superview !== tabBarController.view {
            tabBarController.view.addSubview(pill)
            NSLayoutConstraint.activate([
                pill.centerXAnchor.constraint(
                    equalTo: tabBarController.view.centerXAnchor),
                pill.topAnchor.constraint(
                    equalTo: tabBarController.view.safeAreaLayoutGuide.topAnchor,
                    constant: 8),
                pill.heightAnchor.constraint(equalToConstant: 28),
            ])
        }
        pill.text = "  \(text)  "
        pill.isHidden = false
        tabBarController.view.bringSubviewToFront(pill)
        progressHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.progressPill?.isHidden = true
        }
        progressHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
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
            progressPill?.isHidden = true
            if !hiddenForThisVisit {
                mountOverlayIfNeeded(in: tabBarController)
                setOverlayHidden(false)
                placeOverlay(in: tabBarController)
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
        let background = UIView()
        background.backgroundColor = .systemGroupedBackground
        overlayBackgroundView = background
        let rootView = DylibRootView(state: AppState.shared, metrics: metrics) { [weak self] in
            self?.hiddenForThisVisit = true
            self?.setOverlayHidden(true)
        }
        let hosting = OverlayHostingController(rootView: rootView)
        hosting.view.backgroundColor = .systemGroupedBackground
        hosting.onLayout = { [weak self] in self?.updateBottomInset() }
        hostingController = hosting
        tabBarController.addChild(hosting)
        placeOverlay(in: tabBarController)
        hosting.didMove(toParent: tabBarController)
    }

    /// Puts the full-screen overlay above LC's page and below the tab bar.
    /// The floating tab bar may be nested inside a container view, so
    /// insert below whichever sibling actually contains it.
    private func placeOverlay(in tabBarController: UITabBarController) {
        guard let background = overlayBackgroundView,
              let overlay = hostingController?.view else { return }
        let tabBar = tabBarController.tabBar
        let page = tabBarController.selectedViewController?.viewIfLoaded

        // Climb from the tab bar until the parent also holds the page.
        var barBranch: UIView = tabBar
        while let parent = barBranch.superview,
              parent !== tabBarController.view,
              !(page?.isDescendant(of: parent) ?? false) {
            barBranch = parent
        }
        guard let container = barBranch.superview else { return }

        let moved = overlay.superview !== container
        container.insertSubview(background, belowSubview: barBranch)
        container.insertSubview(overlay, aboveSubview: background)
        if moved {
            background.translatesAutoresizingMaskIntoConstraints = false
            overlay.translatesAutoresizingMaskIntoConstraints = false
            let root: UIView = tabBarController.view
            NSLayoutConstraint.activate([
                background.topAnchor.constraint(equalTo: root.topAnchor),
                background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                background.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                // Top stays on the safe area (toolbar below the status bar).
                overlay.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
                overlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                // Full bleed: content scrolls underneath the floating bar.
                overlay.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
        }
        updateBottomInset()
    }

    /// Reserve the tab bar's height as safe area so the last card can
    /// scroll clear of it.
    private let metrics = OverlayMetrics()

    private func updateBottomInset() {
        guard let tabBarController, let hosting = hostingController else { return }
        let root: UIView = tabBarController.view
        let tabBar = tabBarController.tabBar
        let barTop = tabBar.convert(tabBar.bounds, to: root).minY
        // Window coordinates, matching SwiftUI's .global space.
        let barTopInWindow = tabBar.convert(tabBar.bounds, to: nil).minY
        if metrics.tabBarTop != barTopInWindow {
            metrics.tabBarTop = barTopInWindow
        }
        let inset = max(0, root.bounds.maxY - barTop - root.safeAreaInsets.bottom) + 8
        if abs(hosting.additionalSafeAreaInsets.bottom - inset) > 0.5 {
            hosting.additionalSafeAreaInsets.bottom = inset
        }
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

/// Reports layout passes (rotation, size changes) without polling.
final class OverlayHostingController: UIHostingController<DylibRootView> {
    var onLayout: (() -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayout?()
    }
}

/// Overlay root: the same ContentView as the IPA edition, plus a
/// draggable button back to LiveContainer's native source page.
@MainActor
final class OverlayMetrics: ObservableObject {
    /// Top edge of the tab bar in window coordinates.
    @Published var tabBarTop = CGFloat.greatestFiniteMagnitude
}

struct DylibRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var metrics: OverlayMetrics
    let onShowNativeSources: () -> Void

    var body: some View {
        ContentView()
            .environmentObject(state)
            .overlay {
                GeometryReader { geo in
                    // The overlay may extend behind the tab bar, so cut
                    // the movable area off above the bar. min() avoids
                    // subtracting twice if geo already excludes it.
                    let frame = geo.frame(in: .global)
                    let visible = min(frame.height,
                                      max(0, metrics.tabBarTop - 16 - frame.minY))
                    NativeSourcesButton(
                        area: CGSize(width: geo.size.width, height: visible),
                        action: onShowNativeSources)
                }
            }
    }
}

/// Owns all drag state, so a drag only re-evaluates this view.
private struct NativeSourcesButton: View {
    let area: CGSize
    let action: () -> Void

    // Position as a 0...1 fraction of the movable area, so it survives
    // rotation and relaunch. Default: bottom trailing.
    @AppStorage("NativeButtonX", store: AppDefaults.store) private var x = 1.0
    @AppStorage("NativeButtonY", store: AppDefaults.store) private var y = 1.0
    @GestureState private var drag: CGSize?
    @State private var buttonSize = CGSize.zero

    var body: some View {
        let margin: CGFloat = 12
        let width = max(1, area.width - buttonSize.width - margin * 2)
        let height = max(1, area.height - buttonSize.height - margin)
        func clamp(_ v: CGFloat, _ limit: CGFloat) -> CGFloat { min(max(v, 0), limit) }
        let left = clamp(x * width + (drag?.width ?? 0), width)
        let top = clamp(y * height + (drag?.height ?? 0), height)

        return Label(L10n.t("LC 原生源页", "LC Sources"), systemImage: "eye.slash")
            .font(.footnote)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            // No live blur while moving.
            .background(drag == nil
                ? AnyShapeStyle(.ultraThinMaterial)
                : AnyShapeStyle(Color(.secondarySystemBackground).opacity(0.92)),
                in: Capsule())
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { buttonSize = proxy.size }
                    .onChange(of: proxy.size) { buttonSize = $0 }
            })
            .contentShape(Capsule())
            .onTapGesture { action() }
            .gesture(
                // Global space: the button moves under the finger.
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        x = clamp(x * width + value.translation.width, width) / width
                        y = clamp(y * height + value.translation.height, height) / height
                    }
            )
            .accessibilityAddTraits(.isButton)
            .offset(x: margin + left, y: margin + top)
    }
}
