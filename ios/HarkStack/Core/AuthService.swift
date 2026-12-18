import Foundation
#if canImport(WebKit)
@_weakLinked import WebKit
#endif

/// Port of auth.rs + OAuth start/redeem from protocol_hark.rs, with the
/// fluxdo-derived unified webview login as primary channel and the native
/// social-start flow kept as fallback.
enum AuthService {

    struct Session {
        var header: String
        var subject: String
        var rawCookies: String
    }

    static func subjectKey(_ status: HarkAccountStatus) -> String? {
        if let s = status.subject { return "id:\(s)" }
        if let e = status.email { return "mail:\(e)" }
        return nil
    }

    static func loadSession(store: AccountStore, account: Account,
                            loadPacket: (String) throws -> String? = KeychainVault.load) throws -> Session {
        if account.expired { throw HarkError("请重新登录") }
        let packetRaw = try loadPacket(account.id)
        if let packetRaw,
           let data = packetRaw.data(using: .utf8),
           let packet = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           packet["subject"] as? String == account.subject,
           let raw = packet["data"] as? String,
           let header = CookieJar.authorizedHeader(raw: raw) {
            return Session(header: header, subject: account.subject, rawCookies: raw)
        }
        try? store.update(id: account.id) { $0.expired = true }
        throw HarkError("登录已过期，请重新登录")
    }

    /// Merge Set-Cookie renewals into the vault packet (best-effort) and
    /// dual-write to HTTPCookieStorage + WKHTTPCookieStore.
    static func persistCookies(store: AccountStore, accountId: String, session: Session,
                               sink: HarkAPI.CookieSink) {
        let lines = sink.drain()
        if lines.isEmpty { return }
        guard let merged = CookieJar.mergeCookies(existingRaw: session.rawCookies,
                                                  setCookieLines: lines) else { return }
        let packet = packetJSON(subject: session.subject, data: merged)
        do {
            try KeychainVault.store(id: accountId, packet: packet)
        } catch {
            NSLog("[hark-auth] cookie renewal not persisted: \(error)")
        }
        CookieSync.writeToSystemStores(rawCookieJSON: merged)
    }

    static func packetJSON(subject: String, data: String) -> String {
        let obj: [String: Any] = ["subject": subject, "data": data]
        let bytes = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        return String(data: bytes, encoding: .utf8) ?? "{}"
    }

    /// Shared tail of every login channel: verify identity, bind subject,
    /// store vault packet, insert/update account. `raw` is cookie-array JSON.
    struct LoginDependencies {
        /// Cookie-array JSON, preserving domain/path/expiry for request renewal.
        var status: (String, HarkAPI.CookieSink?) async -> ProtocolOutcome<HarkAccountStatus> = {
            await AccountStatusService.fetchAccountStatus(rawCookies: $0, sink: $1)
        }
        var loadPacket: (String) throws -> String? = KeychainVault.load
        var storePacket: (String, String) throws -> Void = KeychainVault.store
        var removePacket: (String) throws -> Void = KeychainVault.remove
        var writeCookies: (String) -> Void = CookieSync.writeToSystemStores
    }

