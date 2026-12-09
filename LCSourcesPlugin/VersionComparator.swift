import Foundation

/// Version comparison rules:
/// - strip a leading "v"/"V" (when followed by a digit)
/// - split on ".", "-" and "_"
/// - numeric segments compare numerically, others lexicographically
/// - missing trailing segments count as 0, so 1.0 == 1.0.0 < 1.0.1
enum VersionComparator {
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = segments(of: lhs)
        let b = segments(of: rhs)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : "0"
            let right = index < b.count ? b[index] : "0"
            let result = compareSegment(left, right)
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    static func compareBuild(_ lhs: String?, _ rhs: String?) -> ComparisonResult {
        compareSegment(lhs ?? "0", rhs ?? "0")
    }

    static func compareVersions(_ lhs: AppVersion, _ rhs: AppVersion) -> ComparisonResult {
        let byVersion = compare(lhs.version, rhs.version)
        if byVersion != .orderedSame { return byVersion }
        return compareBuild(lhs.buildVersion, rhs.buildVersion)
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(current, candidate) == .orderedAscending
    }

    private static func segments(of version: String) -> [String] {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if (text.hasPrefix("v") || text.hasPrefix("V")),
           text.dropFirst().first?.isNumber == true {
            text = String(text.dropFirst())
        }
        return text.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" })
            .map(String.init)
    }

    private static func compareSegment(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if let left = Int(lhs), let right = Int(rhs) {
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
            return .orderedSame
        }
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }
}
