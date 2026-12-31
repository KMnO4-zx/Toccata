import XCTest
@testable import toccata_studio

final class AppUsageDistributionTests: XCTestCase {
    func testAllAppsContributeEvenBeyondTheOldTwentyAppLimit() throws {
        let apps = (1...25).map { AppRank(app: "app.\($0)", usageMs: Int64($0), keyCount: 2) }
        let distribution = AppUsageDistribution(apps: apps)
        XCTAssertEqual(distribution.totalMs, 325)
        XCTAssertEqual(distribution.totalKeys, 50)
        XCTAssertEqual(distribution.segments.map(\.id), [
            .app("app.25"), .app("app.24"), .app("app.23"), .app("app.22"), .app("app.21"), .other
        ])
        XCTAssertEqual(distribution.others.map(\.app), (1...20).reversed().map { "app.\($0)" })
        let other = try XCTUnwrap(distribution.segments.last)
        XCTAssertEqual(other.usageMs, 210)
        XCTAssertEqual(other.keyCount, 40)
        XCTAssertEqual(other.start, 115.0 / 325)
        XCTAssertEqual(other.fraction, 210.0 / 325)
    }

    func testSixAppsStaySeparateAndEqualDurationsUseBundleOrder() {
        let apps = ["f", "b", "a", "d", "e", "c"].map { AppRank(app: $0, usageMs: 10, keyCount: 1) }
        let distribution = AppUsageDistribution(apps: apps)
        XCTAssertTrue(distribution.others.isEmpty)
        XCTAssertEqual(distribution.segments.map(\.id), [.app("a"), .app("b"), .app("c"), .app("d"), .app("e"), .app("f")])
    }

    func testZeroDurationsPreserveKeysWithoutGivingThemWidth() {
        let zero = AppRank(app: "zero", usageMs: 0, keyCount: 9)
        let distribution = AppUsageDistribution(apps: [zero, AppRank(app: "active", usageMs: 500, keyCount: 1)])
        XCTAssertEqual(distribution.totalKeys, 10)
        XCTAssertEqual(distribution.segments.map(\.fraction), [1, 0])
        XCTAssertEqual(distribution.segments.map(\.start), [0, 1])
        XCTAssertEqual(AppUsageDistribution(apps: [zero]).segments, [
            .init(id: .app("zero"), usageMs: 0, keyCount: 9, start: 0, fraction: 0)
        ])
    }

    func testEmptyAndSingleApp() {
        let empty = AppUsageDistribution(apps: [])
        XCTAssertTrue(empty.segments.isEmpty)
        XCTAssertTrue(empty.others.isEmpty)
        let single = AppUsageDistribution(apps: [AppRank(app: "other", usageMs: 123, keyCount: 4)])
        XCTAssertEqual(single.segments, [.init(id: .app("other"), usageMs: 123, keyCount: 4, start: 0, fraction: 1)])
    }

    func testTinyNonzeroSharesStayDistinctFromZeroAndOneHundredPercent() {
        let apps = [AppRank(app: "large", usageMs: 9_999, keyCount: 1),
                    AppRank(app: "tiny", usageMs: 1, keyCount: 1),
                    AppRank(app: "zero", usageMs: 0, keyCount: 1)]
        XCTAssertEqual(AppUsageDistribution(apps: apps).segments.map(\.percentage), [">99.9%", "<0.1%", "0%"])
        XCTAssertEqual(AppUsageDistribution(apps: [apps[0]]).segments.first?.percentage, "100%")
    }
}
