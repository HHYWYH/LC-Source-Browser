import Foundation
import UIKit

/// Invokes a LiveContainer instance to install/update an app via its
/// `livecontainer*://install?url=<percent-encoded downloadURL>` deep link.
///
/// This app itself runs inside LiveContainer (usually the first instance),
/// so opening the plain `livecontainer://` scheme would just talk to the
/// instance already hosting us and does not reliably trigger installation.
/// LiveContainer registers one scheme per instance (`livecontainer`,
/// `livecontainer2`, `livecontainer3`); the known practice is to invoke the
/// second instance. We therefore try the user's preferred scheme first
/// (default: automatic), then fall back through livecontainer2 →
/// livecontainer3 → livecontainer until one opens successfully.
enum InstallLauncher {
    /// UserDefaults / @AppStorage key. Values: "auto" (fallback chain),
    /// "livecontainer2", "livecontainer3", "livecontainer".
    static let preferenceKey = "installScheme"

    static let fallbackSchemes = ["livecontainer2", "livecontainer3", "livecontainer"]

    /// Ordered, de-duplicated schemes to try for the current preference.
    static var schemesToTry: [String] {
        let preference = UserDefaults.standard.string(forKey: preferenceKey) ?? "auto"
        var schemes: [String] = []
        if preference != "auto", fallbackSchemes.contains(preference) {
            schemes.append(preference)
        }
        for scheme in fallbackSchemes where !schemes.contains(scheme) {
            schemes.append(scheme)
        }
        return schemes
    }

    /// Tries each scheme in order; calls `onFailure` on the main queue only
    /// if no LiveContainer instance responded.
    static func launch(downloadURL: URL, onFailure: @escaping () -> Void) {
        attempt(schemes: schemesToTry, downloadURL: downloadURL, onFailure: onFailure)
    }

    private static func attempt(schemes: [String], downloadURL: URL,
                                onFailure: @escaping () -> Void) {
        guard let scheme = schemes.first else {
            DispatchQueue.main.async { onFailure() }
            return
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: downloadURL.absoluteString)]
        guard let url = components.url else {
            attempt(schemes: Array(schemes.dropFirst()),
                    downloadURL: downloadURL, onFailure: onFailure)
            return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                attempt(schemes: Array(schemes.dropFirst()),
                        downloadURL: downloadURL, onFailure: onFailure)
            }
        }
    }
}
