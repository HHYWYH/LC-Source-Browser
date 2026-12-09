import BackgroundTasks
import SwiftUI
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Larger shared URL cache so AsyncImage icons/screenshots are
        // reused across launches instead of refetched every entry.
        SourceService.configureSharedURLCache()
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: AppState.refreshTaskIdentifier, using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            AppState.scheduleBackgroundRefresh()
            let work = Task { @MainActor in
                await AppState.shared.backgroundRefresh()
                if !Task.isCancelled {
                    refreshTask.setTaskCompleted(success: true)
                }
            }
            refreshTask.expirationHandler = {
                work.cancel()
                refreshTask.setTaskCompleted(success: false)
            }
        }
        AppState.scheduleBackgroundRefresh()
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct LCSourcesPluginApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .task { await state.load() }
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .active:
                        Task { await state.handleSceneBecameActive() }
                    case .background:
                        AppState.scheduleBackgroundRefresh()
                    default:
                        break
                    }
                }
        }
    }
}
