// Engine.swift: the watch. Every 3 s while the app runs: the phone's new SMS and notifications, the codes in them, and
// a new one filled where the Mac's focus is. Only codes newer than the newest one seen at the start, never one seen
// before, never one older than 10 minutes. Codes stay in memory; the log says only who sent one and when.
import AppKit
import Combine

let MAX_AGE: TimeInterval = 600            // a code older than 10 minutes is never used
let POLL: TimeInterval = 3

final class Engine: ObservableObject {
    static let shared = Engine()

    @Published var device: Phone.Device?
    @Published var lastCheck: Date?
    @Published var last: Code?                 // the newest code under 10 minutes, for "Fill last code"
    @Published var activity: [String] = []     // "07:45:13 code from Amazon filled into Firefox", in memory only
    @Published var working = false
    @Published var autoFill: Bool = UserDefaults.standard.object(forKey: "autoFill") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoFill, forKey: "autoFill") }
    }
    @Published var noAdb = false

    private let q = DispatchQueue(label: "community.auroville.mantracodefiller.phone")
    private var seen = Set<String>()           // code values already met in this run (memory only)
    private var newest = Date.distantPast      // the newest message date already looked at
    private var started = false
    private var running = false
    private var polls = 0

    static let hms: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    func start() {
        guard !running else { return }
        running = true
        q.async { self.loop() }
    }

    private func loop() {
        while running {
            poll()
            Thread.sleep(forTimeInterval: POLL)
        }
    }

    /// on the phone queue: one look at the phone
    private func poll() {
        polls += 1
        var d = DispatchQueue.main.sync { device }
        if d == nil || polls % 20 == 0 { d = Phone.find() }
        let missingAdb = Phone.adb == nil
        guard let dev = d else {
            DispatchQueue.main.async { self.device = nil; self.noAdb = missingAdb; self.lastCheck = Date() }
            return
        }
        guard let msgs = Phone.read(dev, since: Date().addingTimeInterval(-MAX_AGE - 60)) else {
            DispatchQueue.main.async { self.device = nil; self.lastCheck = Date() }
            return
        }
        let codes = Phone.codes(msgs)
        let fresh = codes.filter { $0.age < MAX_AGE && $0.age > -120 }
        let maxDate = msgs.map(\.date).max() ?? newest
        var toFill: Code?
        if !started {
            // the first look only learns what is already there: an old code is never filled by itself
            started = true
            seen.formUnion(codes.map(\.value))
        } else {
            let new = fresh.filter { $0.date > newest && !seen.contains($0.value) }
            seen.formUnion(codes.map(\.value))
            if let n = new.first { toFill = n }
        }
        newest = max(newest, maxDate)
        DispatchQueue.main.async {
            self.device = dev; self.lastCheck = Date(); self.noAdb = false
            self.last = fresh.first
        }
        if let c = toFill {
            if DispatchQueue.main.sync(execute: { autoFill }) { fill(c) }
            else { note("new code from \(c.sender) (auto fill is off)") }
        }
    }

    /// on the phone queue
    private func fill(_ c: Code) {
        DispatchQueue.main.async { self.working = true }
        let r = Fill.fill(c)
        let at = Engine.hms.string(from: Date())
        switch r {
        case .filled(let app):
            note("code from \(c.sender) filled into \(app)", at: at)
            Bubble.show("Code from \(c.sender) filled", good: true)
        case .clipboard(let why):
            note("code from \(c.sender) on the clipboard (\(why))", at: at)
            Bubble.show("Code from \(c.sender) on the clipboard — ⌘V", good: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.working = false }
    }

    private func note(_ s: String, at: String = Engine.hms.string(from: Date())) {
        let line = "\(at) \(s)"
        FileHandle.standardError.write((line + "\n").data(using: .utf8)!)   // sender and time only, never the code
        DispatchQueue.main.async {
            self.activity.insert(line, at: 0)
            if self.activity.count > 40 { self.activity.removeLast() }
        }
    }

    /// "Fill last code": a fresh look at the phone, then the newest code under 10 minutes, seen or not
    func fillLast() {
        DispatchQueue.main.async { self.working = true }
        q.async {
            var c: Code?
            if let dev = self.device ?? Phone.find(), let msgs = Phone.read(dev, since: Date().addingTimeInterval(-MAX_AGE - 60)) {
                c = Phone.codes(msgs).first { $0.age < MAX_AGE && $0.age > -120 }
                if let c { self.seen.insert(c.value) }
                DispatchQueue.main.async { self.device = dev; self.last = c; self.lastCheck = Date() }
            } else {
                c = DispatchQueue.main.sync { self.last }.flatMap { $0.age < MAX_AGE ? $0 : nil }
            }
            if let c { self.fill(c) } else {
                let phone = DispatchQueue.main.sync { self.device } == nil
                self.note(phone ? "no phone: the Nothing phone is not connected" : "no code in the last 10 minutes")
                Bubble.show(phone ? "The Nothing phone is not connected" : "No code in the last 10 minutes", good: false)
                DispatchQueue.main.async { self.working = false }
            }
        }
    }

    var phoneLine: String {
        if noAdb { return "adb is not installed (Android platform-tools)" }
        guard let d = device else { return "The Nothing phone (A142) is not connected: plug it in by USB" }
        return "Nothing Phone (A142) · " + (d.wireless ? "wireless" : "USB") + " · " + d.serial
    }
}
