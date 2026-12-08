import AppKit
import SwiftUI

/// Offscreen pictures of the UI for the README, the site and the disk image.
/// Nothing is put on screen: views are drawn into a window that is never ordered front.
enum Render {
    static var dark: Bool { ProcessInfo.processInfo.environment["THRUM_DARK"] == "1" }

    /// Draws a SwiftUI view at the screen's backing scale (2x on Retina).
    static func image<V: View>(_ view: V, dark: Bool) -> NSImage? {
        let host = NSHostingView(rootView: view.renderAsActive(true))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // Second pass: views that measure themselves (the scrolling panel) settle after the first one.
        let settled = host.fittingSize
        if settled != size {
            window.setContentSize(settled)
            host.frame = NSRect(origin: .zero, size: settled)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = NSImage(size: host.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    static func write(_ image: NSImage?, to path: String) -> Int32 {
        guard let image, let rep = image.representations.first as? NSBitmapImageRep ?? image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("render failed")
            return 1
        }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { print("write failed: \(error)"); return 1 }
        print("\(Int(image.size.width))x\(Int(image.size.height)) pt → \(path)")
        return 0
    }

    private static func prepareApp() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        AppModel.shared.showcase()
        if ProcessInfo.processInfo.environment["THRUM_UNCORK"] == "1" { AppModel.shared.showUncorkCard = true }
    }

    private static func panelView(expand: Bool, dark: Bool) -> some View {
        let model = AppModel.shared
        return PanelView(expandExperiments: expand, scrolls: ProcessInfo.processInfo.environment["THRUM_SCROLLS"] == "1")
            .environmentObject(model)
            .environmentObject(model.music)
            .environmentObject(model.speaker)
            .environmentObject(model.updater)
            .background(VisualPanelBackground(dark: dark))
    }

    static func panel(to path: String) -> Int32 {
        prepareApp()
        let expand = ProcessInfo.processInfo.environment["THRUM_EXPAND"] == "1"
        if ProcessInfo.processInfo.environment["THRUM_TEXTURE"] == "1" { AppModel.shared.textureOn = true; AppModel.shared.pressOn = true }
        return write(image(panelView(expand: expand, dark: dark), dark: dark), to: path)
    }

    static func zones(to path: String) -> Int32 {
        prepareApp()
        let model = AppModel.shared
        model.zonesOn = true
        model.zoneApps = []
        let view = ZonesEditorView(model: model).background(VisualPanelBackground(dark: dark))
        return write(image(view, dark: dark), to: path)
    }

    static func welcome(to path: String) -> Int32 {
        prepareApp()
        let view = WelcomeView(model: AppModel.shared).background(VisualPanelBackground(dark: dark))
        return write(image(view, dark: dark), to: path)
    }

    /// 1280x640 banner: icon, name, one line, and the panel.
    static func hero(to path: String) -> Int32 {
        prepareApp()
        guard let panel = image(panelView(expand: false, dark: true), dark: true) else { return 1 }
        let banner = HeroView(panel: panel)
        return write(image(banner, dark: true), to: path)
    }

    /// 600x400 background for the disk image window: app on the left, Applications on the right.
    static func dmgBackground(to path: String, scale: Double) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        return write(image(DMGBackgroundView(), dark: true), to: path)
    }
}

/// Opaque stand-in for the menu bar window material in pictures.
struct VisualPanelBackground: View {
    let dark: Bool
    var body: some View {
        dark ? Color(red: 0.13, green: 0.12, blue: 0.14) : Color(red: 0.97, green: 0.96, blue: 0.96)
    }
}

struct HeroView: View {
    let panel: NSImage

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.09), Color(red: 0.16, green: 0.08, blue: 0.07)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Brand.accent.opacity(0.35), .clear], center: UnitPoint(x: 0.78, y: 0.55), startRadius: 10, endRadius: 420)
            HStack(alignment: .center, spacing: 56) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 18) {
                        Image(nsImage: AppIcon.image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 112, height: 112)
                        Text("Thrum")
                            .font(.system(size: 92, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                    Text(tr("Your Mac's trackpad, alive.", "Трекпад, который отвечает."))
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.white)
                    Text(tr("Haptic ticks when you scroll, detents when you pinch, a thump when a swipe lands, a knock at the screen edge, and the beat of your music under your finger.",
                            "Щелчки на скролле и щипке, толчок, когда свайп сработал, стук о край экрана и бит музыки под пальцем."))
                        .font(.system(size: 21))
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 560, alignment: .leading)
                    HStack(spacing: 10) {
                        chip(tr("Free", "Бесплатно"))
                        chip(tr("Open source", "Открытый код"))
                        chip("macOS 14+")
                        chip("Force Touch")
                    }
                    .padding(.top, 6)
                }
                Image(nsImage: panel)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 560)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.55), radius: 40, y: 18)
            }
            .padding(.horizontal, 72)
        }
        .frame(width: 1280, height: 680)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(.white.opacity(0.1)))
    }
}

struct DMGBackgroundView: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.08, blue: 0.11), Color(red: 0.17, green: 0.09, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Brand.accent.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.48), startRadius: 4, endRadius: 260)
            // Arrow from the app (x 150) to Applications (x 450), icons centred at y 190.
            Path { p in
                p.move(to: CGPoint(x: 232, y: 196))
                p.addQuadCurve(to: CGPoint(x: 368, y: 196), control: CGPoint(x: 300, y: 160))
            }
            .stroke(Brand.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 10]))
            Path { p in
                p.move(to: CGPoint(x: 354, y: 182))
                p.addLine(to: CGPoint(x: 370, y: 197))
                p.addLine(to: CGPoint(x: 352, y: 206))
            }
            .stroke(Brand.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            VStack(spacing: 4) {
                Spacer()
                Text("Drag Thrum into Applications")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Перетащи Thrum в «Программы»")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.bottom, 34)
            }
        }
        .frame(width: 600, height: 400)
    }
}