    static func finishLogin(store: AccountStore, raw inputRaw: String,
                            existingId: String?,
                            dependencies: LoginDependencies = LoginDependencies()) async throws -> Account {
        let previous = existingId.flatMap { store.account(id: $0) }
        if existingId != nil && previous == nil {
            throw HarkError("账号不存在或为只读记录")
        }
        guard CookieJar.authorizedHeader(raw: inputRaw) != nil else {
            throw HarkError("授权信息无效")
        }
        let sink = HarkAPI.CookieSink()
        let status: HarkAccountStatus
        switch await dependencies.status(inputRaw, sink) {
        case .ok(let s):
            status = s
        case .needsAuth(let m), .unavailable(let m), .failed(let m), .staleApproval(let m):
            throw HarkError("无法验证 Hark 身份，未保存登录：\(m)")
        case .needsApproval:
            throw HarkError("无法验证 Hark 身份，未保存登录")
        }
        guard let key = subjectKey(status) else {
            throw HarkError("未识别到账号身份，未保存登录")
        }
        if let previous, previous.subject != key {
            throw HarkError("登录的不是此账号，原账号未更改")
        }
        var raw = inputRaw
        let lines = sink.drain()
        if let merged = CookieJar.mergeCookies(existingRaw: raw, setCookieLines: lines),
           CookieJar.authorizedHeader(raw: merged) != nil {
            raw = merged
        }
        let id = existingId ?? UUID().uuidString.lowercased()
        let oldPacket = try dependencies.loadPacket(id)
        do {
            try dependencies.storePacket(id, packetJSON(subject: key, data: raw))
        } catch {
            throw HarkError("已验证 Hark 身份，但未能保存登录信息：\(HarkAPI.describe(error))")
        }
        let email = status.email ?? ""
        let account: Account
        do {
            if previous != nil {
                account = try store.update(id: id) {
                    $0.expired = false
                    $0.email = email
                    // Identity can be valid while optional billing is briefly
                    // unavailable. Keep the last measured quota until a new
                    // measurement arrives, as ordinary quota refresh does.
                    if let quota = status.quotaDetail { $0.quota = quota }
                }
            } else {
                let alias = status.name
                    ?? email.split(separator: "@").first.map(String.init)
                    ?? "Hark"
                account = Account(id: id, alias: alias, email: email, subject: key,
                                  expired: false, quota: status.quotaDetail,
                                  messages: [], threadUrl: nil, approval: nil)
                try store.insert(account)
            }
        } catch {
            let reason = HarkAPI.describe(error)
            do {
                if let oldPacket { try dependencies.storePacket(id, oldPacket) }
                else { try dependencies.removePacket(id) }
            } catch {
                throw HarkError("已验证 Hark 身份，但本机保存失败：\(reason)；恢复原登录信息也失败：\(HarkAPI.describe(error))")
            }
            throw HarkError("已验证 Hark 身份，但未能保存到本机：\(reason)。原账号已保留，请重试")
        }
        dependencies.writeCookies(raw)
        return account
    }

    struct QuotaDependencies {
        var loadPacket: (String) throws -> String? = KeychainVault.load
        /// Cookie-array JSON, as in the verified login path.
        var status: (String, HarkAPI.CookieSink?) async -> ProtocolOutcome<HarkAccountStatus> = {
            await AccountStatusService.fetchAccountStatus(rawCookies: $0, sink: $1)
        }
    }

    static func refreshQuota(store: AccountStore, accountId: String,
                             dependencies: QuotaDependencies = QuotaDependencies()) async throws -> Account {
        guard let original = store.account(id: accountId) else {
            throw HarkError("账号不存在或为只读记录")
        }
        let session = try loadSession(store: store, account: original, loadPacket: dependencies.loadPacket)
        let sink = HarkAPI.CookieSink()
        let outcome = await dependencies.status(session.rawCookies, sink)
        persistCookies(store: store, accountId: accountId, session: session, sink: sink)
        switch outcome {
        case .ok(let s):
            if subjectKey(s) != original.subject {
                try? store.update(id: accountId) { $0.expired = true }
                throw HarkError("登录过期或账号不匹配，请重新登录")
            }
            guard let quota = s.quotaDetail else {
                throw HarkError("本次未获得额度，保留上次结果")
            }
            return try store.update(id: accountId) {
                $0.quota = quota
                if let email = s.email { $0.email = email }
            }
        case .needsAuth:
            try? store.update(id: accountId) { $0.expired = true }
            throw HarkError("登录过期或账号不匹配，请重新登录")
        case .unavailable(let m), .failed(let m), .staleApproval(let m):
            throw HarkError("暂时无法更新额度：\(m)")
        case .needsApproval:
            throw HarkError("暂时无法更新额度，请稍后重试")
        }
    }

    // MARK: native OAuth fallback (social start + expo proxy + redeem)

    struct OAuthStart {
        var browserUrl: URL
        var region: String?
        var pkce: HarkPKCE
    }

