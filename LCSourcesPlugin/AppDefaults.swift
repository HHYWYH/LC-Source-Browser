import Foundation

/// Where 源浏览器 persists its own preferences (favorites, ignored
/// versions, caches, ...).
///
/// IPA edition: the app's standard defaults (inside its guest container).
/// dylib edition: the code runs inside the LiveContainer host process,
/// whose standard defaults belong to LiveContainer itself, so use a
/// dedicated suite instead of polluting the host's preferences. The two
/// editions therefore do not share favorites/ignored versions.
enum AppDefaults {
    static let store: UserDefaults = {
        #if LCS_DYLIB
        return UserDefaults(suiteName: "com.jhon.lcsourcesplugin.dylib")
            ?? .standard
        #else
        return .standard
        #endif
    }()
}
