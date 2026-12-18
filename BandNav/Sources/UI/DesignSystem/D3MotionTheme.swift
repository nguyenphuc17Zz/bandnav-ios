import SwiftUI
import UIKit

// MARK: - d3motion-pro Zero-Slop Color Palette

struct D3Palette {
    let scheme: ColorScheme

    var isLight: Bool { scheme == .light }

    // Neutral surfaces (zero blue tint on cards!)
    var bgCanvas: Color { isLight ? Color(hex: 0xF7F7F5) : Color(hex: 0x09090B) }
    var bgTray: Color { isLight ? Color(hex: 0xEEEEEA) : Color(hex: 0x1C1C20) }
    var bgCard: Color { isLight ? Color(hex: 0xFFFFFF) : Color(hex: 0x141417) }
    var bgElevated: Color { isLight ? Color(hex: 0xFFFFFF) : Color(hex: 0x1C1C20) }

    // Hairline borders
    var borderSubtle: Color { isLight ? Color(hex: 0x141416, alpha: 0.08) : Color.white.opacity(0.09) }
    var borderMedium: Color { isLight ? Color(hex: 0x141416, alpha: 0.14) : Color.white.opacity(0.16) }

    // Editorial ink typography
    var textPrimary: Color { isLight ? Color(hex: 0x141416) : Color(hex: 0xF4F4F5) }
    var textSecondary: Color { isLight ? Color(hex: 0x5C5C58) : Color(hex: 0x9095A2) }
    var textMuted: Color { isLight ? Color(hex: 0x8B8B87) : Color(hex: 0x5A6070) }

    // Editorial ink control buttons
    var inkFill: Color { isLight ? Color(hex: 0x141416) : Color(hex: 0xF4F4F5) }
    var inkText: Color { isLight ? Color.white : Color(hex: 0x09090B) }

    // Single hero accent: Royal Signal Blue
    var signal: Color { isLight ? Color(hex: 0x2F5BFF) : Color(hex: 0x3B82F6) }
    var signalSubtle: Color { isLight ? Color(hex: 0xEEF2FF) : Color(hex: 0x3B82F6, alpha: 0.18) }

    // Purposeful semantic accents
    var emerald: Color { isLight ? Color(hex: 0x059669) : Color(hex: 0x22C55E) }
    var emeraldSubtle: Color { isLight ? Color(hex: 0x059669, alpha: 0.12) : Color(hex: 0x22C55E, alpha: 0.16) }
    var amber: Color { isLight ? Color(hex: 0xD97706) : Color(hex: 0xF59E0B) }
    var amberSubtle: Color { isLight ? Color(hex: 0xD97706, alpha: 0.14) : Color(hex: 0xF59E0B, alpha: 0.18) }
    var rose: Color { isLight ? Color(hex: 0xE11D48) : Color(hex: 0xF43F5E) }
    var roseSubtle: Color { isLight ? Color(hex: 0xE11D48, alpha: 0.12) : Color(hex: 0xF43F5E, alpha: 0.16) }

    // Layered ambient shadow color
    var shadowColor: Color { isLight ? Color(hex: 0x141416, alpha: 0.10) : Color.black.opacity(0.55) }
}

// MARK: - Concentric Radii (`innerRadius = max(4, outerRadius - padding)`)

enum D3Radius {
    static let sheet: CGFloat = 28
    static let hud: CGFloat = 24
    static let tile: CGFloat = 18
    static let row: CGFloat = 12
    static let small: CGFloat = 10
}

// MARK: - Physical Spring Presets (mapped directly from d3motion-core.js)

enum D3Spring {
    static let follow = Animation.interpolatingSpring(stiffness: 900, damping: 50)
    static let settle = Animation.interpolatingSpring(stiffness: 280, damping: 22)
    static let soft = Animation.interpolatingSpring(stiffness: 260, damping: 24)
    static let pop = Animation.interpolatingSpring(stiffness: 520, damping: 16)
    static let press = Animation.interpolatingSpring(stiffness: 620, damping: 36)
}

// MARK: - Taptic Haptics

enum D3Haptics {
    @MainActor static func light() {
        let g = UIImpactFeedbackGenerator(style: .light)
        g.impactOccurred()
    }

    @MainActor static func medium() {
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.impactOccurred()
    }

    @MainActor static func heavy() {
        let g = UIImpactFeedbackGenerator(style: .heavy)
        g.impactOccurred()
    }

    @MainActor static func success() {
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(.success)
    }
}

// MARK: - Color Hex Helper

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Hybrid Apple Maps Frosted Glass vs High-Contrast Sunlight Card

enum D3SurfaceStyle {
    /// Subtle frosted glass (`.ultraThinMaterial` + crisp specular edge) for floating map controls & compact pills.
    case frostedGlass
    /// High-contrast nearly-opaque paper/obsidian card for effortless legibility in direct midday Saigon sun.
    case highContrastCard
}

struct D3FloatingSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let style: D3SurfaceStyle

    func body(content: Content) -> some View {
        let p = D3Palette(scheme: colorScheme)
        let tintFill: Color = {
            switch style {
            case .frostedGlass:
                return p.isLight ? Color.white.opacity(0.66) : Color(hex: 0x141417, alpha: 0.72)
            case .highContrastCard:
                return p.bgCard.opacity(p.isLight ? 0.96 : 0.94)
            }
        }()
        let borderColor: Color = {
            switch style {
            case .frostedGlass:
                return p.isLight ? Color.white.opacity(0.82) : Color.white.opacity(0.15)
            case .highContrastCard:
                return p.borderSubtle
            }
        }()

        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(style == .frostedGlass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tintFill)
                }
                .shadow(color: p.shadowColor, radius: style == .frostedGlass ? 12 : 18, x: 0, y: style == .frostedGlass ? 5 : 8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func d3FloatingSurface(
        radius: CGFloat = D3Radius.sheet,
        style: D3SurfaceStyle = .highContrastCard
    ) -> some View {
        modifier(D3FloatingSurfaceModifier(cornerRadius: radius, style: style))
    }
}
