import Foundation
import ObjectiveC
import os

/// Probe (v1.16.1 test): try to observe LiveContainer's own download
/// progress by hooking its URLSessionDownloadDelegate in-process.
///
/// LC downloads through a background URLSession, so its temporary
/// files are managed by a system process and cannot be watched from
/// here; the delegate callbacks are the only real progress source.
/// If the class or method cannot be found (LC renamed internals),
/// this does nothing and the official UI stays exactly as-is.
///
/// On success it posts `LCSDownloadProgress` notifications with
/// done/total/speed/eta; DylibCoordinator shows a small
/// non-interactive pill next to (never covering) the official card,
/// whose cancel button and replace confirmation must stay usable.
/// Hook installation is logged (subsystem below) so a device test
/// can tell "hook installed, no download yet" from "class not found".
enum DownloadProgressProbe {
    static let notificationName = Notification.Name("LCSDownloadProgress")
    private static let log = Logger(
        subsystem: "com.jhon.lcsourcesplugin.dylib",
        category: "DownloadProgressProbe")

    private static var installed = false
    // Speed estimation state, touched only from the delegate queue
    // callbacks serialized through `stateLock`.
    private static let stateLock = NSLock()
    private static var lastSampleDate: Date?
    private static var lastSampleBytes: Int64 = 0
    private static var smoothedSpeed: Double = 0

    static func installIfPossible() {
        guard !installed else { return }
        installed = true

        let selector = NSSelectorFromString(
            "URLSession:downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:")
        let classNames = ["LiveContainerSwiftUI.DownloadDelegate",
                          "DownloadDelegate"]
        var foundClass: AnyClass?
        var method: Method?
        for name in classNames {
            guard let cls = NSClassFromString(name) else { continue }
            // Only hook a method the class itself implements; hooking
            // an inherited implementation would patch the superclass.
            var count: UInt32 = 0
            guard let list = class_copyMethodList(cls, &count) else { continue }
            for index in 0..<Int(count) where method_getName(list[index]) == selector {
                foundClass = cls
                method = list[index]
                break
            }
            // Frees the array only; Method objects belong to the runtime.
            free(list)
            if method != nil { break }
        }
        guard let cls = foundClass, let method else {
            log.notice("DownloadDelegate hook NOT installed (class/method not found); official progress UI unchanged")
            return
        }

        typealias Original = @convention(c) (
            AnyObject, Selector, URLSession, URLSessionDownloadTask,
            Int64, Int64, Int64) -> Void
        let original = unsafeBitCast(
            method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (
            AnyObject, URLSession, URLSessionDownloadTask,
            Int64, Int64, Int64) -> Void = { object, session, task, written, done, total in
            // Official behavior first, untouched.
            original(object, selector, session, task, written, done, total)
            report(done: done, total: total)
        }
        method_setImplementation(
            method, imp_implementationWithBlock(replacement))
        log.notice("DownloadDelegate hook installed on \(String(describing: cls), privacy: .public)")
    }

    private static func report(done: Int64, total: Int64) {
        let now = Date()
        stateLock.lock()
        var speed = smoothedSpeed
        if let last = lastSampleDate {
            let elapsed = now.timeIntervalSince(last)
            if elapsed > 0.25, done >= lastSampleBytes {
                let instant = Double(done - lastSampleBytes) / elapsed
                speed = smoothedSpeed == 0
                    ? instant : smoothedSpeed * 0.7 + instant * 0.3
                smoothedSpeed = speed
                lastSampleDate = now
                lastSampleBytes = done
            }
        } else {
            lastSampleDate = now
            lastSampleBytes = done
        }
        if total > 0, done >= total {
            lastSampleDate = nil
            lastSampleBytes = 0
            smoothedSpeed = 0
        }
        stateLock.unlock()

        let eta: Double = (total > done && speed > 0)
            ? Double(total - done) / speed : -1
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: notificationName, object: nil,
                userInfo: ["done": done, "total": total,
                           "speed": speed, "eta": eta])
        }
    }
}
