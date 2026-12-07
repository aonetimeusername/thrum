import AppKit
import SwiftUI

/// Offscreen pictures of the UI for the README, the site and the disk image.
/// Nothing is put on screen: views are drawn into a window that is never ordered front.
enum Render {
    /// Draws a SwiftUI view at the screen's backing scale (2x on Retina).
    static func image<V: View>(_ view: V) -> NSImage? {
        let host = NSHostingView(rootView: view.renderAsActive(true))
        host.appearance = NSAppearance(named: .darkAqua)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // Second pass: views that measure themselves settle after the first one.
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
    }

    private static func settingsView() -> some View {
        let model = AppModel.shared
        return SettingsView(model: model, music: model.music, speakerMode: model.speaker, updater: model.updater)
    }

    static func settings(to path: String) -> Int32 {
        prepareApp()
        return write(image(settingsView()), to: path)
    }

    static func welcome(to path: String) -> Int32 {
        prepareApp()
        return write(image(WelcomeView(model: AppModel.shared)), to: path)
    }

    /// 1280x640 banner: the name in Didot, one line, and the top of the settings window.
    static func hero(to path: String) -> Int32 {
        prepareApp()
        guard let settings = image(settingsView()) else { return 1 }
        return write(image(HeroView(settings: settings)), to: path)
    }

    /// 600x400 background for the disk image window: app on the left, Applications on the right.
    static func dmgBackground(to path: String) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        return write(image(DMGBackgroundView()), to: path)
    }
}

struct HeroView: View {
    let settings: NSImage

    var body: some View {
        HStack(alignment: .center, spacing: 70) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Thrum").font(Brand.name(150)).foregroundStyle(.white).nameGlow(150)
                Text(tr("Haptics for the Mac trackpad", "Вибрация для трекпада мака"))
                    .font(Brand.subline(30))
                    .foregroundStyle(Brand.secondary)
                Text(tr("A tick when you scroll and a knock where the page ends. Detents when you pinch, a thump when a swipe switches desktops, a knock at the edge of the screen, and the beat of your music under your finger.",
                        "Щелчок на скролле и стук там, где кончается страница. Щелчки на щипке, толчок, когда свайп листает столы, стук о край экрана и бит музыки под пальцем."))
                    .font(.system(size: 21))
                    .foregroundStyle(Brand.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 560, alignment: .leading)
                    .padding(.top, 34)
                Text(tr("Free · Open source · macOS 14.2+", "Бесплатно · Открытый код · macOS 14.2+").uppercased())
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(3)
                    .foregroundStyle(Brand.caption)
                    .padding(.top, 30)
            }
            Image(nsImage: settings)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 360, height: 552, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                .background { Haze().frame(width: 640, height: 640) }
        }
        .padding(.horizontal, 80)
        .frame(width: 1280, height: 680)
        .background(Color.black)
    }
}

/// Soft round haze of cold white light behind a picture.
struct Haze: View {
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Color(red: 0.95, green: 0.96, blue: 1).opacity(0.5),
                                          Color(red: 0.8, green: 0.85, blue: 1).opacity(0.16),
                                          .clear],
                                 center: .center, startRadius: 0, endRadius: 310))
            .blur(radius: 26)
    }
}

struct DMGBackgroundView: View {
    var body: some View {
        ZStack {
            Color.black
            // From the app (x 150) to Applications (x 450); icons are centred at y 190.
            Path { p in
                p.move(to: CGPoint(x: 236, y: 190))
                p.addLine(to: CGPoint(x: 362, y: 190))
            }
            .stroke(Brand.silver, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 6]))
            Path { p in
                p.move(to: CGPoint(x: 354, y: 183))
                p.addLine(to: CGPoint(x: 363, y: 190))
                p.addLine(to: CGPoint(x: 354, y: 197))
            }
            .stroke(Brand.silver, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            VStack(spacing: 6) {
                Text("Thrum").font(Brand.name(32)).foregroundStyle(.white).nameGlow(32).padding(.top, 30)
                Spacer()
                Text("DRAG THRUM INTO APPLICATIONS")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(2.6)
                    .foregroundStyle(Brand.secondary)
                Text("Перетащи Thrum в «Программы»")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.caption)
                    .padding(.bottom, 34)
            }
        }
        .frame(width: 600, height: 400)
    }
}
