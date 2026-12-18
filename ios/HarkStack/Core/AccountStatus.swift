import Foundation
import CoreFoundation

struct HarkAccountStatus {
    var subject: String?
    var email: String?
    var name: String?
    var quotaText: String?
    var quotaPercent: Int?
    var quotaDetail: QuotaDetail?
}

enum JSONValue {
    static func dict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }
    static func array(_ v: Any?) -> [Any]? { v as? [Any] }
    static func string(_ v: Any?) -> String? { v as? String }
    static func trimmedString(_ v: Any?) -> String? {
        guard let s = v as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
    static func double(_ v: Any?) -> Double? {
        guard let number = v as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }
    static func bool(_ v: Any?) -> Bool? { v as? Bool }
}

enum AccountStatusService {

    static func fetchAccountStatus(rawCookies: String,
                                   sink: HarkAPI.CookieSink?,
                                   api: HarkAPI? = nil) async -> ProtocolOutcome<HarkAccountStatus> {
        guard let cookieHeader = CookieJar.authorizedHeader(raw: rawCookies) else {
            return .needsAuth("缺少 Hark 登录 Cookie")
        }
        let api = api ?? HarkAPI(timeout: 15)
        var headers = HarkAPI.authHeaders(cookieHeader: cookieHeader)
        var currentCookies = rawCookies
        // Each GET can rotate credentials immediately. Accumulate changes in
        // this operation only; the caller's sink still retains every response
        // for the existing verified-login/refresh persistence path.
        func headersAfter(_ response: HarkAPI.Response) -> [String: String]? {
            if let field = response.headers.value(forHTTPHeaderField: "Set-Cookie"),
               let merged = CookieJar.mergeCookies(existingRaw: currentCookies,
                   setCookieLines: HarkAPI.CookieSink.splitSetCookieHeader(field)) {
                currentCookies = merged
            }
            guard let header = CookieJar.authorizedHeader(raw: currentCookies) else { return nil }
            return HarkAPI.authHeaders(cookieHeader: header)
        }
        let sessResp: HarkAPI.Response
        do {
            sessResp = try await api.request(method: "GET",
                                             url: HarkAPI.url("/auth/get-session"),
                                             headers: headers, sink: sink)
        } catch {
            return .unavailable("请求 Hark 会话失败：\(HarkAPI.describe(error))")
        }
        if sessResp.status == 401 || sessResp.status == 403 {
            return .needsAuth("Hark 登录已过期")
        }
        if !sessResp.isSuccess {
            return .unavailable("Hark 暂不可用（HTTP \(sessResp.status)）")
        }
        let trimmed = sessResp.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "null" {
            return .needsAuth("Hark 未登录")
        }
        // A successful HTTP status with an unreadable or unexpected body does
        // not establish that the saved session expired. Keep ordinary retry
        // available, while still refusing to use an unverified identity.
        guard let sessVal = sessResp.json else {
            return .unavailable("Hark 会话响应格式异常，暂时无法确认登录，请稍后重试")
        }
        if sessVal["user"] is NSNull {
            return .needsAuth("Hark 未登录")
        }
        guard let user = JSONValue.dict(sessVal["user"]) else {
            return .unavailable("Hark 会话响应格式异常，暂时无法确认登录，请稍后重试")
        }
        guard let renewedHeaders = headersAfter(sessResp) else {
            return .needsAuth("Hark 未登录")
        }
        headers = renewedHeaders
        var email = JSONValue.string(user["email"])
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .flatMap { $0.contains("@") ? $0 : nil }
        var name = JSONValue.trimmedString(user["name"])

        var quotaText: String?
        var quotaPercent: Int?
        var quotaDetail: QuotaDetail?
        if let billResp = try? await api.request(method: "GET",
                                                 url: HarkAPI.url("/billing/summary"),
                                                 headers: headers, sink: sink) {
            if billResp.status == 401 || billResp.status == 403 {
                return .needsAuth("Hark 登录已过期")
            }
            guard let renewedHeaders = headersAfter(billResp) else {
                return .needsAuth("Hark 未登录")
            }
            headers = renewedHeaders
            if billResp.isSuccess, let billVal = billResp.json,
               let parsed = parseBillingSummary(billVal) {
                quotaText = parsed.0
                quotaPercent = parsed.1
                quotaDetail = parsed.2
            }
        }

        if email == nil {
            if let profResp = try? await api.request(method: "GET",
                                                     url: HarkAPI.url("/profile"),
                                                     headers: headers, sink: sink),
               profResp.isSuccess, let profVal = profResp.json {
                email = JSONValue.string(profVal["email"])
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    .flatMap { $0.contains("@") ? $0 : nil }
                if name == nil { name = JSONValue.trimmedString(profVal["name"]) }
            }
        }

        let subject = JSONValue.trimmedString(user["id"])
            ?? JSONValue.trimmedString(JSONValue.dict(sessVal["session"])?["userId"])
        guard subject != nil || email != nil else {
            return .unavailable("Hark 会话缺少账号身份，暂时无法确认登录，请稍后重试")
        }
        return .ok(HarkAccountStatus(subject: subject, email: email, name: name,
                                     quotaText: quotaText, quotaPercent: quotaPercent,
                                     quotaDetail: quotaDetail))
    }

