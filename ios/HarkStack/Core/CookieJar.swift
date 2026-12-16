import Foundation

/// Port of src-tauri/src/session_cookies.rs.
/// Vault packet `data` is a JSON array of cookie objects
/// (name/value/domain/path/secure/httpOnly/optional sameSite/expirationDate).
/// Renewal merges raw Set-Cookie lines captured from app.hark.com responses;
/// `authorizedHeader` re-filters at use time.
enum CookieJar {
    // Last second of the four-digit HTTP date range, also safe for NSDate.
    private static let maximumExpiration: Int64 = 253_402_300_799

    struct Cookie: Codable, Equatable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var secure: Bool
        var httpOnly: Bool
        var sameSite: String?
        var expirationDate: Double?
    }

    // MARK: callback

    /// Validate the hark-desktop://sign-in callback against the nonce we sent.
    static func parseCallback(_ raw: String, expectedNonce: String) -> (code: String, region: String?)? {
        guard let comps = URLComponents(string: raw),
              comps.scheme == "hark-desktop",
              comps.host == "sign-in",
              comps.path.isEmpty || comps.path == "/",
              comps.user == nil, comps.password == nil, comps.port == nil,
              comps.fragment == nil else { return nil }
        var nonce: String?, code: String?, region: String?
        for item in comps.queryItems ?? [] {
            let v = item.value ?? ""
            switch item.name {
            case "nonce":
                if v.trimmingCharacters(in: .whitespaces).isEmpty || nonce != nil { return nil }
                nonce = v
            case "code":
                if v.trimmingCharacters(in: .whitespaces).isEmpty || code != nil { return nil }
                code = v
            case "region", "hark_region":
                if v.trimmingCharacters(in: .whitespaces).isEmpty || region != nil { return nil }
                region = v
            case "error", "error_description", "cookie":
                return nil
            default:
                continue
            }
        }
        guard nonce == expectedNonce, let code else { return nil }
        return (code, region)
    }

    // MARK: authorized header

    static func authorizedHeader(raw: String, now: Double = Date().timeIntervalSince1970) -> String? {
        guard let data = raw.data(using: .utf8),
              let items = try? JSONDecoder().decode([Cookie].self, from: data) else { return nil }
        var values: [String: String] = [:]
        for item in items {
            let domain = normalizeDomain(item.domain.isEmpty ? "app.hark.com" : item.domain)
            let path = item.path.isEmpty ? "/" : item.path
            guard domain == "hark.com" || domain.hasSuffix(".hark.com"),
                  ["/", "/api", "/api/"].contains(path),
                  !(item.expirationDate.map { $0 <= now } ?? false),
                  !item.name.isEmpty, !item.value.isEmpty,
                  item.name.utf8.allSatisfy({ isASCIIAlnum($0) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }),
                  item.value.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != 0x3B })
            else { continue }
            values[item.name] = item.value
        }
        if values.isEmpty { return nil }
        return values.keys.sorted().map { "\($0)=\(values[$0]!)" }.joined(separator: "; ")
    }

    // MARK: Set-Cookie parsing + merge

    struct ParsedSetCookie: Equatable {
        var name: String
        var value: String
        var domain: String
        var path: String
        var secure: Bool
        var httpOnly: Bool
        var sameSite: String?
        var expirationDate: Int64?
        var delete: Bool

        func toCookie() -> Cookie {
            Cookie(name: name, value: value, domain: domain, path: path,
                   secure: secure, httpOnly: httpOnly, sameSite: sameSite,
                   expirationDate: expirationDate.map(Double.init))
        }
        var key: String { "\(name)\u{1}\(normalizeDomain(domain))\u{1}\(path)" }
    }

    static func normalizeDomain(_ domain: String) -> String {
        var d = domain.trimmingCharacters(in: .whitespaces)
        while d.hasPrefix(".") { d.removeFirst() }
        return d.lowercased()
    }

    static func parseSetCookie(_ rawLine: String, nowSecs: Int64) -> ParsedSetCookie? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        var parts = trimmed.split(separator: ";", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        let kv = parts.removeFirst()
        guard let eq = kv.firstIndex(of: "=") else { return nil }
        let name = String(kv[..<eq]).trimmingCharacters(in: .whitespaces)
        let value = String(kv[kv.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return nil }

        var domain = "app.hark.com"
        var path = "/"
        var secure = name.hasPrefix("__Secure-") || name.hasPrefix("__Host-")
        var httpOnly = false
        var sameSite: String?
        var maxAge: Int64?
        var expires: Int64?

        for attr in parts where !attr.isEmpty {
            if attr.caseInsensitiveCompare("secure") == .orderedSame { secure = true; continue }
            if attr.caseInsensitiveCompare("httponly") == .orderedSame { httpOnly = true; continue }
            guard let eq2 = attr.firstIndex(of: "=") else { continue }
            let k = String(attr[..<eq2]).trimmingCharacters(in: .whitespaces)
            let v = String(attr[attr.index(after: eq2)...]).trimmingCharacters(in: .whitespaces)
            if k.caseInsensitiveCompare("domain") == .orderedSame, !v.isEmpty {
                let clean = String(v.drop(while: { $0 == "." }))
                if !clean.isEmpty {
                    domain = name.hasPrefix("__Host-") ? clean : ".\(clean)"
                }
            } else if k.caseInsensitiveCompare("path") == .orderedSame, !v.isEmpty {
                path = v
            } else if k.caseInsensitiveCompare("samesite") == .orderedSame, !v.isEmpty {
                sameSite = v.lowercased()
            } else if k.caseInsensitiveCompare("max-age") == .orderedSame {
                maxAge = Int64(v)
            } else if k.caseInsensitiveCompare("expires") == .orderedSame {
                expires = parseHTTPDateSecs(v)
            }
        }

        let expirationDate: Int64?
        let delete: Bool
        if let maxAge {
            if maxAge <= 0 { expirationDate = nil; delete = true }
            else {
                let (sum, overflow) = nowSecs.addingReportingOverflow(maxAge)
                expirationDate = overflow ? maximumExpiration : min(sum, maximumExpiration)
                delete = false
            }
        } else if let expires, expires <= nowSecs {
            expirationDate = nil; delete = true
        } else {
            expirationDate = expires; delete = false
        }

        return ParsedSetCookie(name: name, value: value, domain: domain, path: path,
                               secure: secure, httpOnly: httpOnly, sameSite: sameSite,
                               expirationDate: expirationDate, delete: delete)
    }

    /// Merge captured Set-Cookie lines into the stored cookie JSON array.
    /// Returns the new JSON only when something actually changed.
    static func mergeCookies(existingRaw: String, setCookieLines: [String],
                             nowSecs: Int64 = Int64(Date().timeIntervalSince1970)) -> String? {
        guard let data = existingRaw.data(using: .utf8),
              var items = try? JSONDecoder().decode([Cookie].self, from: data) else { return nil }
        var changed = false

        let before = items.count
        items.removeAll { ($0.expirationDate ?? .infinity) <= Double(nowSecs) }
        changed = changed || items.count != before

        func storedKey(_ item: Cookie) -> String {
            "\(item.name)\u{1}\(normalizeDomain(item.domain.isEmpty ? "app.hark.com" : item.domain))\u{1}\(item.path.isEmpty ? "/" : item.path)"
        }

        for line in setCookieLines {
            guard let cookie = parseSetCookie(line, nowSecs: nowSecs) else { continue }
            let domain = normalizeDomain(cookie.domain)
            guard domain == "hark.com" || domain.hasSuffix(".hark.com"),
                  ["/", "/api", "/api/"].contains(cookie.path),
                  cookie.name.utf8.allSatisfy({ isASCIIAlnum($0) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }),
                  cookie.delete || (!cookie.value.isEmpty
                      && cookie.value.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != 0x3B }))
            else { continue }
            let idx = items.firstIndex { storedKey($0) == cookie.key }
            if cookie.delete {
                if let idx { items.remove(at: idx); changed = true }
                continue
            }
            let value = cookie.toCookie()
            if let idx {
                if items[idx] != value { items[idx] = value; changed = true }
            } else {
                items.append(value); changed = true
            }
        }

        guard changed, let out = try? JSONEncoder().encode(items) else { return nil }
        return String(data: out, encoding: .utf8)
    }

    // MARK: HTTP date

    static func parseHTTPDateSecs(_ raw: String) -> Int64? {
        let months = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        var month: Int64?
        var time: (Int64, Int64, Int64)?
        var numbers: [Int64] = []
        for token in raw.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "-" }) {
            let token = String(token)
            if token.contains(":") {
                let p = token.split(separator: ":")
                guard p.count >= 2, let hh = Int64(p[0]), let mm = Int64(p[1]) else { return nil }
                let ss = p.count > 2 ? (Int64(p[2]) ?? 0) : 0
                if hh > 23 || mm > 59 || ss > 60 { return nil }
                time = (hh, mm, ss)
                continue
            }
            if let n = Int64(token) { numbers.append(n); continue }
            let lower = token.lowercased()
            if month == nil, lower.count >= 3,
               let idx = months.firstIndex(where: { lower.hasPrefix($0) }) {
                month = Int64(idx + 1)
            }
        }
        guard let month, let time, numbers.count >= 2 else { return nil }
        let day = numbers[0]
        var year = numbers[1]
        guard (1...31).contains(day) else { return nil }
        if year < 100 { year += year < 70 ? 2000 : 1900 }
        guard (1601...9999).contains(year) else { return nil }
        return daysFromCivil(year, month, day) * 86400 + time.0 * 3600 + time.1 * 60 + time.2
    }

    private static func daysFromCivil(_ y0: Int64, _ m: Int64, _ d: Int64) -> Int64 {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = m > 2 ? m - 3 : m + 9
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    private static func isASCIIAlnum(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }
}
