// Phone.swift: reading the Nothing phone over adb, the SMS inbox and the notifications, in one shell call.
//
// Proven 31.10.2026 on the Nothing Phone (A142): `content query --uri content://sms/inbox` gives address, epoch-ms date
// and body; `dumpsys notification --noredact` gives every notification with its android.title / text / bigText.
// The phone is found by its model (A142), not by its serial, so a reconnect or wireless adb still finds it; the Pixel 7
// is never asked (it is not his SIM phone). Nothing read here is written anywhere: it lives in memory for one poll.
import Foundation

enum Phone {
    static let model = "A142"
    static let adbPaths = [NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb", "/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
    static var adb: String? { adbPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    struct Device { var serial: String; var wireless: Bool }

    /// runs a program with a deadline; never more than `timeout` seconds
    static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 8) -> (out: String, ok: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        var data = Data()
        let lock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            lock.lock(); data.append(d); lock.unlock()
        }
        do { try p.run() } catch { return ("", false) }
        let end = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); Thread.sleep(forTimeInterval: 0.2) }
        pipe.fileHandleForReading.readabilityHandler = nil
        let rest = pipe.fileHandleForReading.readDataToEndOfFile()
        lock.lock(); data.append(rest); lock.unlock()
        return (String(decoding: data, as: UTF8.self), !p.isRunning && p.terminationStatus == 0)
    }

    /// the Nothing phone among the adb devices: USB first, then wireless
    static func find() -> Device? {
        guard let adb else { return nil }
        let out = run(adb, ["devices", "-l"], timeout: 6).out
        var found: [Device] = []
        for line in out.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 2, f[1] == "device", line.contains("model:\(model)") else { continue }
            let s = String(f[0])
            found.append(Device(serial: s, wireless: s.contains(":") || s.contains("._adb-tls")))
        }
        return found.first { !$0.wireless } ?? found.first
    }

    struct Message { var sender: String; var date: Date; var text: String; var source: String; var standalone: Bool }

    /// packages whose notifications may carry a code without naming it (SMS, mail, messengers)
    static let messaging = ["quik", "messaging", "mms", "sms", "android.gm", "email", "mail", "outlook", "whatsapp",
                            "telegram", "signal", "viber", "nothing.messages", "proton"]

    /// one poll: the SMS since `since` and the notifications, from one adb shell call
    static func read(_ d: Device, since: Date) -> [Message]? {
        guard let adb else { return nil }
        let ms = Int64(since.timeIntervalSince1970 * 1000)
        let grep = "'^    NotificationRecord\\(|^      mUpdateTimeMs=|^      mCreationTimeMs=|android\\.(title|text|bigText)=|^  [A-Za-z]'"
        let cmd = "content query --uri content://sms/inbox --projection address:date:body --where 'date>\(ms)' --sort 'date DESC'; "
            + "echo @@NOTIFICATIONS@@; dumpsys notification --noredact | grep -E \(grep)"
        let r = run(adb, ["-s", d.serial, "shell", cmd], timeout: 10)
        guard r.out.contains("@@NOTIFICATIONS@@") else { return nil }
        let parts = r.out.components(separatedBy: "@@NOTIFICATIONS@@")
        return parseSMS(parts[0]) + parseNotifications(parts.count > 1 ? parts[1] : "")
    }

    /// "Row: 0 address=Amazon, date=1793429658000, body=Amazon: ... " (a body may run over several lines)
    static func parseSMS(_ s: String) -> [Message] {
        var rows: [String] = []
        for line in s.components(separatedBy: "\n") {
            if line.hasPrefix("Row: ") { rows.append(line) } else if !rows.isEmpty { rows[rows.count - 1] += "\n" + line }
        }
        guard let rx = try? NSRegularExpression(pattern: "^Row: \\d+ address=(.*?), date=(\\d+), body=(.*)$", options: [.dotMatchesLineSeparators]) else { return [] }
        return rows.compactMap { row in
            let ns = row as NSString
            guard let m = rx.firstMatch(in: row, range: NSRange(location: 0, length: ns.length)),
                  let ms = Double(ns.substring(with: m.range(at: 2))) else { return nil }
            return Message(sender: ns.substring(with: m.range(at: 1)), date: Date(timeIntervalSince1970: ms / 1000),
                           text: ns.substring(with: m.range(at: 3)), source: "SMS", standalone: true)
        }
    }

    /// the filtered `dumpsys notification` lines: a record's pkg, its title / text / bigText and its update time
    static func parseNotifications(_ s: String) -> [Message] {
        var out: [Message] = []
        var pkg = "", title = "", texts: [String] = [], date: Date?
        var inList = false
        func flush() {
            if !pkg.isEmpty, let d = date, !pkg.hasPrefix("com.mantra"), !texts.isEmpty || !title.isEmpty {
                let std = messaging.contains { pkg.contains($0) }
                out.append(Message(sender: title.isEmpty ? pkg : title, date: d, text: ([title] + texts).joined(separator: "\n"),
                                   source: pkg, standalone: std))
            }
            pkg = ""; title = ""; texts = []; date = nil
        }
        for line in s.components(separatedBy: "\n") {
            if line.hasPrefix("  ") && !line.hasPrefix("   ") {
                // a section of the dump: only the "Notification List" holds the live notifications
                flush()
                inList = line.contains("Notification List")
                continue
            }
            guard inList else { continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("NotificationRecord(") {
                flush()
                if let r = t.range(of: "pkg=") { pkg = String(t[r.upperBound...].prefix { $0 != " " }) }
            } else if t.hasPrefix("mUpdateTimeMs=") || (t.hasPrefix("mCreationTimeMs=") && date == nil) {
                let v = t.split(separator: "=").last.flatMap { Double($0) } ?? 0
                if v > 0 { date = Date(timeIntervalSince1970: v / 1000) }
            } else if let eq = t.range(of: "="), t.hasPrefix("android.") {
                let key = String(t[..<eq.lowerBound])
                var val = String(t[eq.upperBound...])
                // "String (Amazon)", "SpannableString (…)": the words inside the brackets
                if let open = val.firstIndex(of: "(") { val = String(val[val.index(after: open)...]) }
                if val.hasSuffix(")") { val.removeLast() }
                if val == "null" { continue }
                if key == "android.title" { title = val } else { texts.append(val) }
            }
        }
        flush()
        return out
    }

    /// newest first; an SMS and the notification of the same SMS: the SMS first (its date is the real arrival)
    static func rank(_ c: Code) -> Double { c.date.timeIntervalSince1970 + (c.source == "SMS" ? 2 : 0) }

    /// the codes in these messages, newest first
    static func codes(_ msgs: [Message]) -> [Code] {
        msgs.compactMap { m in
            CodeFinder.find(in: m.text, standalone: m.standalone).map {
                Code(value: $0, sender: m.sender, source: m.source, date: m.date)
            }
        }.sorted { rank($0) > rank($1) }
    }
}
