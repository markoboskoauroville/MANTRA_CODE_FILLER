// Code Filler (Mantra): the security codes from Marko's Nothing phone, filled where the Mac's focus is.
//
// Marko, 31.10.2026: "Create application which is going to fill up security codes everywhere. So through screen copy
// you need to open my SMS in my phone, Android phone, noting phone and then paste the verification security code".
// So: the phone's SMS inbox and notifications over adb every 3 s, a new code into the focused text box through
// Accessibility, or the clipboard and a bubble "⌘V". Nothing is ever submitted. The window is a non-activating panel,
// so a click on FILL LAST CODE leaves the focus in his browser.
import SwiftUI
import AppKit
import Carbon.HIToolbox

let VERSION = 3
let NAME = "Code Filler (Mantra)"
let BUNDLE = "community.auroville.mantracodefiller"
let REPO = URL(string: "https://github.com/markoboskoauroville/MANTRA_CODE_FILLER")!

enum Ink {
    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    static let ground = hex(0x1F1F20)
    static let panel = hex(0x2A2A2B)
    static let text = hex(0xECECEC)
    static let dim = hex(0x9A9A9E)
    static let green = hex(0x33D17A)      // CAMERA: on, working
    static let grey = hex(0x7A8087)       // off, at rest
    static let amber = hex(0xE8A33D)      // warning
}

enum Permissions {
    static let needed = ["Accessibility"]
    static var forceMissing = false     // --shot with MCF_SHOT_MISSING=1: the row as he sees it before allowing
    static var missing: [String] { needed.filter { _ in forceMissing || !AXIsProcessTrusted() } }
    static func openMissing() {
        guard let p = missing.first else { return }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + p)!)
    }
}

