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
/// LiveContainer's guest hook intercepts the install link, shows a
/// restart-to-install prompt and stops handling the URL without queuing
/// any pending install — restarting does NOT then install anything. In
/// that mode the download-and-share button in the detail view is the
/// working fallback.
enum InstallLauncher {
    /// Legacy @AppStorage key from v1.3, kept for compatibility. Any stored
    /// value (including "livecontainer2"/"livecontainer3"/"auto") is now
    /// ignored: installation always targets the primary instance.
    static let preferenceKey = "installScheme"

    /// The only scheme that can install/manage apps.
    static let primaryScheme = "livecontainer"

    /// Shared explanation of the working launch modes, shown in the
    /// install guide and install-failure alerts.
    #if LCS_DYLIB
    static var guidanceText: String {
        L10n.t("""
        dylib 版运行在主 LiveContainer 内，点「安装/更新」会直接调起 LiveContainer 的安装流程。\
        覆盖层会盖住 LiveContainer 原生的源管理页；需要添加/删除源时，点右下角「LC 原生源页」临时隐藏覆盖层，切到其他标签页再回来即可恢复显示。
        """, """
        The dylib edition runs inside the primary LiveContainer; tapping Install/Update starts LiveContainer's install flow directly.\
        The overlay covers LiveContainer's native source management page. To add or remove sources, tap "LC Sources" at the bottom right to temporarily hide the overlay; switch to another tab and back to show it again.
        """)
    }
    #else
    static var guidanceText: String {
        L10n.t("""
        推荐：在主 LiveContainer 里长按「源浏览器」→ 多任务（Multitask）启动，源可直接读取，点「安装/更新」可调起主 LiveContainer 安装。\
        也可以先在主 LiveContainer 里打开一次本 App 同步源列表，再把「源浏览器」转换为共享 App（Shared App）后从副 LiveContainer（灰色图标）启动，点安装同样调起主 LiveContainer；但副实例里只能看到共享的已安装 App，私有 App 可能不显示。\
        若直接在主 LiveContainer 里普通启动本 App，点安装时 LiveContainer 只会提示重启安装且不会排队，清除后台重启后也不会执行安装，无法用深链安装；此时请改用多任务启动，或在 App 详情页点「下载 IPA 并分享安装」，下载后在分享菜单里选择 LiveContainer。\
        安装只能由主 LiveContainer 完成，副 LiveContainer 只能启动 App、不能安装。
        """, """
        Recommended: in the primary LiveContainer, long-press Source Browser and launch it in Multitask mode. Sources can be read directly, and tapping Install/Update lets the primary LiveContainer handle the installation.\
        You can also open this app once in the primary LiveContainer to sync the source list, convert Source Browser to a Shared App, and launch it from a secondary LiveContainer (gray icon); tapping Install still invokes the primary LiveContainer, but only shared apps' installed state is visible there — private apps may not show.\
        If this app is launched normally (non-multitask) in the primary LiveContainer, tapping Install only prompts to restart for installation without queuing anything, and restarting won't install either, so the deep link can't work. Use Multitask mode instead, or tap "Download IPA & Share to Install" on the app detail page and choose LiveContainer in the share sheet.\
        Only the primary LiveContainer can install apps; secondary instances can only launch them.
        """)
    }
    #endif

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
