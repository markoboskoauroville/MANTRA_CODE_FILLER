// Fill.swift: the code into the text box that has focus on the Mac, through Accessibility; else the clipboard.
//
// Never keystrokes (System Events keystrokes land in iTerm2: memory no-keystrokes-use-ax). The focused element is
// written with AXSelectedText (typed at the caret, as a paste would), then AXValue, and read back; only a read-back
// that holds the code counts as filled. Nothing is ever pressed: no Submit, no Enter.
import AppKit
import ApplicationServices

enum Fill {
    enum Result { case filled(String), clipboard(String) }   // the app's name it went into / why the clipboard

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    /// the element with keyboard focus in the frontmost app
    static func focused() -> (AXUIElement, String)? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.5)
        // Chrome and Electron build their web tree for Accessibility only when asked (harmless for the others)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 1.5)
        for attempt in 0..<3 {
            if let e = attr(sys, kAXFocusedUIElementAttribute) ?? attr(app, kAXFocusedUIElementAttribute) {
                return ((e as! AXUIElement), front.localizedName ?? "the app")
            }
            // Firefox builds its tree at the first question: ask again a moment later
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.25) }
        }
        return nil
    }

    static func isTextBox(_ e: AXUIElement) -> Bool {
        let role = attr(e, kAXRoleAttribute) as? String ?? ""
        if textRoles.contains(role) { return true }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue,
           attr(e, kAXValueAttribute) is String { return true }
        return false
    }

    static func isSecure(_ e: AXUIElement) -> Bool { (attr(e, kAXSubroleAttribute) as? String) == "AXSecureTextField" }

    /// writes the code into this element and reads it back; true only when the box now holds it
    static func write(_ code: String, into e: AXUIElement) -> Bool {
        let before = attr(e, kAXValueAttribute) as? String ?? ""
        if AXUIElementSetAttributeValue(e, kAXSelectedTextAttribute as CFString, code as CFString) == .success {
            Thread.sleep(forTimeInterval: 0.15)
            if (attr(e, kAXValueAttribute) as? String ?? "").contains(code) { return true }
        }
        if AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, code as CFString) == .success {
            Thread.sleep(forTimeInterval: 0.15)
            if (attr(e, kAXValueAttribute) as? String ?? "").contains(code) { return true }
        }
        // a box that took only part of it (a split box of one digit): put back what was there
        if (attr(e, kAXValueAttribute) as? String ?? "") != before {
            AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, before as CFString)
        }
        return false
    }

    /// the whole way: the focused box, else the clipboard. Called off the main thread.
    static func fill(_ c: Code) -> Result {
        guard AXIsProcessTrusted() else { Clip.put(c.value); return .clipboard("Accessibility is not allowed yet") }
        guard let (e, app) = focused() else { Clip.put(c.value); return .clipboard("no text box has focus") }
        guard isTextBox(e), !isSecure(e) else { Clip.put(c.value); return .clipboard("the focus in \(app) is not a text box") }
        if write(c.value, into: e) {
            // also on the clipboard, in case the page did not notice the typed digits (put back after 2 min)
            Clip.put(c.value)
            return .filled(app)
        }
        Clip.put(c.value)
        return .clipboard("\(app) did not take it")
    }
}

/// the clipboard, put back as it was two minutes later if nothing else was copied meanwhile
enum Clip {
    static var restoreWork: DispatchWorkItem?
    static var saved: String?
    static func put(_ s: String) {
        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            if restoreWork == nil { saved = pb.string(forType: .string) }
            restoreWork?.cancel()
            pb.clearContents()
            pb.setString(s, forType: .string)
            let count = pb.changeCount
            let w = DispatchWorkItem {
                if pb.changeCount == count {
                    pb.clearContents()
                    if let old = saved { pb.setString(old, forType: .string) }
                }
                saved = nil; restoreWork = nil
            }
            restoreWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: w)
        }
    }
}

/// a small bubble at the top right of the MacBook's own screen; never takes the focus, never the BenQ
enum Bubble {
    static var panel: NSPanel?
    static var hide: DispatchWorkItem?

    static var macbookScreen: NSScreen? {
        NSScreen.screens.first { s in
            let id = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return CGDisplayIsBuiltin(id) != 0
        } ?? NSScreen.main
    }

    static func show(_ text: String, good: Bool) {
        DispatchQueue.main.async {
            panel?.orderOut(nil)
            let label = NSTextField(labelWithString: text)
            label.font = .monospacedSystemFont(ofSize: 13, weight: .bold)
            label.textColor = good ? NSColor(red: 0.2, green: 0.82, blue: 0.48, alpha: 1) : NSColor(red: 0.91, green: 0.64, blue: 0.24, alpha: 1)
            label.sizeToFit()
            let w = label.frame.width + 32, h: CGFloat = 40
            guard let scr = macbookScreen else { return }
            let f = scr.visibleFrame
            let p = NSPanel(contentRect: NSRect(x: f.maxX - w - 16, y: f.maxY - h - 12, width: w, height: h),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let bg = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
            bg.wantsLayer = true
            bg.layer?.backgroundColor = NSColor(red: 0.12, green: 0.12, blue: 0.125, alpha: 0.96).cgColor
            bg.layer?.cornerRadius = 10
            label.frame.origin = NSPoint(x: 16, y: (h - label.frame.height) / 2)
            bg.addSubview(label)
            p.contentView = bg
            p.orderFrontRegardless()
            panel = p
            hide?.cancel()
            let work = DispatchWorkItem { p.orderOut(nil); if panel === p { panel = nil } }
            hide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: work)
        }
    }
}