extension View {
    func axButton(_ label: String, id: String, value: String? = nil, _ action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .accessibilityValue(value ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

// ---------------------------------------------------------------- the window
struct Root: View {
    @ObservedObject var e: Engine
    @State private var missing = Permissions.missing
    @State private var now = Date()
    let margin: CGFloat = 14

    var body: some View {
        GeometryReader { g in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    TopRow(missing: missing)
                    Card(title: "THE PHONE") {
                        HStack(spacing: 8) {
                            Circle().fill(e.device == nil ? Ink.amber : Ink.green).frame(width: 9, height: 9)
                            Text(e.phoneLine).foregroundStyle(e.device == nil ? Ink.amber : Ink.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(e.lastCheck.map { "looked at \(Engine.hms.string(from: $0)), every 3 s: the SMS inbox and the notifications" } ?? "looking…")
                            .foregroundStyle(Ink.dim).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    }
                    Card(title: "THE LAST CODE") {
                        if let c = e.last, c.age < MAX_AGE {
                            Text("\(c.sender) · \(c.source == "SMS" ? "SMS" : "notification") · \(Engine.hms.string(from: c.date)) · \(ago(c.age))")
                                .foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                            Text(String(repeating: "•", count: c.value.count)).foregroundStyle(Ink.green)
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                        } else {
                            Text("no code in the last 10 minutes").foregroundStyle(Ink.dim)
                        }
                    }
                    HStack(spacing: 18) {
                        Text("FILL LAST CODE").foregroundStyle(e.working ? Ink.green : Ink.grey)
                            .contentShape(Rectangle()).onTapGesture { e.fillLast() }
                            .axButton("Fill last code", id: "fill") { e.fillLast() }
                            .help("The newest code of the last 10 minutes into the text box that has the focus (also ⌃⌥⌘V)")
                        Text("AUTO FILL").foregroundStyle(e.autoFill ? Ink.green : Ink.grey)
                            .contentShape(Rectangle()).onTapGesture { e.autoFill.toggle() }
                            .axButton("Auto fill", id: "autofill", value: e.autoFill ? "on" : "off") { e.autoFill.toggle() }
                            .help("Green: a new code goes in by itself")
                        Spacer()
                    }
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    Text("Click into the code box on any page. A new code from the phone goes in by itself; ⌃⌥⌘V or FILL LAST CODE puts the last one in again. Where it cannot go in, it is on the clipboard: ⌘V. Nothing is pressed for you: Submit is yours.")
                        .foregroundStyle(Ink.dim).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    Card(title: "WHAT HAPPENED") {
                        if e.activity.isEmpty { Text("nothing yet").foregroundStyle(Ink.dim) }
                        ForEach(Array(e.activity.prefix(12).enumerated()), id: \.offset) { _, l in
                            Text(l).foregroundStyle(Ink.text).font(.system(size: 11, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack {
                        Text("v\(VERSION)").foregroundStyle(Ink.grey).font(.system(size: 11, weight: .bold, design: .monospaced))
                            .contentShape(Rectangle()).onTapGesture { NSWorkspace.shared.open(REPO) }
                            .axButton("Version \(VERSION)", id: "version") { NSWorkspace.shared.open(REPO) }
                        Text("codes are never written anywhere").foregroundStyle(Ink.dim).font(.system(size: 11))
                        Spacer()
                    }
                }
                .frame(width: max(0, g.size.width - 2 * margin), alignment: .leading)
                .padding(.horizontal, margin).padding(.bottom, margin)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Ink.ground)
        .frame(minWidth: 520, idealWidth: 540, maxWidth: .infinity, minHeight: 420, idealHeight: 500, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { t in
            now = t
            let m = Permissions.missing
            if m != missing { missing = m }
        }
    }

    func ago(_ s: TimeInterval) -> String { s < 60 ? "\(max(0, Int(s))) s ago" : "\(Int(s / 60)) min ago" }
}

struct Card<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Ink.grey)
            content
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Ink.panel))
    }
}

/// ON OFF · the name · TOP PERMISSIONS ✕ (MANTRA_MANIFEST swift-apps.md, 31.10.2026)
struct TopRow: View {
    let missing: [String]
    @AppStorage("onTop") private var onTop = false
    var body: some View {
        ZStack {
            (Text("Mantra Code").fontWeight(.bold) + Text(" Filler").fontWeight(.regular))
                .font(.system(size: 15)).foregroundStyle(Ink.text)
            HStack(spacing: 10) {
                Spacer().frame(width: 64)
                Text("ON").foregroundStyle(Ink.green)
                Text("OFF").foregroundStyle(Ink.grey)
                    .contentShape(Rectangle()).onTapGesture { NSApp.terminate(nil) }
                    .axButton("Off", id: "off") { DispatchQueue.main.async { NSApp.terminate(nil) } }
                Spacer()
                Text("TOP").foregroundStyle(onTop ? Ink.green : Ink.grey)
                    .contentShape(Rectangle()).onTapGesture { onTop.toggle(); TopRow.float(onTop) }
                    .axButton("Top", id: "top", value: onTop ? "on" : "off") { onTop.toggle(); TopRow.float(onTop) }
                    .help("Always on top: green, the window stays above every other window")
                if !missing.isEmpty {
                    Text("PERMISSIONS").foregroundStyle(Ink.amber)
                        .contentShape(Rectangle()).onTapGesture { Permissions.openMissing() }
                        .axButton("Permissions", id: "permissions") { Permissions.openMissing() }
                        .help("Accessibility is not allowed yet (it writes the code into the text box): a click opens its page")
                }
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.grey)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
                    .onTapGesture { AppDelegate.shared?.window.orderOut(nil) }
                    .axButton("Close window", id: "close") { AppDelegate.shared?.window.orderOut(nil) }
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
        }
        .frame(height: 30)
    }
    static func float(_ on: Bool) { AppDelegate.shared?.window.level = on ? .floating : .normal }
}

// ---------------------------------------------------------------- the app
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate?
    var window: NSPanel!
    var item: NSStatusItem!
    var hotKey: EventHotKeyRef?
    let e = Engine.shared

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        NSApp.appearance = NSAppearance(named: .darkAqua)
        mainMenu()
        buildWindow()
        statusItem()
        registerHotKey()
        e.start()
        // a build asks the running copy to go (MANTRA_MANIFEST swift-apps.md, the panel's way)
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name(BUNDLE + ".quit"), object: nil, queue: .main) { _ in
            NSApp.terminate(nil)
        }
        let atLogin = CommandLine.arguments.contains("--login")
        // at login nothing is asked and no window comes (swift-apps.md): the amber PERMISSIONS waits in the window
        if !atLogin {
            if !AXIsProcessTrusted() {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
            show()
        }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    /// shown without taking the focus: his browser keeps the text box
    func show() { window.orderFrontRegardless() }

    func buildWindow() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.title = NAME
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isFloatingPanel = false
        window.level = UserDefaults.standard.bool(forKey: "onTop") ? .floating : .normal
        window.backgroundColor = NSColor(red: 0.12, green: 0.12, blue: 0.125, alpha: 1)
        window.contentView = NSHostingView(rootView: Root(e: e))
        window.minSize = NSSize(width: 520, height: 420)
        window.setFrameAutosaveName("CodeFiller")
        if !window.setFrameUsingName("CodeFiller"), let s = Bubble.macbookScreen {
            // the first time: on the MacBook's own screen, top right
            let f = s.visibleFrame
            window.setFrameOrigin(NSPoint(x: f.maxX - 560, y: f.maxY - 540))
        }
    }

    func statusItem() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = HoverCard.pipedIcon(NSImage(systemSymbolName: "number.square", accessibilityDescription: "Code Filler (Mantra)"))
        item.button?.imagePosition = .imageLeading
        item.button?.attributedTitle = HoverCard.rightPipe()
        HoverCard.attach(to: item) { [weak self] in
            let on = self?.e.autoFill ?? false
            return HoverCard.Content(name: "Code Filler (Mantra)", what: "Types the verification code into the page for you",
                state: on ? "AUTO FILL" : "MANUAL", stateColor: on ? .systemGreen : .systemOrange,
                lines: ["Auto fill new codes: " + (on ? "on" : "off"), "Fill last code: Ctrl-Opt-Cmd-V"])
        }
        let m = NSMenu()
        m.delegate = self
        item.menu = m
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let fill = NSMenuItem(title: "Fill last code", action: #selector(fillLast), keyEquivalent: "v")
        fill.keyEquivalentModifierMask = [.control, .option, .command]
        fill.target = self
        m.addItem(fill)
        let auto = NSMenuItem(title: "Auto fill new codes", action: #selector(toggleAuto), keyEquivalent: "")
        auto.state = e.autoFill ? .on : .off
        auto.target = self
        m.addItem(auto)
        m.addItem(.separator())
        m.addItem(withTitle: e.phoneLine, action: nil, keyEquivalent: "").isEnabled = false
        if let c = e.last, c.age < MAX_AGE {
            m.addItem(withTitle: "Last code: \(c.sender), \(Engine.hms.string(from: c.date))", action: nil, keyEquivalent: "").isEnabled = false
        } else {
            m.addItem(withTitle: "No code in the last 10 minutes", action: nil, keyEquivalent: "").isEnabled = false
        }
        if !AXIsProcessTrusted() {
            let p = NSMenuItem(title: "Permissions: allow Accessibility…", action: #selector(perms), keyEquivalent: "")
            p.target = self
            m.addItem(p)
        }
        m.addItem(.separator())
        let w = NSMenuItem(title: "Show the window", action: #selector(showWindow), keyEquivalent: "")
        w.target = self
        m.addItem(w)
        let off = NSMenuItem(title: "Off", action: #selector(off), keyEquivalent: "")
        off.target = self
        m.addItem(off)
    }
    @objc func fillLast() { e.fillLast() }
    @objc func toggleAuto() { e.autoFill.toggle() }
    @objc func perms() { Permissions.openMissing() }
    @objc func showWindow() { show() }
    @objc func off() { NSApp.terminate(nil) }

    /// ⌃⌥⌘V: Fill last code, from any app (a Carbon hot key: no permission needed)
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Engine.shared.fillLast() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4D434F44), id: 1)   // 'MCOD'
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | optionKey | controlKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func mainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Off (quit \(NAME))", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }
}

// ---------------------------------------------------------------- the ways in
@main
enum Main {
    static func main() {
        let a = CommandLine.arguments
        if a.contains("--test-parse") { exit(CodeFinder.selfTest() ? 0 : 1) }
        if a.contains("--test-latest") { exit(Tests.latest() ? 0 : 1) }
        if a.contains("--test-fill-textedit") { exit(Tests.fillTextEdit() ? 0 : 1) }
        if let i = a.firstIndex(of: "--shot"), i + 1 < a.count {
            let w = i + 2 < a.count ? Double(a[i + 2]) ?? 460 : 460, h = i + 3 < a.count ? Double(a[i + 3]) ?? 500 : 500
            exit(Tests.shot(a[i + 1], w, h) ? 0 : 1)
        }
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.setActivationPolicy(.regular)
        app.run()
    }
}
