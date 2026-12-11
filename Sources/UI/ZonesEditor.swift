import AppKit
import SwiftUI

enum ZonesWindow {
    private static var window: NSWindow?

    static func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: ZonesEditorView(model: AppModel.shared))
        let w = NSWindow(contentViewController: host)
        previewWhileKey(w)
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.title = tr("Game zones", "Игровые зоны")
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// The live preview (finger dots, levels, the steering's feel) runs only while the window is in front:
    /// left open behind other apps or in the Dock, it would knock in the finger in every app.
    /// The self-test passes its own zones and center, and no queue (it posts on its own thread).
    static func previewWhileKey(_ window: AnyObject, zones: GameZones = .shared,
                                center: NotificationCenter = .default, queue: OperationQueue? = .main) {
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: queue) { _ in
            zones.previewing = true
        }
        center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: queue) { _ in
            zones.previewing = false
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: queue) { _ in
            zones.previewing = false
        }
    }
}

extension ZoneAction {
    var color: Color {
        switch self {
        case .gas: return Color(red: 0.11, green: 0.62, blue: 0.46)
        case .brake: return Color(red: 0.85, green: 0.35, blue: 0.19)
        case .steer, .twoStage: return Color(red: 0.42, green: 0.38, blue: 0.84)
        case .camera: return Color(red: 0.10, green: 0.55, blue: 0.70)
        case .leftClick, .rightClick: return Color(red: 0.22, green: 0.54, blue: 0.87)
        case .key: return Color(red: 0.45, green: 0.45, blue: 0.48)
        case .none: return Color.secondary
        }
    }
}

struct ZonesEditorView: View {
    @ObservedObject var model: AppModel
    @State private var selected = 0

    private var zones: [Zone] { model.zoneSet.zones }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            chips(title: tr("Set", "Набор"), items: ZoneSet.presets.map { ($0.id, $0.title) }, current: model.zoneSet.preset) { id in
                if let p = ZoneSet.presets.first(where: { $0.id == id }) {
                    model.zoneSet = p.make()
                    selected = model.zoneSet.zones.count - 1
                }
            }
            chips(title: tr("Split", "Разбивка"), items: ZoneLayout.allCases.map { ($0.rawValue, $0.title) }, current: model.zoneSet.layout) { id in
                guard let layout = ZoneLayout(rawValue: id) else { return }
                model.zoneSet = ZoneSet(preset: "own", layout: id, zones: layout.zones(), pointer: model.zoneSet.pointer)
                selected = 0
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    ZonePad(zones: zones, selected: $selected)
                        .frame(width: 420, height: (420 * 76.8 / 124.8).rounded())
                    Text(tr("Put a finger on the trackpad: its dot and force show right here. Click a section to set it up.",
                            "Положи палец на трекпад — точка и сила видны прямо тут. Щёлкни секцию, чтобы настроить."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 420)
                if zones.indices.contains(selected) {
                    // A new section gets a new inspector: a key field still waiting for a key would otherwise
                    // outlive the switch and write the key into the section chosen before.
                    ZoneInspector(zone: zoneBinding(selected), index: selected, count: zones.count)
                        .id(zones[selected].id)
                        .frame(width: 250)
                }
            }
            Divider()
            games
        }
        .padding(18)
        .frame(width: 722)
        .tint(Brand.accent)
        .onChange(of: model.zoneSet.zones.count) { _, n in if selected >= n { selected = max(0, n - 1) } }
    }

    private func zoneBinding(_ i: Int) -> Binding<Zone> {
        Binding(get: { model.zoneSet.zones.indices.contains(i) ? model.zoneSet.zones[i] : Zone(x: 0, y: 0, w: 1, h: 1) },
                set: { z in
                    guard model.zoneSet.zones.indices.contains(i) else { return }
                    var set = model.zoneSet
                    set.zones[i] = z
                    set.preset = "own"
                    model.zoneSet = set
                })
    }

    private var header: some View {
        HStack(spacing: 10) {
            IconTile(symbol: "gamecontroller.fill", color: Brand.zones)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Game zones", "Игровые зоны")).font(.system(size: 15, weight: .semibold))
                Text(tr("Gas, brake and buttons on the trackpad, pressed with force",
                        "Газ, тормоз и кнопки на трекпаде — силой нажатия"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            onSwitch
        }
    }

    private var onSwitch: some View {
        Toggle(isOn: $model.zonesOn) { EmptyView() }
            .toggleStyle(ThrumSwitch(scale: 1))
    }

    private func chips(title: String, items: [(String, String)], current: String, pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            FlowLayout(spacing: 6) {
                ForEach(items, id: \.0) { item in
                    Button(item.1) { pick(item.0) }
                        .buttonStyle(ChipStyle(on: item.0 == current))
                }
            }
        }
    }

    private var games: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tr("Turn on by themselves in:", "Сами включаются в:")).font(.system(size: 12)).foregroundStyle(.secondary)
                if model.zoneApps.isEmpty {
                    Text(tr("no games yet", "пока ни в одной игре")).font(.system(size: 12))
                }
                ForEach(model.zoneApps) { app in
                    HStack(spacing: 4) {
                        Text(app.name).font(.system(size: 12))
                        Button { model.zoneApps.removeAll { $0.id == app.id } } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(tr("Forget this game", "Забыть эту игру"))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                Spacer()
            }
            Text(tr("In a game press ⌃⌥G: Thrum remembers it and turns the zones on whenever it is in front. ⌃⌥G again forgets it.",
                    "В игре нажми ⌃⌥G — Thrum запомнит её и будет включать зоны, когда она на экране. Ещё раз ⌃⌥G — забудет."))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(tr("The pointer keeps working (shooters aim with it)", "Курсор работает (в шутерах им целятся)"),
                   isOn: Binding(get: { model.zoneSet.pointer }, set: { model.zoneSet.pointer = $0 }))
                .font(.system(size: 12))
            if !model.accessibilityGranted {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.orange)
                    Text(tr("Keys and clicks need Accessibility access", "Клавишам и кликам нужен доступ «Универсальный доступ»"))
                        .font(.system(size: 11)).foregroundStyle(.orange)
                    Spacer()
                    Button(tr("Open", "Открыть")) { model.askForAccessibility(); if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }.controlSize(.mini)
                }
            }
        }
    }
}