    static func startDesktopOAuth(provider: String, api: HarkAPI? = nil) async throws -> OAuthStart {
        let pkce = HarkPKCE.generate()
        let callback = "hark-desktop://sign-in?nonce=\(pkce.nonce)"
        let providerClean = provider.trimmingCharacters(in: .whitespaces).lowercased() == "apple"
            ? "apple" : "google"
        let api = api ?? HarkAPI(timeout: 20)
        let resp: HarkAPI.Response
        do {
            resp = try await api.request(
                method: "POST", url: HarkAPI.url("/auth/sign-in/social"),
                headers: HarkAPI.oauthHeaders(),
                jsonBody: ["provider": providerClean, "callbackURL": callback,
                           "errorCallbackURL": callback, "disableRedirect": true])
        } catch {
            throw HarkError("请求 Hark OAuth 启动接口失败: \(HarkAPI.describe(error))")
        }
        let headerRegion = resp.headers.value(forHTTPHeaderField: "x-hark-region")?
            .trimmingCharacters(in: .whitespaces)
        let region = (headerRegion?.isEmpty == false) ? headerRegion : "us"
        if !resp.isSuccess {
            if resp.status == 429 {
                throw HarkError(oauthRateLimitMessage(
                    retryAfter: resp.headers.value(forHTTPHeaderField: "Retry-After")))
            }
            let msg = JSONValue.string(resp.json?["message"]) ?? "HTTP \(resp.status)"
            throw HarkError("Hark OAuth 启动失败: \(msg)")
        }
        guard let authUrl = JSONValue.trimmedString(resp.json?["url"]) else {
            throw HarkError("Hark OAuth 启动响应缺少授权地址")
        }
        var comps = URLComponents(string: "https://app.hark.com/api/auth/expo-authorization-proxy")!
        comps.queryItems = [URLQueryItem(name: "authorizationURL", value: authUrl),
                            URLQueryItem(name: "hark_region", value: region)]
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            return OAuthStart(browserUrl: UIAutomation.browserURL(provider: providerClean, nonce: pkce.nonce),
                              region: region, pkce: pkce)
        }
        #endif
        return OAuthStart(browserUrl: comps.url!, region: region, pkce: pkce)
    }

    static func oauthRateLimitMessage(retryAfter: String?) -> String {
        let seconds = retryAfter.flatMap {
            UInt64($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let hint: String
        if let seconds, seconds >= 60 {
            // Adding 59 before dividing traps near Int.max. Dividing first
            // leaves ample room even for the largest unsigned header value.
            let minutes = seconds / 60 + (seconds % 60 == 0 ? 0 : 1)
            hint = "，约需等待 \(minutes) 分钟"
        } else if let seconds {
            hint = "，约需等待 \(seconds) 秒"
        } else {
            hint = "，请稍后重试"
        }
        return "Hark 接口触发临时限流（HTTP 429\(hint)）"
    }

    static func redeemDesktopCode(code: String, verifier: String, region: String?) async throws -> String {
        let api = HarkAPI(timeout: 20)
        var query: [(String, String)] = []
        if let region, !region.trimmingCharacters(in: .whitespaces).isEmpty {
            query.append(("hark_region", region.trimmingCharacters(in: .whitespaces)))
        }
        let resp: HarkAPI.Response
        do {
            resp = try await api.request(
                method: "POST", url: HarkAPI.url("/auth/desktop-sign-in/redeem", query: query),
                headers: HarkAPI.oauthHeaders(region: region),
                jsonBody: ["code": code, "verifier": verifier, "setCookies": true])
        } catch {
            throw HarkError("请求 Hark 授权兑换失败: \(HarkAPI.describe(error))")
        }
        if !resp.isSuccess {
            let msg = JSONValue.string(resp.json?["message"])
                ?? JSONValue.string(resp.json?["code"])
                ?? "HTTP \(resp.status)"
            throw HarkError("Hark 授权兑换失败: \(msg)")
        }
        let raw = serializeRedeemedCookies(resp: resp)
        guard let raw else {
            throw HarkError("Hark 授权兑换响应中未包含有效 Cookie")
        }
        return raw
    }

    static func serializeRedeemedCookies(resp: HarkAPI.Response) -> String? {
        var cookies: [CookieJar.Cookie] = []
        let now = Int64(Date().timeIntervalSince1970)
        if let setCookie = resp.headers.value(forHTTPHeaderField: "Set-Cookie") {
            for line in HarkAPI.CookieSink.splitSetCookieHeader(setCookie) {
                if let parsed = CookieJar.parseSetCookie(line, nowSecs: now), !parsed.delete {
                    cookies.append(parsed.toCookie())
                }
            }
        }
        if let json = resp.json {
            if let arr = JSONValue.array(json["cookies"]) {
                for entry in arr {
                    if let line = entry as? String {
                        if let parsed = CookieJar.parseSetCookie(line, nowSecs: now), !parsed.delete {
                            cookies.append(parsed.toCookie())
                        }
                    } else if let obj = entry as? [String: Any],
                              let data = try? JSONSerialization.data(withJSONObject: obj),
                              let cookie = try? JSONDecoder().decode(CookieJar.Cookie.self, from: data) {
                        cookies.append(cookie)
                    }
                }
            } else if let text = JSONValue.string(json["cookies"]) ?? JSONValue.string(json["cookie"]) {
                for line in text.split(separator: "\n") {
                    if let parsed = CookieJar.parseSetCookie(String(line), nowSecs: now), !parsed.delete {
                        cookies.append(parsed.toCookie())
                    }
                }
            }
        }
        if cookies.isEmpty { return nil }
        guard let data = try? JSONEncoder().encode(cookies) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Dual-write cookies to HTTPCookieStorage.shared + WKHTTPCookieStore;
/// delete from both on logout (fluxdo lesson: the two stores sync unreliably).
///
/// MAIN THREAD ONLY for the WebKit half. Device crash 2026-12-14
/// (iOS 15.1.1, EXC_BREAKPOINT): pull-to-refresh -> refreshQuota ->
/// persistCookies on a cooperative background thread touched
/// WKWebsiteDataStore.default() before WebKit was initialized, and
/// InitializeWebKit2 WTFCrash'd. Both entry points hop to main; the
/// store is also warmed up on main at launch (SceneDelegate) so the
/// first touch is never on a background thread.
enum CookieSync {
    /// Initialize WebKit / the default data store on the main thread.
    static func warmUp() {
        dispatchPrecondition(condition: .onQueue(.main))
        #if canImport(WebKit)
        _ = WKWebsiteDataStore.default()
        #endif
    }

    static func writeToSystemStores(rawCookieJSON: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { writeToSystemStores(rawCookieJSON: rawCookieJSON) }
            return
        }
        guard let data = rawCookieJSON.data(using: .utf8),
              let cookies = try? JSONDecoder().decode([CookieJar.Cookie].self, from: data)
        else { return }
        for cookie in cookies {
            guard let httpCookie = makeHTTPCookie(cookie) else { continue }
            HTTPCookieStorage.shared.setCookie(httpCookie)
            #if canImport(WebKit)
            WKWebsiteDataStore.default().httpCookieStore.setCookie(httpCookie, completionHandler: nil)
            #endif
        }
    }

    static func deleteFromSystemStores() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { deleteFromSystemStores() }
            return
        }
        for cookie in HTTPCookieStorage.shared.cookies ?? [] {
            let domain = CookieJar.normalizeDomain(cookie.domain)
            if domain == "hark.com" || domain.hasSuffix(".hark.com") {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        #if canImport(WebKit)
        let store = WKWebsiteDataStore.default().httpCookieStore
        store.getAllCookies { cookies in
            for cookie in cookies {
                let domain = CookieJar.normalizeDomain(cookie.domain)
                if domain == "hark.com" || domain.hasSuffix(".hark.com") {
                    store.delete(cookie, completionHandler: nil)
                }
            }
        }
        #endif
    }

    private static func makeHTTPCookie(_ cookie: CookieJar.Cookie) -> HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: cookie.name,
            .value: cookie.value,
            .domain: cookie.domain,
            .path: cookie.path.isEmpty ? "/" : cookie.path,
        ]
        if cookie.secure { props[.secure] = "TRUE" }
        if let exp = cookie.expirationDate {
            props[.expires] = Date(timeIntervalSince1970: exp)
        }
        return HTTPCookie(properties: props)
    }
}
