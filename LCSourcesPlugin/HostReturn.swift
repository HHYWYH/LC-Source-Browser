import Foundation
import ObjectiveC

/// Returns from this guest app to the LiveContainer host UI ("restart").
///
/// In classic mode the guest and the host share one process: LiveContainer
/// removes the "selected"/"selectedContainer" defaults before invoking the
/// guest's main, so relaunching the process comes back to the host UI.
/// LiveContainer's own relaunch entry point is the class method
/// `+[LCSharedUtils launchToGuestAppWithClassicMode:]`, which reopens its
/// own bundle via LaunchServices and then kills the current process;
/// LiveContainer's guest hooks call it the same way, via
/// `NSClassFromString(@"LCSharedUtils")`. We do the same through the ObjC
/// runtime so there is no link-time dependency on LiveContainer internals.
///
/// Returns false when the class/method is unavailable (e.g. multitask
/// LiveProcess mode, or not running inside LiveContainer at all). Callers
/// must NOT fall back to `exit(0)` — that just goes to the home screen.
enum HostReturn {
    static func returnToLiveContainer() -> Bool {
        guard let cls = NSClassFromString("LCSharedUtils") else { return false }
        let selector = NSSelectorFromString("launchToGuestAppWithClassicMode:")
        guard let method = class_getClassMethod(cls, selector) else { return false }
        let imp = method_getImplementation(method)
        typealias LaunchFunction = @convention(c) (AnyClass, Selector, UInt) -> Bool
        let launch = unsafeBitCast(imp, to: LaunchFunction.self)
        // 0 is the mode LiveContainer's own guest hooks use to relaunch
        // back into the host. On success the process is replaced/killed
        // by LiveContainer, so this may never return.
        return launch(cls, selector, 0)
    }
}
