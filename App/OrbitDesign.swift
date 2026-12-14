import SwiftUI
import UIKit

/// Shared, dynamic sRGB tokens. Only onAccent is intended for a solid accent fill.
enum Orbit {
    static let canvas = adaptive(0xF5F6FB, 0x10111A)
    static let surface = adaptive(0xFFFFFF, 0x1B1D2B)
    static let ink = adaptive(0x17182A, 0xF5F5FA)
    static let secondary = adaptive(0x565B70, 0xB5B7CD)
    static let accent = adaptive(0x5146CE, 0xABA5FF)
    static let onAccent = adaptive(0xFFFFFF, 0x10111A)
    static let userBubble = adaptive(0xE8E6FF, 0x302D55)
    static let mint = adaptive(0x2EAF9D, 0x75E2CF)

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

/// Place behind the entire conversation, not inside a scrolling row.
struct OrbitBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let subdued: Bool

    init(subdued: Bool = false) {
        self.subdued = subdued
    }

    var body: some View {
        Orbit.canvas
            .overlay {
                if !reduceTransparency && contrast != .increased {
                    GeometryReader { geometry in
                        let bounds = geometry.size
                        let radius = min(360, min(bounds.width, bounds.height) * 0.76)
                        halo(Orbit.accent, radius: radius)
                            .position(x: bounds.width * 0.95, y: bounds.height * 0.09)
                        halo(Orbit.mint, radius: radius * 0.9)
                            .position(x: bounds.width * 0.04, y: bounds.height * 0.86)
                    }
                    .clipped()
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func halo(_ color: Color, radius: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(
                colors: [color.opacity(subdued ? 0.045 : 0.16), color.opacity(0)],
                center: .center, startRadius: 0, endRadius: max(1, radius)
            ))
            .overlay {
                if !subdued {
                    Ellipse()
                        .stroke(color.opacity(0.12), lineWidth: 1)
                        .frame(width: radius * 1.7, height: radius * 0.68)
                        .rotationEffect(.degrees(-32))
                }
            }
            .frame(width: radius * 2, height: radius * 2)
    }
}

/// Static vector artwork. All dimensions scale from the requested edge.
struct OrbitEmblem: View {
    let size: CGFloat

    init(size: CGFloat = 112) {
        self.size = max(1, size)
    }

    var body: some View {
        ZStack {
            orbit(-35)
            orbit(15)
            orbit(65)
            Circle()
                .fill(LinearGradient(
                    colors: [Orbit.mint, Orbit.accent, Orbit.accent],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .frame(width: size * 0.29, height: size * 0.29)
            Circle()
                .fill(Orbit.mint)
                .overlay {
                    Circle().stroke(Orbit.canvas, lineWidth: size * 0.02)
                }
                .frame(width: size * 0.115, height: size * 0.115)
                .offset(x: size * 0.36, y: -size * 0.252)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func orbit(_ angle: Double) -> some View {
        Ellipse()
            .stroke(LinearGradient(
                colors: [Orbit.accent, Orbit.mint],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ), lineWidth: max(1, size * 0.018))
            .frame(width: size * 0.88, height: size * 0.41)
            .rotationEffect(.degrees(angle))
    }
}
