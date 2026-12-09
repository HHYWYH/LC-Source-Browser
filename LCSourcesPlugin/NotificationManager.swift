import Foundation
import UserNotifications

/// Local notifications for newly discovered updates.
/// The same bundleId + new version is only ever notified once.
enum NotificationManager {
    private static let notifiedKey = "NotifiedUpdateKeys"

    static func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// `updates` is (entry name, bundleId, update info) triples.
    static func notifyNewUpdates(_ updates: [(name: String, bundleID: String, info: UpdateInfo)]) async {
        guard !updates.isEmpty else { return }
        await requestAuthorizationIfNeeded()
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }

        var notified = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        for update in updates {
            let key = "\(update.bundleID)|\(update.info.latestVersion)|\(update.info.latestBuildVersion ?? "")"
            guard !notified.contains(key) else { continue }
            notified.insert(key)

            let content = UNMutableNotificationContent()
            content.title = "\(update.name) 有新版本"
            content.body = "已安装 \(update.info.installedVersion)，源中最新 \(update.info.latestVersion)，打开「源浏览器」查看并更新。"
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "update-\(key)", content: content, trigger: nil)
            try? await center.add(request)
        }
        UserDefaults.standard.set(Array(notified), forKey: notifiedKey)
    }
}
