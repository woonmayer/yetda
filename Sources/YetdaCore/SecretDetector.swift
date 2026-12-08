import Foundation

/// Finds credentials in text read off a screenshot, so they can be blacked out
/// before the image leaves the Mac. Patterns cover well-known token formats
/// plus `key = value` assignments; `candidates` returns other long,
/// random-looking strings for a second opinion (the on-device model).
public enum SecretDetector {
    private static let patterns: [NSRegularExpression] = [
        #"sk-(?:ant-|proj-)?[A-Za-z0-9_\-]{20,}"#,                 // OpenAI / Anthropic
        #"gh[pousr]_[A-Za-z0-9]{30,}"#,                             // GitHub tokens
        #"github_pat_[A-Za-z0-9_]{30,}"#,
        #"(?:AKIA|ASIA)[0-9A-Z]{16}"#,                              // AWS access key ID
        #"xox[abprs]-[A-Za-z0-9\-]{10,}"#,                          // Slack
        #"AIza[0-9A-Za-z_\-]{35}"#,                                 // Google API key
        #"(?:sk|rk)_(?:live|test)_[0-9A-Za-z]{16,}"#,               // Stripe secret keys
        #"glpat-[0-9A-Za-z_\-]{20,}"#,                              // GitLab
        #"hf_[A-Za-z0-9]{30,}"#,                                    // Hugging Face
        #"npm_[A-Za-z0-9]{36}"#,                                    // npm
        #"eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#, // JWT
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        // Authorization header. The value runs to the next space, not just
        // over token characters: OCR can misread one (`Inø.dBjf…`), and
        // stopping there would leave the rest of the token showing.
        #"(?i)\bbearer\s+([^\s"']{16,})"#,
        #"(?i)(?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|amqps?|https?|ftp)://[^\s:/@]+:([^\s/@]+)@"#, // URL password
    ].map { try! NSRegularExpression(pattern: $0) }

