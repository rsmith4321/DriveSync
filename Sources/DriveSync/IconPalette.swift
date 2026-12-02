import SwiftUI

/// Colors are intentionally darker than the Drive palette on light surfaces, and lighter on dark ones.
enum IconTone {
    case mac, drive, change, warning, archive, driveOnly

    private var swatches: (light: UInt32, dark: UInt32, highLight: UInt32, highDark: UInt32) {
        switch self {
        case .mac:       (0x1859B9, 0x8CB7FF, 0x103D86, 0xBCD5FF)
        case .drive:     (0x107344, 0x79DCA2, 0x075231, 0xB1F4CA)
        case .change:    (0x765000, 0xF9CD63, 0x4D3600, 0xFFE79D)
        case .warning:   (0x91431B, 0xFFB184, 0x652B0E, 0xFFD1B6)
        case .archive:   (0xAC332B, 0xFFA49B, 0x7A1F1B, 0xFFCDC8)
        case .driveOnly: (0x68499C, 0xCEB2FF, 0x482B74, 0xE5D6FF)
        }
    }

    /// Filled tiles use white glyphs, so their backgrounds keep the deeper colors in both appearances.
    var tileColor: Color { Self.color(swatches.light) }

    func color(scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        let palette = swatches
        if contrast == .increased {
            return Self.color(scheme == .dark ? palette.highDark : palette.highLight)
        }
        return Self.color(scheme == .dark ? palette.dark : palette.light)
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private struct IconTint: ViewModifier {
    let tone: IconTone?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.backgroundProminence) private var background
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if isEnabled, background == .standard {
            content.foregroundStyle(tone?.color(scheme: scheme, contrast: contrast) ?? .secondary)
        } else {
            content
        }
    }
}

extension View {
    /// Let the native foreground come through when a list row is highlighted or a control is disabled.
    func iconTint(_ tone: IconTone?) -> some View {
        modifier(IconTint(tone: tone))
    }
}