struct ChipStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(on ? 0.13 : configuration.isPressed ? 0.08 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(on ? 0.25 : 0.1), lineWidth: 0.5))
            .contentShape(Rectangle())
    }
}

/// The virtual trackpad: sections, live finger dots and how far each section is pressed.
struct ZonePad: View {
    let zones: [Zone]
    @Binding var selected: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let live = GameZones.shared.live
            GeometryReader { geo in
                let size = geo.size
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5)
                    ForEach(Array(zones.enumerated()), id: \.element.id) { i, z in
                        section(z, level: live.levels[z.id] ?? 0, selected: i == selected)
                            .frame(width: z.w * size.width - 8, height: z.h * size.height - 8)
                            .offset(x: z.x * size.width + 4, y: z.y * size.height + 4)
                            .onTapGesture { selected = i }
                    }
                    ForEach(Array(live.dots.enumerated()), id: \.offset) { _, d in
                        let r = 10 + 14 * min(1, d.travel)
                        Circle()
                            .fill(Color.primary.opacity(0.55))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                            .frame(width: r, height: r)
                            .offset(x: d.x * size.width - r / 2, y: d.yFromTop * size.height - r / 2)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func section(_ z: Zone, level: Double, selected: Bool) -> some View {
        let c = z.action.color
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(c.opacity(0.14))
            if z.action != .steer && z.action != .camera {
                GeometryReader { g in
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Rectangle().fill(c.opacity(0.28)).frame(height: g.size.height * min(1, max(0, level)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            VStack(spacing: 2) {
                Text(z.action.short).font(.system(size: 13, weight: .semibold))
                if let label = keyLabel(z) { Text(label).font(.system(size: 11)) }
                if z.action == .steer, level != 0 {
                    Text(level < 0 ? "◀ \(Int(-level * 100))%" : "\(Int(level * 100))% ▶").font(.system(size: 11).monospacedDigit())
                } else if level > 0.005, z.action != .steer, z.action != .camera {
                    Text("\(Int(min(1, level) * 100))%").font(.system(size: 11).monospacedDigit())
                }
            }
            .foregroundStyle(c)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selected ? Brand.accent : c.opacity(0.35), lineWidth: selected ? 2 : 0.5)
        }
        .contentShape(Rectangle())
    }

    private func keyLabel(_ z: Zone) -> String? {
        switch z.action {
        case .steer: return z.steersByMouse ? tr("mouse", "мышью") : [z.key?.label, z.keyRight?.label].compactMap { $0 }.joined(separator: " · ")
        case .camera: return z.isStick ? tr("stick", "как стик") : tr("like a mouse", "как мышь")
        case .gas, .brake, .key: return z.key?.label
        case .twoStage: return tr("light · deep", "лёгкий · глубокий")
        default: return nil
        }
    }
}

struct ZoneInspector: View {
    @Binding var zone: Zone
    let index: Int
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: tr("Section %d of %d", "Секция %d из %d"), index + 1, count))
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Does", "Что делает")).font(.system(size: 11)).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { zone.action }, set: { setAction($0) })) {
                    ForEach(ZoneAction.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
            if zone.action == .steer {
                segmented(tr("Steers with", "Руль через"), [(false, tr("Keys", "Клавиши")), (true, tr("Mouse", "Мышь"))],
                          Binding(get: { zone.steersByMouse }, set: { zone.steersByMouse = $0 }))
                if zone.steersByMouse {
                    ValueSlider(title: tr("Mouse", "Размах"), value: Binding(get: { zone.mouseTravel }, set: { zone.mouseTravel = $0 }),
                                range: 100...1200, format: "%.0f pt", labelWidth: 56)
                    note(tr("Smooth: turn on mouse steering in the game. Lifting the finger brings it back to straight.",
                            "Плавно: в игре включи руление мышью. Отпустил палец — руль сам встаёт прямо."))
                } else {
                    KeyField(title: tr("Left", "Влево"), key: $zone.key)
                    KeyField(title: tr("Right", "Вправо"), key: $zone.keyRight)
                    note(tr("Keys are on or off, so a partial turn is a quick pulse. Some games smooth it, some don't.",
                            "Клавиши — только «нажата или нет», частичный поворот идёт быстрыми рывками. Одни игры их сглаживают, другие нет."))
                }
                segmented(tr("Straight is", "Прямо —"), [(false, tr("where I land", "где поставил")), (true, tr("zone middle", "середина зоны"))],
                          Binding(get: { zone.centredInZone }, set: { zone.centredInZone = $0 }))
                ValueSlider(title: tr("Full lock", "До упора"), value: Binding(get: { zone.fullLockMM }, set: { zone.fullLockMM = $0 }),
                            range: 6...30, format: "%.0f mm", labelWidth: 56)
            } else if zone.action == .camera {
                segmented(tr("Moves", "Двигается"), [(false, tr("like a mouse", "как мышь")), (true, tr("like a stick", "как стик"))],
                          Binding(get: { zone.isStick }, set: { zone.isStick = $0 }))
                ValueSlider(title: tr("Speed", "Скорость"), value: Binding(get: { zone.speed }, set: { zone.speed = $0 }),
                            range: 0.3...3, format: "×%.1f", labelWidth: 56)
                if zone.isStick {
                    ValueSlider(title: tr("Reach", "Радиус"), value: Binding(get: { zone.fullLockMM }, set: { zone.fullLockMM = $0 }),
                                range: 6...30, format: "%.0f mm", labelWidth: 56)
                }
                note(zone.isStick
                     ? tr("Hold the finger off where it landed and the camera keeps turning. A click is the left button, the deep click the right one.",
                          "Держи палец в стороне от места касания — камера продолжает поворачиваться. Клик — левая кнопка, глубокий — правая.")
                     : tr("Only a finger in this zone turns the camera. A click is the left button, the deep click the right one.",
                          "Камеру крутит только палец в этой зоне. Клик — левая кнопка, глубокий — правая."))
            } else if zone.action.usesKey {
                KeyField(title: tr("Key", "Клавиша"), key: $zone.key)
            }
            if zone.action == .twoStage {
                note(tr("A light click is the left button, pressing on to the deep click adds the right one (aim).",
                        "Лёгкий клик — левая кнопка, дожал до глубокого — правая (прицел)."))
            } else if zone.action != .none && zone.action != .steer && zone.action != .camera {
                VStack(alignment: .leading, spacing: 4) {
                    Text(zone.action.isPedal ? tr("Force: starts and full", "Сила: начало и в пол")
                                             : tr("Force to press", "С какой силы срабатывает"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    ValueSlider(title: tr("Start", "Начало"), value: $zone.start, range: zone.action.startRange, format: "%.0f%%", scale: 100, labelWidth: 56)
                    if zone.action.isPedal {
                        ValueSlider(title: tr("Full", "В пол"), value: $zone.full, range: 0.15...1, format: "%.0f%%", scale: 100, labelWidth: 56)
                    }
                }
            }
            if zone.action != .none {
                Toggle(tr("Feel it in the finger", "Отдача в палец"), isOn: $zone.feel).font(.system(size: 12))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func segmented(_ title: String, _ options: [(Bool, String)], _ value: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Picker("", selection: value) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func setAction(_ a: ZoneAction) {
        var z = zone
        z.action = a
        switch a {
        case .gas: z.key = .w
        case .brake: z.key = .s
        case .steer: z.key = .a; z.keyRight = .d
        case .key: z.key = z.key ?? .space
        default: z.key = nil; z.keyRight = nil
        }
        if a.isPedal { z.start = 0.1; z.full = 0.5 } else if a == .key || a == .leftClick || a == .rightClick { z.start = 0.12; z.full = 0.5 }
        zone = z
    }
}

/// Shows a key; click it and press another key to change it (Esc keeps the old one).
struct KeyField: View {
    let title: String
    @Binding var key: ZoneKey?
    @State private var listening = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
            Button(listening ? tr("Press a key…", "Нажми клавишу…") : (key?.label ?? "—")) { listen() }
                .buttonStyle(ChipStyle(on: listening))
            Spacer()
        }
        .onDisappear { stop() }
    }

    private func listen() {
        stop()
        listening = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: ZoneKey.editorEvents) { e in
            if e.type == .keyDown, e.keyCode == 53 { stop(); return nil }   // Esc keeps the key as it was
            guard let pressed = ZoneKey.from(e) else { return e }        // a modifier let go, Caps Lock, Fn
            key = pressed
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        listening = false
    }
}

/// Chips in rows that wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            var r = rows[rows.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + size.width
            r.height = max(r.height, size.height)
            r.items.append(i)
            rows[rows.count - 1] = r
        }
        return rows
    }
}
