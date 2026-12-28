// MIDI Tools (Mantra): one app for everything that fits Ableton Live to Marko's hands. Marko, 13.10.2026:
// "Same principle as Davinci Resolve: we need to create Ableton Live actions. Right now everything what's related to
// Ableton Live can be under the same roof." The modules (Module.swift) are switched on and off here; each has its
// section in the window, its rows in the menu-bar menu, and its hot keys, live only while Live is in front.
// v16 (30.10.2026, Marko: "If permissions are not set, it needs to have text in the top right"): PERMISSIONS on the ON / OFF row.
import SwiftUI
import AppKit

final class Umbrella: NSObject, ObservableObject, NSMenuDelegate {
    @Published var on: [String: Bool] = [:]
    // the window is in tabs, one per module (Marko, 27.10.2026: "organize the whole user interface in tabs"); the
    // tab last chosen comes back
    @Published var tab: String = SETTINGS.read()["tab"] as? String ?? "mackie" {
        didSet { SETTINGS.change { $0["tab"] = self.tab } }
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    override init() {
        super.init()
        MODULES = [MackieModule(), MidiKeysModule()]
        let saved = SETTINGS.read()["modules"] as? [String: Bool] ?? [:]
        let shared = MidiShared.load()        // the MIDI modules' on / off is ONE state for both apps (MANTRA_MIDI_MODULES)
        for m in MODULES { on[m.id] = shared[m.id] ?? saved[m.id] ?? m.defaultOn }
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        item.button?.attributedTitle = Umbrella.barTitle(); item.button?.toolTip = "MIDI Tools (Mantra): MIDI to MK Control and MIDI to Key Stroke"
        HoverCard.attach(to: item, autoPipe: true) { [weak self] in
            guard let self = self else { return HoverCard.Content(name: "MIDI Tools (Mantra)", what: "", state: "") }
            return HoverCard.Content(name: "MIDI Tools (Mantra)", what: "MIDI to MK Control and MIDI to Key Stroke", state: (self.on.values.contains(true) ? "ON" : "OFF"), stateColor: .systemGreen, lines: ["Modules on: " + (self.on.filter { $0.value }.keys.sorted().joined(separator: ", ")), "Modules off: " + (self.on.filter { !$0.value }.keys.sorted().joined(separator: ", "))])
        }
        // --shot only draws: nothing runs. The engines are started by MidiHost, in the owner process only.
        if !SHOT {
            MidiHost.shared.onChange = { [weak self] in
                guard let self = self else { return }
                for id in MidiShared.ids { self.on[id] = MidiHost.shared.on[id] ?? true }
                self.rebindKeys(); self.paint()
            }
            MidiHost.shared.start(app: APP_NAME, mods: MODULES.compactMap { m in
                if let k = m as? MackieModule { return MidiHost.Mod(id: k.id, setOn: { k.setOn($0) }, reload: { k.engine.load() }) }
                if let k = m as? MidiKeysModule { return MidiHost.Mod(id: k.id, setOn: { k.setOn($0) }, reload: { k.engine.load() }) }
                return nil
            }, log: { AppLog.write($0) })
        }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == BUNDLE else { return }
            self?.paint()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { for m in MODULES where self?.on[m.id] == true { m.liveCame() } }
        }
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == BUNDLE else { return }
            for m in MODULES where self?.on[m.id] == true { m.liveLeft() }
            self?.paint()
        }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            if liveFront() { HotKeys.shared.arm() } else { HotKeys.shared.disarm() }
        }
        rebindKeys(); paint()
    }
    // the mark in the menu bar: the word MIDI; it has no on / off state, so this is its one colour
    static func barTitle() -> NSAttributedString {
        NSAttributedString(string: "MIDI", attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: KIT_ORANGE])
    }
    // tests/bar_colour_test.py: the title drawn into a bitmap, the colour of its most opaque pixel
    static func drawnColour() -> String {
        let title = barTitle(), size = title.size()
        let w = Int(size.width.rounded(.up)) * 4, h = Int(size.height.rounded(.up)) * 4
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return "no bitmap" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: 4, y: 4)
        title.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        var best: NSColor?
        for x in 0..<w { for y in 0..<h {
            if let c = rep.colorAt(x: x, y: y), c.alphaComponent > (best?.alphaComponent ?? 0.5) { best = c }
        } }
        guard let b = best else { return "nothing drawn" }
        func n(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02x%02x%02x", n(b.redComponent), n(b.greenComponent), n(b.blueComponent))
    }
    func setModule(_ id: String, _ v: Bool) {
        MidiHost.shared.setOn(id, v); on[id] = v   // shared: the host starts or stops the engine in the owner process
        rebindKeys(); paint()
    }
    func rebindKeys() { HotKeys.shared.set(MODULES.filter { on[$0.id]! }.flatMap { $0.hotkeys() }) }
    func paint() { objectWillChange.send() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for m in MODULES where on[m.id]! {
            let head = NSMenuItem(title: m.title + "  ·  " + m.status(), action: nil, keyEquivalent: ""); head.isEnabled = false
            menu.addItem(head)
            m.menuItems().forEach { menu.addItem($0) }
            menu.addItem(.separator())
        }
        let s = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ""); s.target = self; menu.addItem(s)
    }
    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.title.contains("MIDI Tools (Mantra)") && ($0.isVisible || $0.isMiniaturized) }) {
            w.deminiaturize(nil); w.makeKeyAndOrderFront(nil)
        } else {
            NSWorkspace.shared.open(Bundle.main.bundleURL)   // the window was closed: a reopen makes it again
        }
    }
}

