import SwiftUI
import UIKit

/// The component names stay stable across themes. This edition pairs warm paper,
/// evergreen ink and a small copper fold. Use onAccent over solid accent fills.
enum Orbit {
    static let canvas = adaptive(0xF8F7F3, 0x171916)
    static let surface = adaptive(0xFFFFFF, 0x222522)
    static let inset = adaptive(0xEEEDE7, 0x2B2F2C)
    static let hairline = adaptive(0xDADBD4, 0x444943)
    static let ink = adaptive(0x20211F, 0xF5F5F0)
    static let secondary = adaptive(0x555953, 0xBCBFB9)
    static let accent = adaptive(0x145D51, 0xA2E0C9)
    static let onAccent = adaptive(0xFFFFFF, 0x112F29)
    static let userBubble = adaptive(0xDFEDE7, 0x253B35)
    static let mint = adaptive(0x65AA93, 0x5FAC95)
    static let copper = adaptive(0xB86C46, 0xE8AA81)
    fileprivate static let deepFold = adaptive(0x0D4C42, 0x398373)

    // Opaque paper tints keep the large illustration legible without requiring
    // a translucent render group or overlapping layers darkening the text area.
    fileprivate static let paperTip = adaptive(0xF2EAE1, 0x29251F)
    fileprivate static let paperCrease = adaptive(0xDDE7E0, 0x1F302B)
    fileprivate static let paperLeaf = adaptive(0xE7EEE7, 0x1D2823)
    fileprivate static let paperBase = adaptive(0xE2EAE4, 0x22312A)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// A cropped paper sculpture on the welcome screen. Conversations, compact
/// heights and increased-contrast layouts get an uninterrupted reading surface.
struct OrbitBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.verticalSizeClass) private var heightClass
    let subdued: Bool

    init(subdued: Bool = false) {
        self.subdued = subdued
    }

    var body: some View {
        Orbit.canvas
            .overlay {
                if !subdued && !reduceTransparency && contrast != .increased && heightClass != .compact {
                    GeometryReader { geometry in
                        let side = min(520, geometry.size.width * 1.04)
                        PaperWing(onPaper: true)
                            .frame(width: side, height: side)
                            .position(x: geometry.size.width + side * 0.07, y: side * 0.36)
                    }
                    .clipped()
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct OrbitEmblem: View {
    let size: CGFloat

    init(size: CGFloat = 112) {
        self.size = max(1, size)
    }

    var body: some View {
        PaperWing(onPaper: false)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Use as a background so it never dictates the size of the composer.
struct OrbitPanel: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    let cornerRadius: CGFloat

    init(cornerRadius: CGFloat = 24) {
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let highContrast = contrast == .increased
        outline.fill(Orbit.surface)
            .overlay {
                outline.strokeBorder(
                    highContrast ? Orbit.secondary : Orbit.hairline,
                    lineWidth: highContrast ? 1.5 : 1 / max(1, displayScale)
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct PaperWing: View {
    let onPaper: Bool

    var body: some View {
        ZStack {
            Fold.tip.fill(onPaper ? Orbit.paperTip : Orbit.copper)
            Fold.crease.fill(onPaper ? Orbit.paperCrease : Orbit.deepFold)
            Fold.leaf.fill(onPaper ? Orbit.paperLeaf : Orbit.mint)
            Fold.base.fill(onPaper ? Orbit.paperBase : Orbit.accent)
        }
    }
}

/// Four silhouettes share the same binding point, like pages opening in a hand.
private enum Fold: Shape {
    case tip, crease, leaf, base

    func path(in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 100, y: rect.minY + rect.height * y / 100)
        }
        var path = Path()
        path.move(to: pt(5, 60))
        switch self {
        case .tip:
            path.addLine(to: pt(47, 9))
            path.addQuadCurve(to: pt(50, 10), control: pt(49, 6))
            path.addQuadCurve(to: pt(38, 49), control: pt(55, 32))
        case .crease:
            path.addLine(to: pt(91, 12))
            path.addQuadCurve(to: pt(94, 14), control: pt(94, 10))
            path.addQuadCurve(to: pt(67, 56), control: pt(94, 38))
            path.addLine(to: pt(15, 74))
        case .leaf:
            path.addLine(to: pt(86, 41))
            path.addQuadCurve(to: pt(89, 44), control: pt(90, 40))
            path.addQuadCurve(to: pt(64, 73), control: pt(86, 64))
            path.addLine(to: pt(25, 88))
        case .base:
            path.addQuadCurve(to: pt(27, 68), control: pt(14, 66))
            path.addLine(to: pt(66, 72))
            path.addLine(to: pt(34, 91))
            path.addQuadCurve(to: pt(25, 90), control: pt(28, 95))
        }
        path.closeSubpath()
        return path
    }
}
