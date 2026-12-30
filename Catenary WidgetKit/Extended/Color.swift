import SwiftUI

extension Color {
    /// `RRGGBB` with or without a leading `#`. Returns nil for anything else rather than trapping,
    /// since a crash in the extension leaves the Live Activity blank.
    init?(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else { return nil }
        self.init(
            red: Double((rgb & 0xFF0000) >> 16) / 255,
            green: Double((rgb & 0x00FF00) >> 8) / 255,
            blue: Double(rgb & 0x0000FF) / 255
        )
    }
}
