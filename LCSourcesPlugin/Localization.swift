import Foundation

/// In-code UI localization. The dylib edition runs inside the
/// LiveContainer host process, where Bundle.main is LiveContainer
/// itself, so .strings resource bundles cannot be used; both the IPA
/// and dylib editions pick copy by the system's preferred language.
enum L10n {
    static var isChinese: Bool {
        Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
    }

    static func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
