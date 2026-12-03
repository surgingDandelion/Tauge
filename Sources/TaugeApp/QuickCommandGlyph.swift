import SwiftUI

/// The terminal-prompt mark used for quick commands everywhere: a centred
/// ">_" instead of a generic lightning or code glyph.
struct QuickCommandGlyph: View {
    var size: CGFloat = 11
    var tint: Color = Theme.accent

    var body: some View {
        Text(">_")
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .tracking(0.2)
            .foregroundStyle(tint)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// Square icon tile for the prompt mark. Unlike the generic TechIconTile this
/// has no corner tick, so the glyph is visually and geometrically centred.
struct QuickCommandGlyphTile: View {
    var size: CGFloat = 30
    var tint: Color = Theme.accent
    var hovered: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(hovered ? 0.26 : 0.18),
                                              tint.opacity(hovered ? 0.15 : 0.10)],
                                     startPoint: .top,
                                     endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(tint.opacity(hovered ? 0.55 : 0.35), lineWidth: 0.8)
            QuickCommandGlyph(size: size * 0.46, tint: tint)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
