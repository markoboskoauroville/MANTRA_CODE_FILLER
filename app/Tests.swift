// Tests.swift: the command-line tests. They never write the app's settings, and never print a code: digits are masked.
//   --test-parse          the code finder on made-up messages
//   --test-latest         the newest code on the phone it would use (sender, time, age, masked code); nothing filled
//   --test-fill-textedit  a fake code into a hidden TextEdit document through the same Accessibility write, read back
//   --shot <png> [w] [h]  the window drawn off screen
import AppKit
import SwiftUI
import ApplicationServices

enum Tests {
    static func latest() -> Bool {
        guard let adb = Phone.adb else { print("adb: not found in \(Phone.adbPaths.joined(separator: ", "))"); return false }
        print("adb: \(adb)")
        guard let d = Phone.find() else { print("phone: no Nothing Phone (model \(Phone.model)) among the adb devices"); return false }
        print("phone: \(d.serial) (\(d.wireless ? "wireless" : "USB"))")
        let t0 = Date()
        // a day back for the test, so there is something to show; the app itself looks back 10 minutes
        guard let msgs = Phone.read(d, since: Date().addingTimeInterval(-86400)) else { print("phone: the adb read failed"); return false }
        let sms = msgs.filter { $0.source == "SMS" }.count
        print(String(format: "read in %.2f s: %d SMS of the last day, %d notifications", Date().timeIntervalSince(t0), sms, msgs.count - sms))
        let codes = Phone.codes(msgs)
        guard let c = codes.first else { print("no code in them"); return true }
        func line(_ c: Code) -> String {
            let age = c.age < 60 ? "\(Int(c.age)) s" : (c.age < 3600 ? "\(Int(c.age / 60)) min" : String(format: "%.1f h", c.age / 3600))
            return "\(c.sender) · \(c.source) · \(Engine.hms.string(from: c.date)) · age \(age) · code \(c.masked)"
        }
        print("newest: " + line(c))
        print(c.age < MAX_AGE ? "it would be used (under 10 minutes)" : "it would NOT be used: older than 10 minutes")
        for o in codes.dropFirst().prefix(4) { print("  older: " + line(o)) }
        return true
    }

    // ---------------------------------------------------------------- TextEdit
    static func attr(_ e: AXUIElement, _ n: String) -> AnyObject? { Fill.attr(e, n) }
    static func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    static func find(_ e: AXUIElement, _ depth: Int = 0, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
        if match(e) { return e }
        if depth > 12 { return nil }
        for k in kids(e) { if let f = find(k, depth + 1, match) { return f } }
        return nil
    }

    static func fillTextEdit() -> Bool {
        guard AXIsProcessTrusted() else { print("Accessibility: not allowed for this process"); return false }
        let bundle = "com.apple.TextEdit"
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
        let front = NSWorkspace.shared.frontmostApplication
        let name = "code-filler-test-\(getpid()).txt"
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        try? Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let te = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { print("no TextEdit"); return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.hides = !wasRunning      // a TextEdit he has open is not hidden on him; the document opens behind his app
        cfg.addsToRecentItems = false
        var app: NSRunningApplication?
        let sem = DispatchSemaphore(value: 0)
        NSWorkspace.shared.open([file], withApplicationAt: te, configuration: cfg) { a, _ in app = a; sem.signal() }
        while sem.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        guard let pid = app?.processIdentifier else { print("TextEdit did not open"); return false }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 2)
        // the document's window, then its text area
        var win: AXUIElement?
        let end = Date().addingTimeInterval(8)
        while win == nil && Date() < end {
            let wins = (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            win = wins.first { w in
                ((attr(w, kAXTitleAttribute) as? String) ?? "").contains("code-filler-test") ||
                ((attr(w, kAXDocumentAttribute) as? String) ?? "").contains(name)
            }
            if win == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        }
        var ok = false
        if let w = win, let area = find(w, 0, { (attr($0, kAXRoleAttribute) as? String) == "AXTextArea" }) {
            let fake = String((0..<6).map { _ in "0123456789".randomElement()! })
            print("TextEdit: the test document's text area found (\(cfg.hides ? "TextEdit hidden" : "behind the front app"))")
            print("text box: \(Fill.isTextBox(area) ? "yes" : "no"), secure: \(Fill.isSecure(area) ? "yes" : "no")")
            ok = Fill.write(fake, into: area)
            let back = (attr(area, kAXValueAttribute) as? String) ?? ""
            print("wrote \(mask(fake)), read back \(mask(back)): \(ok && back == fake ? "the same" : "NOT the same")")
            ok = ok && back == fake
            // empty again, so the close has nothing to save
            AXUIElementSetAttributeValue(area, kAXValueAttribute as CFString, "" as CFString)
            if let close = attr(w, kAXCloseButtonAttribute) { AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString) }
        } else {
            print("TextEdit: the test document's window or text area was not found")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if !wasRunning { app?.terminate() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        if !wasRunning && app?.isTerminated == false { app?.forceTerminate() }
        let stillFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == front?.processIdentifier
        print("focus: \(stillFront ? "unchanged (\(front?.localizedName ?? "?") still in front)" : "CHANGED to \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")")
        print("TextEdit: \(wasRunning ? "was running, left running, the test document closed" : "quit again")")
        return ok && stillFront
    }

    // ---------------------------------------------------------------- the window, off screen
    static func shot(_ path: String, _ w: Double, _ h: Double) -> Bool {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        Permissions.forceMissing = ProcessInfo.processInfo.environment["MCF_SHOT_MISSING"] == "1"
        let e = Engine()
        e.device = Phone.Device(serial: "0000000000000000", wireless: false)
        e.lastCheck = Date()
        e.last = Code(value: "000000", sender: "Amazon", source: "SMS", date: Date().addingTimeInterval(-95))
        e.activity = ["\(Engine.hms.string(from: Date())) code from Amazon filled into Firefox",
                      "\(Engine.hms.string(from: Date().addingTimeInterval(-600))) code from Google on the clipboard (the focus in Firefox is not a text box)"]
        let v = NSHostingView(rootView: Root(e: e))
        v.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}
