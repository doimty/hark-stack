import XCTest
@testable import HarkStack

final class QuotaParsingTests: XCTestCase {
    func testOversizedRemainingFromJSONIsUnavailableInsteadOfTrapping() throws {
        // These are valid JSON numbers, but cannot be converted to a Swift Int.
        for raw in ["1e100", "-1e100", "9223372036854775808"] {
            let data = Data("{\"remaining\":\(raw)}".utf8)
            let node = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertNil(AccountStatusService.parseBillingSummary(node), raw)
        }
        for remaining in [Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude,
                          Double(Int.max)] {
            XCTAssertNil(AccountStatusService.parseBillingSummary(["remaining": remaining]))
        }
    }

    func testNonfiniteAndBooleanAmountsCannotBecomeQuota() throws {
        let invalid: [Any] = [true, false, Double.nan, Double.infinity, -Double.infinity]
        for value in invalid {
            XCTAssertNil(JSONValue.double(value))
            XCTAssertNil(AccountStatusService.parseBillingSummary(["remaining": value]))
            XCTAssertNil(AccountStatusService.parseBillingSummary([
                "meters": ["harkTokens": ["dailyLimit": 100, "dailyUsed": value]],
            ]))
        }
        let invalidJSON = Data("{\"remaining\":true,\"total\":true}".utf8)
        let node = try XCTUnwrap(try JSONSerialization.jsonObject(with: invalidJSON) as? [String: Any])
        XCTAssertNil(AccountStatusService.parseBillingSummary(node))
        XCTAssertEqual(JSONValue.double(NSNumber(value: 1)), 1)
        XCTAssertEqual(JSONValue.double(0), 0)
    }

    func testValidRemainingRoundsAndPreservesPlanName() {
        for (input, expected) in [(0.0, "剩余 0"), (12.6, "剩余 13"), (12.4, "剩余 12"),
                                  (1_000_000_000.0, "剩余 1000000000")] {
            let parsed = AccountStatusService.parseBillingSummary([
                "credits": ["remaining": input, "planName": "Hark Pro"],
            ])
            XCTAssertEqual(parsed?.2.planLabel, "Hark Pro")
            XCTAssertEqual(parsed?.2.planValue, expected)
            XCTAssertNil(parsed?.2.planUsedPercent)
            XCTAssertNil(parsed?.1)
        }
    }

    func testExtremeRatiosClampAndValidMonthlyMeterSurvivesInvalidDailyMeter() {
        let huge = AccountStatusService.parseBillingSummary([
            "total": Double.leastNormalMagnitude, "used": Double.greatestFiniteMagnitude,
        ])
        XCTAssertEqual(huge?.2.planUsedPercent, 100)
        XCTAssertEqual(huge?.1, 0)
        let node: [String: Any] = [
            "plan": "Hark Pro", "meters": ["harkTokens": [
                "dailyLimit": 100, "dailyUsed": Double.infinity,
                "poolLimit": 1000, "poolUsed": 180,
            ]],
        ]
        let monthly = AccountStatusService.parseBillingSummary(node)
        XCTAssertEqual(monthly?.2.planLabel, "Pro · 每月")
        XCTAssertEqual(monthly?.2.planUsedPercent, 18)
        XCTAssertEqual(monthly?.1, 82)
    }
}