    // `password: hunter2`, `API_KEY="…"`: only the value is a secret. Names
    // that merely contain "key" (`SESSION_KEY`, but also `primary key: id`)
    // count only when the value looks random.
    private static let name = #"[A-Z0-9_\-]*(?:key|secret|token|pass|pw|auth|credential)[A-Z0-9_\-]*"#
    private static let assignment = try! NSRegularExpression(
        pattern: #"(?i)\b("# + name + #")["']?\s*[:=：]\s*["']?([^\s"',;]{6,})"#
    )
    /// `pwd = 'correct horse battery'`: a quoted value runs to its closing quote.
    private static let quotedAssignment = try! NSRegularExpression(
        pattern: #"(?i)\b("# + name + #")["']?\s*[:=：]\s*(["'])([^"'\n]{3,}?)\2"#
    )
    private static let strongName = try! NSRegularExpression(
        pattern: #"(?i)api[_-]?key|private[_-]?key|access[_-]?key|secret|token|passw(?:or)?d|passphrase|pwd|credential"#
    )
    /// `DB_PASS`, `ADMIN_PW`: short forms count only as a whole segment of the
    /// name, so `BYPASS_CACHE` and `COMPASS_HEADING` aren't labels.
    private static let passSegment = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[_\-])(?:pass|pw)(?:$|[_\-])"#
    )

    /// Password labels in Korean, Japanese and Chinese (simplified and
    /// traditional). Words that merely start with one, like 암호화
    /// (encryption) or 密码学 (cryptography), don't match because a
    /// separator must follow the label.
    private static let cjkPasswordLabel = "비밀번호|비번|암호|패스워드|パスワード|暗証番号|密码|密碼|口令"

    /// Labels and commands that say "the next thing is a password". Their
    /// values are often plain words, so no randomness test; placeholders
    /// (`${VAR}`, `<your-key>`) are still left alone. Every capture group
    /// that matched is the secret.
    private static let passwordContexts: [NSRegularExpression] = [
        // 비밀번호: sunshine, パスワード：hunter2, 密码: hunter22. ASCII values
        // only, so UI text like "비밀번호: 8자 이상" or "암호화 방식" isn't hidden.
        #"(?:\#(cjkPasswordLabel))\s*[:=：]\s*([!-~]{4,})"#,
        // .netrc: `login bob password sunshine`
        #"(?i)\blogin\s+\S+\s+password\s+(\S+)"#,
        // mysql -psunshine (attached; a bare `-p` prompts instead). Case
        // sensitive: `-P` is the port.
        #"\b(?:mysql|mysqldump|mysqladmin|mariadb|mariadb-dump)\b[^\n]*?\s-p([^\s-]\S*)"#,
        // --password=hunter22, --password hunter22 (not --password-stdin)
        #"(?:^|\s)--password(?:=|\s+)([^\s-]\S*)"#,
        // curl -u user:password, --user 'user:two words'. OCR sometimes
        // drops the space after the command (`curl-u`).
        #"\b(?:curl|wget|xh|http|https)(?:\b[^\n]*?\s)?(?:-u|--user)(?:\s+|=)(?:'[^':\n]+:([^'\n]+)'|"[^":\n]+:([^"\n]+)"|[^\s:'"]+:(\S+))"#,
        #"\bsshpass\s+-p\s*(\S+)"#,
        #"\bredis-cli\b[^\n]*?\s-a\s+(\S+)"#,
        #"\bdocker\s+login\b[^\n]*?\s-p\s+(\S+)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// A password label followed by just a space: `password hunter2`,
    /// `비번 sunshine123`. Prose uses the same shape ("password reset link"),
    /// so the value must contain something other than letters.
    private static let spacedPassword = try! NSRegularExpression(
        pattern: #"(?i)(?:\b(?:password|passwd|passphrase|pwd)|\#(cjkPasswordLabel))[ \t]+([!-~]{4,})"#
    )

    // `INTERNAL_SIGNING=Qm9vT3lY…`: an env-style assignment of a random value
    // (OCR sometimes reads a space around the `=`). `=` only: `TRACE_ID: …`
    // style log fields are usually IDs, not secrets.
    private static let envAssignment = try! NSRegularExpression(
        pattern: #"\b[A-Z][A-Z0-9_]{2,} ?= ?["']?([^\s"',;]{12,})"#
    )

    private static let cardNumber = try! NSRegularExpression(pattern: #"\b\d(?:[ -]?\d){12,18}\b"#)

    private static let longToken = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+/=.]{24,}"#)

    /// Ranges of `text` that are secrets and must be hidden.
    public static func secretRanges(in original: String) -> [Range<String.Index>] {
        // Match on a look-alike-free copy (OCR sometimes reads Latin letters in
        // a key as Cyrillic), then map the ranges back by character offset.
        let text = normalized(original)
        return rawSecretRanges(in: text).map { range in
            let lower = original.index(original.startIndex, offsetBy: text.distance(from: text.startIndex, to: range.lowerBound))
            let upper = original.index(lower, offsetBy: text.distance(from: range.lowerBound, to: range.upperBound))
            return lower..<extendOverMisreads(original, from: upper)
        }
    }

    private static let keyCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-+/=.")

    /// OCR sometimes reads one character of a key as a non-ASCII symbol
    /// (`…h0ØaE5gU`, `…Inø.dBjf…`), and the pattern stops there, which would
    /// leave the rest of the key showing. If a secret ends right at such a
    /// character, it carries on through it and the key characters after.
    static func extendOverMisreads(_ text: String, from end: String.Index) -> String.Index {
        var upper = end
        while upper < text.endIndex, !text[upper].isASCII, !text[upper].isWhitespace {
            var next = text.index(after: upper)
            while next < text.endIndex, !text[next].isASCII, !text[next].isWhitespace { next = text.index(after: next) }
            guard next < text.endIndex, keyCharacters.contains(text[next]) else { break }
            while next < text.endIndex, keyCharacters.contains(text[next]) { next = text.index(after: next) }
            upper = next
        }
        return upper
    }

    private static func rawSecretRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let whole = NSRange(text.startIndex..., in: text)
        for regex in patterns {
            for match in regex.matches(in: text, range: whole) {
                // Patterns with a capture group hide just the group (e.g. the URL password).
                let r = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
                    ? match.range(at: 1) : match.range
                if let range = Range(r, in: text) { ranges.append(range) }
            }
        }
        for (regex, valueGroup) in [(assignment, 2), (quotedAssignment, 3)] {
            for match in regex.matches(in: text, range: whole) {
                guard let nameRange = Range(match.range(at: 1), in: text),
                      let valueRange = Range(match.range(at: valueGroup), in: text) else { continue }
                let value = text[valueRange]
                if isStrongName(text[nameRange]) ? !isPlaceholder(value) : looksRandom(value) {
                    ranges.append(valueRange)
                }
            }
        }
        for regex in passwordContexts {
            for match in regex.matches(in: text, range: whole) {
                for group in 1..<match.numberOfRanges {
                    guard let range = Range(match.range(at: group), in: text),
                          !isPlaceholder(text[range]) else { continue }
                    ranges.append(range)
                }
            }
        }
        for match in spacedPassword.matches(in: text, range: whole) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let value = text[range]
            if !value.allSatisfy(\.isLetter), !value.hasPrefix("("), !isPlaceholder(value) {
                ranges.append(range)
            }
        }
        for match in envAssignment.matches(in: text, range: whole) {
            // URLs and paths are left to the URL-password pattern.
            if let range = Range(match.range(at: 1), in: text), !text[range].contains("/"),
               looksRandom(text[range]) { ranges.append(range) }
        }
        for match in cardNumber.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text) else { continue }
            let digits = String(text[range].filter(\.isNumber))
            if hasCardPrefix(digits) && passesLuhn(digits) { ranges.append(range) }
        }
        return merge(ranges)
    }

    /// Long, random-looking strings the patterns didn't catch (unknown key
    /// formats). Not secrets by themselves — hashes, IDs and base64 look the
    /// same — so a caller should ask the on-device model before hiding them.
    public static func candidates(in text: String) -> [Range<String.Index>] {
        let known = secretRanges(in: text)
        return longToken.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text),
                  !known.contains(where: { $0.overlaps(range) }) else { return nil }
            let token = text[range]
            let isPath = token.contains("/") && !token.contains("+")
            return !isPath && looksRandom(token) ? range : nil
        }
    }

    /// Words that fill a password/token field without being one. A known list
    /// rather than "any lowercase word": real passwords are often plain
    /// words (`PGPASSWORD=postgres`).
    private static let placeholderWords: Set<String> = [
        "required", "optional", "undefined", "null", "nil", "none", "empty", "unset", "default",
        "string", "number", "boolean", "text", "value", "example", "sample", "placeholder",
        "redacted", "hidden", "masked", "invalid", "missing", "expired", "incorrect", "provided",
        "true", "false",
    ]

    private static func isStrongName(_ name: Substring) -> Bool {
        let name = String(name)
        let all = NSRange(name.startIndex..., in: name)
        return strongName.firstMatch(in: name, range: all) != nil
            || passSegment.firstMatch(in: name, range: all) != nil
    }

    /// `token=undefined`, `password: required`, `secret = ********`,
    /// `password: (none)`, `api_key=<your-key>`, `TOKEN=$GITHUB_TOKEN`,
    /// `password: {{db_password}}`, `API_KEY=your-api-key-here`,
    /// `secret: aaaaaaaa`: a type, a stand-in or a reference, not a value.
    /// A path (`PWD=/Users/me/app`, the shell's working directory) is a
    /// reference too.
    private static func isPlaceholder(_ value: Substring) -> Bool {
        if value.hasPrefix("/") || value.hasPrefix("~/") { return true }
        if value.allSatisfy({ "*•●x.".contains($0) }) { return true }
        if value.count >= 4, Set(value.lowercased()).count == 1 { return true }
        let lower = value.lowercased()
        if lower.hasPrefix("your-") || lower.hasPrefix("your_") || lower.hasPrefix("<your") { return true }
        if value.hasPrefix("$") || value.hasPrefix("{{") || value.hasPrefix("%")
            || (value.hasPrefix("<") && value.hasSuffix(">")) { return true }
        let word = value.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}<>")).lowercased()
        return placeholderWords.contains(word)
    }

    /// Issuer prefixes (Visa, Mastercard, Amex, Discover, JCB, UnionPay), so
    /// order numbers that happen to pass the checksum aren't hidden.
    static func hasCardPrefix(_ digits: String) -> Bool {
        let two = Int(digits.prefix(2)) ?? 0, four = Int(digits.prefix(4)) ?? 0
        return digits.hasPrefix("4") || (51...55).contains(two) || (2221...2720).contains(four)
            || ((two == 34 || two == 37) && digits.count == 15)
            || digits.hasPrefix("6011") || digits.hasPrefix("65") || two == 35 || two == 62
    }

    /// Mixed-case letters and digits, and not a hex hash or UUID.
    private static func looksRandom(_ token: Substring) -> Bool {
        guard token.count >= 12, !token.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return false }
        return token.contains(where: \.isNumber) && token.contains(where: \.isUppercase)
            && token.contains(where: \.isLowercase)
    }

    private static let lookAlikes: [Character: Character] = [
        "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ј": "j", "ѕ": "s",
        "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "О": "O", "Р": "P", "С": "C", "Т": "T", "Х": "X",
        "Α": "A", "Β": "B", "Ε": "E", "Ζ": "Z", "Η": "H", "Ι": "I", "Κ": "K", "Μ": "M", "Ν": "N", "Ο": "O",
        "Ρ": "P", "Τ": "T", "Υ": "Y", "Χ": "X", "ο": "o",
        "—": "-", "–": "-", "‐": "-", "‑": "-", "×": "x",
    ]

    /// `text` with OCR look-alike characters mapped to ASCII, one character
    /// for one, so offsets line up with the original.
    static func normalized(_ text: String) -> String {
        String(text.map { lookAlikes[$0] ?? $0 })
    }

    /// `text` with every secret replaced by `[REDACTED]`.
    public static func redact(_ text: String) -> String {
        redact(text, ranges: secretRanges(in: text))
    }

    /// `text` with `ranges` (of `text`, possibly overlapping) replaced by `[REDACTED]`.
    public static func redact(_ text: String, ranges: [Range<String.Index>]) -> String {
        var result = text
        for range in merge(ranges).reversed() {
            result.replaceSubrange(range, with: "[REDACTED]")
        }
        return result
    }

    static func passesLuhn(_ digits: String) -> Bool {
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (i, ch) in digits.reversed().enumerated() {
            guard var d = ch.wholeNumberValue else { return false }
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }

    /// Sorted, with overlapping or touching ranges joined.
    static func merge(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { merged, range in
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
    }
}