struct ModuleSection: View {
    @ObservedObject var u: Umbrella
    let m: LiveModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(m.title).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(.white)
                Word(text: "ON", on: u.on[m.id]!) { u.setModule(m.id, true) }
                Word(text: "OFF", on: !u.on[m.id]!) { u.setModule(m.id, false) }
                Spacer()
                Text(m.status()).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(AMBER)
            }
            Small(text: m.about)
            if let l = MidiHost.shared.line { Text(l).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(AMBER) }
            if u.on[m.id]! { m.settingsView() }
        }
    }
}

// THE TABS: one per module, its title; lit is the tab shown, a dot says whether the module is on. In a narrow window
// they go on two lines instead of being cut.
struct TabRow: View {
    @ObservedObject var u: Umbrella
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { ForEach(MODULES.indices, id: \.self) { tab(MODULES[$0]) } }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) { ForEach(0..<2, id: \.self) { tab(MODULES[$0]) } }
                HStack(spacing: 4) { ForEach(2..<MODULES.count, id: \.self) { tab(MODULES[$0]) } }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
    }
    func tab(_ m: LiveModule) -> some View {
        let lit = u.tab == m.id
        return HStack(spacing: 5) {
            Circle().fill(u.on[m.id] == true ? GREEN : GREY).frame(width: 6, height: 6)
            Text(m.title).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(lit ? .white : GREY).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Color.white.opacity(0.10) : .clear))
        .contentShape(Rectangle()).onTapGesture { u.tab = m.id }
    }
}

