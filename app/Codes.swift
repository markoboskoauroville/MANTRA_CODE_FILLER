// Codes.swift: finding a verification code in a message's text.
//
// A code is 4 to 8 digits (also 3+3 written "123 456" or "123-456") near a word that names it (code, kod, kôd, OTP,
// verification, security, passcode, Sicherheitscode, PIN, TAN ...), or 6 digits standing alone in a short message
// from an SMS / mail / messenger app. Parts of dates, times, amounts and phone numbers are not codes.
// Nothing here is ever written to disk or printed: codes live only in memory (README, Privacy).
import Foundation

struct Code: Equatable {
    var value: String          // the digits
    var sender: String         // "Amazon", "Google", the app's name
    var source: String         // "SMS" or the notification's package
    var date: Date             // when the phone got it
    var age: TimeInterval { Date().timeIntervalSince(date) }
    var masked: String { mask(value) }
}

func mask(_ s: String) -> String { String(s.map { $0.isNumber ? "#" : $0 }) }

enum CodeFinder {
    /// words that name a code, folded (no accents, lower case)
    static let keywords = ["code", "kod", "codigo", "codice", "otp", "verification", "verify", "verifizierung",
                           "security", "sicherheit", "passcode", "password", "lozinka", "sifra", "pin", "tan",
                           "one-time", "one time", "einmal", "bestatigung", "confirmation", "authentication",
                           "login", "sign-in", "sign in", "anmelde", "2fa", "token"]
    static let window = 48       // characters before or after the digits where a keyword counts as near

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// the code in this text, or nil; `standalone` lets 6 digits alone count (SMS and messaging apps)
    static func find(in text: String, standalone: Bool) -> String? {
        let t = fold(text)
        let chars = Array(t)
        var best: (code: String, score: Int)?
        guard let rx = try? NSRegularExpression(pattern: "(?<![0-9])([0-9]{3})[ -]([0-9]{3})(?![0-9])|(?<![0-9])([0-9]{4,8})(?![0-9])") else { return nil }
        let ns = t as NSString
        for m in rx.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let r = m.range
            guard let sr = Range(r, in: t) else { continue }
            let start = t.distance(from: t.startIndex, to: sr.lowerBound)
            let end = t.distance(from: t.startIndex, to: sr.upperBound)
            let split = m.range(at: 1).location != NSNotFound
            let digits = split ? ns.substring(with: m.range(at: 1)) + ns.substring(with: m.range(at: 2)) : ns.substring(with: m.range(at: 3))
            if !plausible(chars, start, end, split) { continue }
            let near = keywordDistance(t, start, end)
            var score = -1
            if let d = near { score = 1000 - d + (digits.count == 6 ? 50 : 0) }
            else if standalone && digits.count == 6 && !split && chars.count <= 260 { score = 100 }
            if score >= 0, score > (best?.score ?? -1) { best = (digits, score) }
        }
        return best?.code
    }

    /// not part of a date (31.10.2026), a time (12:30), an amount (1.234,56 / €1234), a phone number (+385 97 ...)
    static func plausible(_ c: [Character], _ s: Int, _ e: Int, _ split: Bool) -> Bool {
        func at(_ i: Int) -> Character? { i >= 0 && i < c.count ? c[i] : nil }
        let joiners: Set<Character> = [".", ":", "/", ","]
        if let p = at(s - 1), joiners.contains(p), let q = at(s - 2), q.isNumber { return false }
        if let n = at(e), joiners.contains(n), let q = at(e + 1), q.isNumber { return false }
        if let p = at(s - 1), "+€$£".contains(p) { return false }
        if let n = at(e), n == "€" || n == "%" { return false }
        // a run of digit groups (a phone number, an IBAN): the digits next to more digits across one space or dash
        if !split {
            if let p = at(s - 1), p == " " || p == "-", let q = at(s - 2), q.isNumber { return false }
            if let n = at(e), n == " " || n == "-", let q = at(e + 1), q.isNumber { return false }
        }
        let digits = c[s..<e].filter { $0.isNumber }
        if digits.count == 4, let y = Int(String(digits)), (1990...2099).contains(y) {
            // a year is not a code unless the words say so right before it ("code 2024")
            let before = String(c[max(0, s - 12)..<s])
            if !before.contains("code") && !before.contains("kod") { return false }
        }
        return true
    }

    static func keywordDistance(_ t: String, _ s: Int, _ e: Int) -> Int? {
        var best: Int?
        for k in keywords {
            var from = t.startIndex
            while let r = t.range(of: k, range: from..<t.endIndex) {
                let ks = t.distance(from: t.startIndex, to: r.lowerBound), ke = t.distance(from: t.startIndex, to: r.upperBound)
                // whole words only for the short ones (pin, tan, otp, kod, code), so "spinning" or "tangent" do not count
                if k.count <= 4 {
                    let before = ks > 0 ? t[t.index(t.startIndex, offsetBy: ks - 1)] : " "
                    let after = ke < t.count ? t[t.index(t.startIndex, offsetBy: ke)] : " "
                    if before.isLetter || (after.isLetter && !(k == "code" || k == "kod")) { from = r.upperBound; continue }
                }
                let d = ke <= s ? s - ke : (ks >= e ? ks - e : 0)
                if d <= window { best = min(best ?? d, d) }
                from = r.upperBound
            }
        }
        return best
    }

    /// --test-parse: the finder on made-up messages (fake codes), each with what it must give
    static func selfTest() -> Bool {
        let cases: [(String, Bool, String?)] = [
            ("Amazon: 482913 is your sign-in code. For your security, don't share it.", true, "482913"),
            ("G-551204 is your Google verification code. Don't share your code with anyone.", true, "551204"),
            ("Vaš kôd za prijavu je 7731. Vrijedi 5 minuta.", true, "7731"),
            ("Ihr Sicherheitscode lautet 90817265", true, "90817265"),
            ("Your OTP:123456 valid till 12:30 on 31.10.2026", true, "123456"),
            ("Your verification code is 123 456", true, "123456"),
            ("Your order 2026 will arrive 31.10.2026 at 12:30", true, nil),
            ("Call us at +385 91 234 5678 for help", true, nil),
            ("You paid 1234,56 € at the shop", true, nil),
            ("Meeting moved to room 482913", false, nil),
            ("482913", true, "482913"),
            ("Use code 2025 at checkout", true, "2025"),
        ]
        var ok = true
        for (i, c) in cases.enumerated() {
            let got = find(in: c.0, standalone: c.1)
            let pass = got == c.2
            ok = ok && pass
            print("\(pass ? "ok  " : "FAIL") case \(i + 1): \(got.map(mask) ?? "none") (want \(c.2.map(mask) ?? "none"))")
        }
        return ok
    }
}
