import Foundation

/// Shared Android wording, kept in its own catalog to avoid interfering with
/// Xcode's extraction of the existing Localizable catalog.
enum JourneyL10n {
    static func string(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, tableName: "JourneyTracking", bundle: .main, value: fallback, comment: "")
    }

    static func format(_ key: String, _ fallback: String, _ arguments: CVarArg...) -> String {
        String(format: string(key, fallback), locale: Locale.autoupdatingCurrent, arguments: arguments)
    }
}
