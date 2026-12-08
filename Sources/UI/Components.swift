import AppKit
import SwiftUI

enum Brand {
    /// Thrum's ember: warm and loud, like a pulse.
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.24)
    static let accentNS = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.24, alpha: 1)

    // Icon tiles, one colour per effect (System Settings style).
    static let scroll = Color(red: 0.23, green: 0.53, blue: 1.0)
    static let pinch = Color(red: 0.55, green: 0.36, blue: 0.96)
    static let swipe = Color(red: 0.08, green: 0.72, blue: 0.65)
    static let edges = Color(red: 0.96, green: 0.62, blue: 0.04)
    static let buttons = Color(red: 0.93, green: 0.28, blue: 0.60)
    static let texture = Color(red: 0.39, green: 0.45, blue: 0.55)
    static let press = Color(red: 0.36, green: 0.42, blue: 0.86)
    static let zones = Color(red: 0.11, green: 0.62, blue: 0.46)
    static let music = accent
    static let speaker = Color(red: 0.94, green: 0.27, blue: 0.27)
}

/// Switch drawn by Thrum itself: ember when on, the same in screenshots and in the app.
struct ThrumSwitch: ToggleStyle {
    var scale: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View {
        let width = 36 * scale, height = 21 * scale
        return HStack(spacing: 8) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? AnyShapeStyle(Brand.accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.16)))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.28), radius: 1.2, y: 0.6)
                    .padding(2.2 * scale)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
            .onTapGesture { configuration.isOn.toggle() }
            .animation(.spring(response: 0.25, dampingFraction: 0.82), value: configuration.isOn)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? Text(tr("on", "вкл")) : Text(tr("off", "выкл")))
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

/// The app icon read from the bundle's own file: the system icon cache can serve an older picture.
enum AppIcon {
    static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }()
}

/// A rounded square with a white SF Symbol, like the icons in System Settings.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(color.gradient))
    }
}

/// A group of rows on a soft card.
struct Card<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

/// Icon, title, one-line description and a switch; the knobs appear while the effect is on.
struct FeatureRow<Content: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    var showsDivider = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                IconTile(symbol: symbol, color: isOn ? color : color.opacity(0.55))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle(isOn: $isOn) { EmptyView() }
                    .toggleStyle(ThrumSwitch(scale: 0.9))
                    .accessibilityLabel(title)
            }
            if isOn {
                VStack(alignment: .leading, spacing: 4) { content() }
                    .padding(.leading, 36)
                    .padding(.top, 7)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.leading, 46)
            }
        }
    }
}

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String
    var scale: Double = 1
    var labelWidth: CGFloat = 62

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            Slider(value: $value, in: range)
                .controlSize(.mini)
                .accessibilityLabel(title)
            Text(String(format: format, value * scale))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
    }
}

struct LevelBar: View {
    let level: Double   // dBFS

    var body: some View {
        GeometryReader { geo in
            let fraction = min(1, max(0, (level + 60) / 60))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(LinearGradient(colors: [Brand.accent.opacity(0.7), Brand.accent], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, geo.size.width * fraction))
                    .animation(.linear(duration: 0.07), value: fraction)
            }
        }
        .frame(height: 5)
    }
}

extension View {
    /// Offscreen renders draw switches and sliders as if the window were key.
    @ViewBuilder func renderAsActive(_ active: Bool) -> some View {
        if active { self.environment(\.controlActiveState, .key) } else { self }
    }
}