struct SettingsView: View {
    @ObservedObject var u: Umbrella
    @AppStorage("onTop") private var onTop = false
    var body: some View {
        VStack(spacing: 0) {
        // the first row: the app ON / OFF, ✕ at the far right (MANTRA_MANIFEST swift-apps.md, 19.10.2026). Marko: "In
        // the top of every user interface, there will now be an on/off switch". Running is ON; OFF stops every module
        // (applicationWillTerminate) and quits. ✕ closes the window only.
        HStack(spacing: 0) {
            Text("MIDI TOOLS (MANTRA)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(.white).padding(.trailing, 6)
            Spacer()
            Text("v\(VERSION)").font(.system(size: 11, design: .monospaced)).foregroundColor(GREY).padding(.trailing, 8)
                .onTapGesture { NSWorkspace.shared.open(URL(string: RELEASES)!) }.help("the page of the app")
            // v18, TOP (Marko, 31.10.2026: "On, off and top. Please build it in every application.")
            Word(text: "TOP", on: onTop, action: { onTop.toggle(); floatWindows(onTop) }, id: "top")
                .help("Always on top: green, the window stays above every other window")
            PermissionsWord()                           // v16: only while a permission is missing (Permissions.swift)
            CloseX(action: { NSApp.terminate(nil) }, label: "Quit app", help: "quit the app (no ON / OFF button: the window's ✕ quits)")
        }
        .padding(.leading, 24).padding(.trailing, 10).padding(.vertical, 8)
        Divider()
        TabRow(u: u)
        Divider()
        // the window is resizable and the page takes its width, so a long line wraps instead of being cut (Marko,
        // 25.10.2026: "It's cutting the text. There is no margin between text and the window ... windows can be
        // resizable"; the fixed 640 let one wide row push the whole page past both edges)
        // the page is given exactly the window's width less its 24-point margins: a too-wide row inside a module can no
        // longer widen the page and push it past both edges; the texts wrap inside
        GeometryReader { g in
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Label10(text: "ABLETON LIVE")
                    Spacer()
                    Text(liveApp() == nil ? "NOT RUNNING" : "RUNNING").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(liveApp() == nil ? GREY : GREEN)
                }
                if let m = MODULES.first(where: { $0.id == u.tab }) ?? MODULES.first { ModuleSection(u: u, m: m) }
                Text("© 2026 Mantra Productions").font(.system(size: 11)).foregroundColor(GREY).frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(width: max(200, g.size.width - 48), alignment: .leading)
            .clipped()
            .padding(24)
        }
        }
        }
        .frame(minWidth: 640, idealWidth: 820, maxWidth: .infinity, minHeight: 480, idealHeight: 820, maxHeight: .infinity)
        .background(INK).preferredColorScheme(.dark)
        .onAppear { DispatchQueue.main.async { floatWindows(onTop); enforceOneTitle() } }
    }
}

// made after launch: a status item needs a running NSApplication
let UMBRELLA = Umbrella()

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { _ = UMBRELLA; watchOneTitle(); AppLog.write("started (pid \(ProcessInfo.processInfo.processIdentifier))"); Updater.checkAtStart() }   // asks to update at start (kit mac-updater)
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    // the star's open of a running app is a reopen: the window comes back (made again by the WindowGroup if closed)
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, let w = s.windows.first(where: { $0.isMiniaturized }) { w.deminiaturize(nil); return false }
        return true
    }
    func applicationWillTerminate(_ n: Notification) { AppLog.write("quit"); MidiHost.shared.shutdown() }
}

struct AbletonLiveActions: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        WindowGroup(APP_NAME) { SettingsView(u: UMBRELLA) }
            .windowResizability(.contentMinSize).defaultSize(width: 820, height: 820)
    }
}

/// --shot <png> <tab> [w] [h]: the window drawn off screen into a PNG for the website, never shown, no module started
/// (MANTRA_MANIFEST screenshots-without-his-screen). Tabs: mackie, keys (the module ids).
let SHOT = CommandLine.arguments.contains("--shot")

@main enum Main {
    static func main() {
        let a = CommandLine.arguments
        if a.contains("--print-bar-colour") { print(Umbrella.drawnColour()); exit(0) }   // tests/bar_colour_test.py
        guard let i = a.firstIndex(of: "--shot"), i + 2 < a.count else { AbletonLiveActions.main(); return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let was = UMBRELLA.tab
        UMBRELLA.tab = a[i + 2]
        let w = i + 3 < a.count ? Double(a[i + 3]) ?? 820 : 820, h = i + 4 < a.count ? Double(a[i + 4]) ?? 640 : 640
        let v = NSHostingView(rootView: SettingsView(u: UMBRELLA))
        v.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        var ok = false
        if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[i + 1]))) != nil
        }
        UMBRELLA.tab = was
        exit(ok ? 0 : 1)
    }
}
