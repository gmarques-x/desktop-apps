import Foundation

/// Named semantic color presets available for book spines.
public enum NotesBookPaletteColor: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case red
    case orange
    case yellow
    case green
    case aqua
    case blue
    case purple

    public var displayName: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .aqua: return "Aqua"
        case .blue: return "Blue"
        case .purple: return "Purple"
        }
    }
}

/// Validated explicit book color stored in a book's `.notes-meta.json`.
public enum NotesBookColorValue: Equatable, Hashable, Sendable {
    case preset(NotesBookPaletteColor)
    /// Normalized lowercase 6-digit hex string with leading `#` (e.g. `#3b82f6`).
    case hex(String)

    /// Parses a stored or user-supplied color token.
    /// Returns `nil` for `nil`, empty strings, `"automatic"` / `"auto"`, or invalid values.
    public init?(rawValue: String?) {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        if lower == "automatic" || lower == "auto" {
            return nil
        }

        if let preset = NotesBookPaletteColor(rawValue: lower) {
            self = .preset(preset)
            return
        }

        let hexBody = lower.hasPrefix("#") ? String(lower.dropFirst()) : lower
        guard hexBody.count == 6,
              hexBody.unicodeScalars.allSatisfy({ Self.isHexDigit($0) }) else {
            return nil
        }
        self = .hex("#\(hexBody)")
    }

    public var rawStorageValue: String {
        switch self {
        case let .preset(color):
            return color.rawValue
        case let .hex(value):
            return value
        }
    }

    /// Normalizes a raw color string for storage, returning `nil` if unset or invalid.
    public static func normalizedStorageValue(_ raw: String?) -> String? {
        NotesBookColorValue(rawValue: raw)?.rawStorageValue
    }

    /// Returns `true` when `raw` represents clearing the color to Automatic (`nil`, empty, or `"automatic"`/`"auto"`).
    public static func isAutomaticToken(_ raw: String?) -> Bool {
        guard let raw else { return true }
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.isEmpty || lower == "automatic" || lower == "auto"
    }

    /// Formats sRGB channel values in `[0, 1]` as a normalized lowercase `#rrggbb` hex string.
    public static func hexString(red: Double, green: Double, blue: Double) -> String {
        let r = Int((min(max(red, 0.0), 1.0) * 255.0).rounded())
        let g = Int((min(max(green, 0.0), 1.0) * 255.0).rounded())
        let b = Int((min(max(blue, 0.0), 1.0) * 255.0).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    private static func isHexDigit(_ scalar: UnicodeScalar) -> Bool {
        (scalar.value >= 48 && scalar.value <= 57) // 0-9
            || (scalar.value >= 97 && scalar.value <= 102) // a-f
    }
}
