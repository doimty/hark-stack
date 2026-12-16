import XCTest
@testable import HarkStack

final class CookieExpiryTests: XCTestCase {
    private let now: Int64 = 1_700_000_000
    private let lastHTTPSecond: Int64 = 253_402_300_799

    func testHugeMaxAgeClampsAndRotatedSessionStillReplacesOldCookie() throws {
        let old = """
        [{"name":"session_token","value":"old","domain":"app.hark.com","path":"/",
          "secure":true,"httpOnly":true,"expirationDate":1700001000}]
        """
        // The first value overflows now + age; the second fits Int64 but is
        // outside the representable four-digit HTTP date range.
        for age in [Int64.max, lastHTTPSecond] {
            let line = "session_token=rotated; Path=/; Max-Age=\(age); Secure; HttpOnly"
            let parsed = try XCTUnwrap(CookieJar.parseSetCookie(line, nowSecs: now))
            XCTAssertEqual(parsed.expirationDate, lastHTTPSecond)
            XCTAssertFalse(parsed.delete)
            let merged = try XCTUnwrap(CookieJar.mergeCookies(existingRaw: old,
                                                             setCookieLines: [line], nowSecs: now))
            XCTAssertEqual(CookieJar.authorizedHeader(raw: merged, now: Double(now)), "session_token=rotated")
            let cookies = try JSONDecoder().decode([CookieJar.Cookie].self, from: Data(merged.utf8))
            XCTAssertEqual(cookies.count, 1)
            XCTAssertEqual(cookies.first?.expirationDate, Double(lastHTTPSecond))
        }
    }

    func testNormalMaxAgeDeletionAndPrecedenceArePreserved() throws {
        let normal = try XCTUnwrap(CookieJar.parseSetCookie(
            "token=new; Max-Age=3600; Expires=Thu, 01 Jan 1970 00:00:00 GMT", nowSecs: now))
        XCTAssertEqual(normal.expirationDate, now + 3600)
        XCTAssertFalse(normal.delete)
        for age in [Int64.min, -1, 0] {
            let deleted = try XCTUnwrap(CookieJar.parseSetCookie(
                "token=old; Max-Age=\(age); Expires=Fri, 31 Dec 9999 23:59:59 GMT", nowSecs: now))
            XCTAssertTrue(deleted.delete)
            XCTAssertNil(deleted.expirationDate)
        }
        let boundary = try XCTUnwrap(CookieJar.parseSetCookie(
            "token=new; Max-Age=\(lastHTTPSecond - now)", nowSecs: now))
        XCTAssertEqual(boundary.expirationDate, lastHTTPSecond)
    }

    func testOversizedHTTPYearsAreRejectedBeforeCalendarArithmetic() {
        for year in ["1600", "10000", String(Int64.max - 1), String(Int64.max)] {
            let raw = "Wed, 21 Oct \(year) 07:28:00 GMT"
            XCTAssertNil(CookieJar.parseHTTPDateSecs(raw), raw)
            XCTAssertNil(ChatProtocol.parseRetryAfter(raw, nowSecs: now), raw)
            XCTAssertNil(CookieJar.parseSetCookie("token=new; Expires=\(raw)", nowSecs: now)?.expirationDate)
        }
        XCTAssertEqual(CookieJar.parseHTTPDateSecs("Mon, 01 Jan 1601 00:00:00 GMT"), -11_644_473_600)
        XCTAssertEqual(CookieJar.parseHTTPDateSecs("Fri, 31 Dec 9999 23:59:59 GMT"), lastHTTPSecond)
    }
}
