import AppKit
import SwiftUI

/// The studio's look: black, white light, Didot names with a glow, the system font for everything else.
/// Colour only as a signal: green works, red doesn't.
enum Brand {
    static let background = Color.black
    static let text = Color.white
    static let secondary = Color(white: 0.81)    // descriptions (#CFCFCF)
    static let caption = Color(white: 0.55)      // captions, labels
    static let silver = Color(white: 0.78)       // controls, chrome
    static let hairline = Color.white.opacity(0.12)
    static let ok = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let bad = Color(red: 1.0, green: 0.27, blue: 0.23)

    static func didot(_ size: CGFloat) -> Font { .custom("Didot", size: size) }
    /// The product name: bold Didot.
    static func name(_ size: CGFloat) -> Font { .custom("Didot-Bold", size: size) }
    /// The line under the name: Didot italic.
    static func subline(_ size: CGFloat) -> Font { .custom("Didot-Italic", size: size) }
}

extension View {
    /// Cold white glow around a name; `size` is the font size, the glow scales with it.
    func nameGlow(_ size: CGFloat) -> some View {
        let k = size / 100
        return self
            .shadow(color: .white.opacity(0.55), radius: 17 * k)
            .shadow(color: Color(red: 0.9, green: 0.93, blue: 1).opacity(0.45), radius: 45 * k)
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

/// Spaced capitals: section labels.
struct Tag: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(2.4)
            .foregroundStyle(Brand.caption)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Brand.hairline).frame(height: 1) }
}

/// Monochrome switch: white with a black knob when on, dark grey when off.
struct BrandSwitch: ToggleStyle {
    var scale: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View {
        let width = 34 * scale, height = 20 * scale
        return HStack(spacing: 10) {
            configuration.label
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Color.white : Color(white: 0.2))
                Circle()
                    .fill(configuration.isOn ? Color.black : Color(white: 0.55))
                    .padding(3 * scale)
            }
            .frame(width: width, height: height)
            .contentShape(Capsule())
            .onTapGesture { configuration.isOn.toggle() }
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? Text(tr("on", "вкл")) : Text(tr("off", "выкл")))
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

/// Black pill with a thin silver rim and spaced capitals; the main action also glows.
struct BrandButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.8)
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule(style: .circular).fill(Color.black).shadow(color: .white.opacity(primary ? 0.4 : 0), radius: 11))
            // Circular capsule: the continuous one draws stray bars at the ends when stroked.
            .overlay(Capsule(style: .circular).stroke(Brand.secondary.opacity(primary ? 1 : 0.55), lineWidth: 1).padding(0.5))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .contentShape(Capsule())
    }
}

/// A small dot that says whether something works.
struct SignalDot: View {
    let ok: Bool
    var body: some View { Circle().fill(ok ? Brand.ok : Brand.bad).frame(width: 7, height: 7) }
}

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String
    var scale: Double = 1

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(Brand.caption)
                .frame(width: 84, alignment: .leading)
            Slider(value: $value, in: range)
                .controlSize(.small)
                .tint(Brand.silver)
                .accessibilityLabel(title)
            Text(String(format: format, value * scale))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Brand.caption)
                .frame(width: 52, alignment: .trailing)
        }
    }
}

struct LevelBar: View {
    let level: Double   // dBFS

    var body: some View {
        GeometryReader { geo in
            let fraction = min(1, max(0, (level + 60) / 60))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(Color.white).frame(width: max(3, geo.size.width * fraction))
                    .animation(.linear(duration: 0.07), value: fraction)
            }
        }
        .frame(height: 3)
    }
}

extension View {
    /// Offscreen renders draw sliders as if the window were key.
    @ViewBuilder func renderAsActive(_ active: Bool) -> some View {
        if active { self.environment(\.controlActiveState, .key) } else { self }
    }
}
