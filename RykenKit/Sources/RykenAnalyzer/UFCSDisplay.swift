import Foundation

/// Display forms of decoder text. The decoder keeps the original app's
/// Chinese wording so its output stays comparable with the original; these
/// functions translate that wording at display time only.
extension UFCS {
    /// `text` in the user's language when the decoder text has a translation.
    public static func localized(_ text: String) -> String {
        Bundle.module.localizedString(forKey: text, value: text, table: nil)
    }

    /// `summary(for:)` with decoder text translated for display.
    public static func localizedSummary(for m: Message?) -> String {
        if m?.commandName == "Error_Information", case .errorInformation(_, let errors)? = m?.detail {
            return errors.map(localized).joined(separator: " | ")
        }
        return summary(for: m)
    }
}