    // MARK: billing parse (port of parse_hark_billing_summary)

    static func parseBillingSummary(_ node: [String: Any]) -> (String?, Int?, QuotaDetail)? {
        let meters = JSONValue.dict(JSONValue.dict(node["meters"])?["harkTokens"])
            ?? JSONValue.dict(node["meters"])
            ?? JSONValue.dict(node["harkTokens"])
            ?? ((node["dailyLimit"] != nil || node["poolLimit"] != nil) ? node : nil)

        if let m = meters {
            let dailyLimit = JSONValue.double(m["dailyLimit"]).flatMap { $0 > 0 ? $0 : nil }
            let dailyUsed = JSONValue.double(m["dailyUsed"])
            let poolLimit = JSONValue.double(m["poolLimit"]).flatMap { $0 > 0 ? $0 : nil }
            let poolUsed = JSONValue.double(m["poolUsed"])
            if (dailyLimit != nil && dailyUsed != nil) || (poolLimit != nil && poolUsed != nil) {
                let rawPlan = (JSONValue.string(JSONValue.dict(node["plan"])?["name"])
                    ?? JSONValue.string(node["planName"])
                    ?? JSONValue.string(node["plan"]) ?? "")
                    .trimmingCharacters(in: .whitespaces)
                let shortPlan = rawPlan.count >= 5
                    && rawPlan.prefix(5).lowercased() == "hark "
                    ? String(rawPlan.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    : rawPlan
                func pct(_ limit: Double?, _ used: Double?) -> Int? {
                    guard let limit, let used else { return nil }
                    return Int(min(100, max(0, (used / limit * 100).rounded())))
                }
                let dailyPct = pct(dailyLimit, dailyUsed)
                let monthlyPct = pct(poolLimit, poolUsed)
                if let dp = dailyPct {
                    var detail = QuotaDetail()
                    detail.planLabel = shortPlan.isEmpty ? "每日上限" : "\(shortPlan) · 每日"
                    detail.planValue = "已使用 \(dp)%"
                    detail.planSubtext = formatResetISO(JSONValue.string(m["dailyResetsAt"]))
                    detail.planUsedPercent = dp
                    detail.extraLabel = monthlyPct.map { _ in "每月上限" }
                    detail.extraValue = monthlyPct.map { "已使用 \($0)%" }
                    detail.extraSubtext = monthlyPct != nil
                        ? formatResetISO(JSONValue.string(m["poolResetsAt"])) : nil
                    detail.extraUsedPercent = monthlyPct
                    return (detail.planValue, 100 - dp, detail)
                }
                if let mp = monthlyPct {
                    var detail = QuotaDetail()
                    detail.planLabel = shortPlan.isEmpty ? "每月上限" : "\(shortPlan) · 每月"
                    detail.planValue = "已使用 \(mp)%"
                    detail.planSubtext = formatResetISO(JSONValue.string(m["poolResetsAt"]))
                    detail.planUsedPercent = mp
                    return (detail.planValue, 100 - mp, detail)
                }
            }
        }

        let u = JSONValue.dict(node["usage"]) ?? JSONValue.dict(node["billing"])
            ?? JSONValue.dict(node["credits"]) ?? JSONValue.dict(node["subscription"]) ?? node
        func jsonF64(_ dict: [String: Any], _ keys: [String]) -> Double? {
            for k in keys { if let n = JSONValue.double(dict[k]) { return n } }
            return nil
        }
        let rem = jsonF64(u, ["remaining", "remaining_credits", "remainingCredits",
                              "credits_remaining", "creditsRemaining", "balance",
                              "creditBalance", "left"])
        let tot = jsonF64(u, ["total", "limit", "total_credits", "totalCredits", "max", "allowance"])
        let used = jsonF64(u, ["used", "used_credits", "usedCredits", "consumed"])
        if rem != nil || used != nil {
            let planName = [u["plan_name"], u["planName"], u["plan"],
                            node["plan_name"], node["planName"], node["plan"],
                            node["tier"], u["name"]]
                .compactMap { JSONValue.trimmedString($0) }.first ?? "Hark 额度"
            var usedPct: Int?
            var remPct: Int?
            var planVal = ""
            if let t = tot, t > 0 {
                let actualUsed = used ?? max(0, t - (rem ?? 0))
                let up = Int(min(100, max(0, (actualUsed / t * 100).rounded())))
                usedPct = up
                remPct = 100 - up
                planVal = "已使用 \(up)%"
            } else if let r = rem {
                guard let remaining = Int(exactly: r.rounded()) else { return nil }
                planVal = "剩余 \(remaining)"
            }
            var detail = QuotaDetail()
            detail.planLabel = planName
            detail.planValue = planVal.isEmpty ? planName : planVal
            detail.planSubtext = formatResetISO(JSONValue.string(u["resets_at"])
                                                ?? JSONValue.string(u["resetsAt"]))
            detail.planUsedPercent = usedPct
            return (detail.planValue, remPct, detail)
        }
        return nil
    }

    static func formatResetISO(_ iso: String?) -> String? {
        guard let raw = iso?.trimmingCharacters(in: .whitespaces), !raw.isEmpty,
              let target = parseISO8601Secs(raw) else { return nil }
        let diff = target - Int64(Date().timeIntervalSince1970)
        if diff <= 60 { return "即将重置" }
        let mins = (diff + 59) / 60
        if mins < 60 { return "约 \(mins) 分钟后重置" }
        let hours = mins / 60
        if hours < 24 {
            let remM = mins % 60
            return remM == 0 ? "约 \(hours) 小时后重置" : "约 \(hours)小时\(remM)分 后重置"
        }
        let days = (hours + 11) / 24
        return "约 \(days) 天后重置"
    }

    static func parseISO8601Secs(_ raw: String) -> Int64? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count >= 16 else { return nil }
        let chars = Array(s)
        func num(_ range: Range<Int>) -> Int64? {
            guard range.upperBound <= chars.count else { return nil }
            return Int64(String(chars[range]))
        }
        guard let y = num(0..<4), let m = num(5..<7), let d = num(8..<10),
              let hh = num(11..<13), let mm = num(14..<16) else { return nil }
        let ss = num(17..<19) ?? 0
        guard (1...12).contains(m), (1...31).contains(d), hh <= 23, mm <= 59, ss <= 59 else { return nil }
        var secs = daysFromCivil(y, m, d) * 86400 + hh * 3600 + mm * 60 + ss
        if s.count > 19 {
            let tzPart = String(chars[19...])
            if let signIdx = tzPart.firstIndex(where: { $0 == "+" || $0 == "-" }) {
                let sign: Int64 = tzPart[signIdx] == "+" ? 1 : -1
                let digits = tzPart[signIdx...].filter { $0.isNumber }
                if digits.count >= 4 {
                    let th = Int64(digits.prefix(2)) ?? 0
                    let tm = Int64(digits.dropFirst(2).prefix(2)) ?? 0
                    secs -= sign * (th * 3600 + tm * 60)
                }
            }
        }
        return secs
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
}
