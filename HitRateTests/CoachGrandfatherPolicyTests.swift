import XCTest
@testable import HitRate

final class CoachGrandfatherPolicyTests: XCTestCase {
    private let cutoff = CoachGrandfatherPolicy.paidEraEnd
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func qualifies(_ version: String, _ purchased: Date) -> Bool {
        CoachGrandfatherPolicy.qualifies(originalAppVersion: version, originalPurchaseDate: purchased)
    }

    func testCutoffIsJustAfterThePriceWentFree() {
        XCTAssertEqual(cutoff, date("2026-12-29T00:00:00Z"))
    }

    func testBuildsBelow41QualifyWhateverTheDate() {
        for build in [1, 35, 36, 40] {
            XCTAssertTrue(qualifies(String(build), date("2026-08-01T00:00:00Z")), "build \(build)")
            XCTAssertTrue(qualifies(String(build), date("2027-06-01T00:00:00Z")), "build \(build)")
        }
    }

    func testBuyersOfLaterPaidBuildsQualify() {
        for build in [41, 46, 47, 48] {
            XCTAssertTrue(qualifies(String(build), date("2026-12-10T00:00:00Z")), "build \(build)")
            XCTAssertTrue(qualifies(String(build), cutoff.addingTimeInterval(-1)), "build \(build)")
        }
    }

    func testFreeDownloadsDoNotQualify() {
        for build in [47, 48, 49, 100] {
            XCTAssertFalse(qualifies(String(build), cutoff), "build \(build)")
            XCTAssertFalse(qualifies(String(build), date("2027-02-01T00:00:00Z")), "build \(build)")
        }
    }

    func testSandboxAndReviewNeverQualifyDespiteOldPurchaseDate() {
        XCTAssertFalse(qualifies("1.0", date("2013-08-01T07:00:00Z")))
    }

    func testNonNumericOriginalVersionNeverQualifies() {
        for version in ["", "1.8", "abc"] {
            XCTAssertFalse(qualifies(version, date("2026-08-01T00:00:00Z")), version)
        }
    }
}
