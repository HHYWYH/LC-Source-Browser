import Foundation
import UIKit

/// Invokes the PRIMARY LiveContainer instance to install/update an app via
/// `livecontainer://install?url=<percent-encoded downloadURL>`.
///
/// Only the primary instance can install/manage apps. Secondary instances
/// (`livecontainer2://`, `livecontainer3://`) are launch-only: invoking
/// install on them just shows a "manage apps in the primary LiveContainer"
/// prompt. The correct setup is the opposite direction: run THIS app in a
/// secondary instance (as a Shared App launched from LiveContainer2) or in
/// multitask mode in the primary, and always target the primary scheme
/// here. If this app runs normally (non-multitask) inside the primary,
/// LiveContainer's guest hook intercepts the install link and offers to
/// restart into the host to perform the installation.
enum InstallLauncher {
    /// Legacy @AppStorage key from v1.3, kept for compatibility. Any stored
    /// value (including "livecontainer2"/"livecontainer3"/"auto") is now
    /// ignored: installation always targets the primary instance.
    static let preferenceKey = "installScheme"

    /// The only scheme that can install/manage apps.
    static let primaryScheme = "livecontainer"

    /// Opens the primary LiveContainer install deep link; calls `onFailure`
    /// on the main queue if it could not be opened.
    static func launch(downloadURL: URL, onFailure: @escaping () -> Void) {
        var components = URLComponents()
        components.scheme = primaryScheme
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: downloadURL.absoluteString)]
        guard let url = components.url else {
            DispatchQueue.main.async { onFailure() }
            return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                DispatchQueue.main.async { onFailure() }
            }
        }
    }
}
