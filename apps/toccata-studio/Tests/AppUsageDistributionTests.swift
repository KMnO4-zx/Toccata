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

    func testShareBarsKeepDurationOrderAndFoldTheSameAppsIntoOther() {
        let apps = [
            AppRank(app: "ChatGPT", usageMs: 30 * 60_000, keyCount: 3_000),
            AppRank(app: "Code", usageMs: 60 * 60_000, keyCount: 6_000),
            AppRank(app: "WeChat", usageMs: 45 * 60_000, keyCount: 2_400),
            AppRank(app: "Safari", usageMs: 9 * 60_000, keyCount: 210),
            AppRank(app: "Notes", usageMs: 6 * 60_000, keyCount: 390)
        ]
        let distribution = AppUsageDistribution(apps: apps, capacity: 4)
        XCTAssertEqual(distribution.segments.map(\.id), [.app("Code"), .app("WeChat"), .app("ChatGPT"), .other])
        XCTAssertEqual(distribution.segments.map(\.fraction), [0.4, 0.3, 0.2, 0.1])
        XCTAssertEqual(distribution.segments.map(distribution.keyFraction(for:)), [0.5, 0.2, 0.25, 0.05])
        XCTAssertEqual(distribution.others.map(\.app), ["Safari", "Notes"])
        XCTAssertEqual(distribution.segments.last?.keyCount, 600)
        let four = AppUsageDistribution(apps: Array(apps.prefix(4)), capacity: 4)
        XCTAssertTrue(four.others.isEmpty)
        XCTAssertEqual(four.segments.last?.id, .app("Safari"))
    }

    func testShareBarsHandleMissingTimeOrPressesIndependently() {
        let onlyKeys = AppUsageDistribution(apps: [AppRank(app: "A", usageMs: 0, keyCount: 9)], capacity: 4)
        XCTAssertEqual(onlyKeys.segments.map(\.fraction), [0])
        XCTAssertEqual(onlyKeys.segments.map(onlyKeys.keyFraction(for:)), [1])
        let onlyTime = AppUsageDistribution(apps: [AppRank(app: "B", usageMs: 9, keyCount: 0)], capacity: 4)
        XCTAssertEqual(onlyTime.segments.map(\.fraction), [1])
        XCTAssertEqual(onlyTime.segments.map(onlyTime.keyFraction(for:)), [0])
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
