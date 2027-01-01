import AppKit
import SQLite3
import XCTest
@testable import toccata_studio

final class ActivityShareTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let original = L10n.language
        L10n.language = .simplifiedChinese
        addTeardownBlock { L10n.language = original }
    }

    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return result
    }

    private func date(_ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    func testCustomRangeUsesSameBoundsAcrossAllSectionsAndGroupsTailWithoutLosingPresses() throws {
        let start = ActivityCalculator.milliseconds(date(20))
        let end = ActivityCalculator.milliseconds(date(22))
        let rows = (0..<8).map { index in
            let stamp = start + Int64(index + 1) * 60_000
            return "INSERT INTO key_events VALUES(\(stamp),\(index),0,NULL,'app.\(index)');"
        }.joined(separator: "\n")
        let url = try database(sql: """
            \(rows)
            INSERT INTO key_events VALUES(\(start - 6_000),49,0,NULL,'excluded.before');
            INSERT INTO key_events VALUES(\(end),49,0,NULL,'excluded.after');
            INSERT INTO key_events VALUES(\(start + 500_000),63,0,NULL,'app.voice');
            INSERT INTO key_events VALUES(\(start + 512_000),63,1,12000,'app.voice');
            """)
        let report = try ActivityShareSnapshot.load(range: .custom(CalendarDateRange(start: date(20), end: date(21), calendar: calendar)),
                                                   now: date(26, hour: 12), calendar: calendar, url: url)
        XCTAssertEqual(report.dateLabel, "2026-10-20 — 2026-10-21")
        XCTAssertEqual(report.filename, "Toccata-活动-2026-10-20_2026-10-21.png")
        XCTAssertEqual(report.activity.keyCount, 9)
        XCTAssertEqual(report.activity.activeMs, 52_000)
        XCTAssertEqual(report.activity.fnMs, 12_000)
        XCTAssertEqual(report.activity.days.map(\.date), [date(20), date(21)])
        XCTAssertEqual(report.activity.days.flatMap(\.buckets).reduce(0) { $0 + $1.keyCount }, 9)
        XCTAssertEqual(report.apps.count, 9)
        let distribution = report.distribution
        XCTAssertEqual(distribution.segments.map(\.id), [.app("app.voice"), .app("app.0"), .app("app.1"), .other])
        XCTAssertEqual(distribution.totalKeys, 9)
        XCTAssertEqual(distribution.totalMs, 52_000)
        XCTAssertEqual(distribution.segments.last?.keyCount, 6)
        XCTAssertEqual(distribution.segments.last?.usageMs, 30_000)
        XCTAssertEqual(report.apps.first?.usageMs, 12_000)
        XCTAssertEqual(report.apps.first?.keyCount, 1)
    }

    func testThirtyDayShareIncludesTheFirstDayAndLabelsBothEnds() throws {
        let start = ActivityCalculator.milliseconds(date(2))
        let url = try database(sql: """
            INSERT INTO key_events VALUES(\(start),49,0,NULL,'app.first');
            INSERT INTO key_events VALUES(\(start - 60_000),4,0,NULL,'app.excluded');
            """)
        let report = try ActivityShareSnapshot.load(range: .lastThirtyDays, now: date(31, hour: 12),
                                                   calendar: calendar, url: url)
        XCTAssertEqual(report.dateLabel, "2026-10-02 — 2026-10-31")
        XCTAssertEqual(report.activity.days.count, 30)
        XCTAssertEqual(report.activity.keyCount, 1)
        XCTAssertEqual(report.apps.map(\.app), ["app.first"])
        XCTAssertEqual(report.series.points.count, 30)
        XCTAssertEqual(report.series.points.first?.keys, 1)
        XCTAssertEqual(report.axisTicks.first?.label, "10/2")
        XCTAssertEqual(report.axisTicks.last?.label, "10/31")
    }

    func testQuarterHourSeriesMatchesKeyboardAndCountsEachTokenComponentOnce() throws {
        let now = date(26, hour: 12)
        let stamp = ActivityCalculator.milliseconds(date(26, hour: 9))
        let url = try database(sql: """
            INSERT INTO key_events VALUES(\(stamp),0,0,NULL,'app.a');
            INSERT INTO key_events VALUES(\(stamp + 3_599_000),3,0,NULL,NULL);
            INSERT INTO key_events VALUES(\(stamp + 3_600_000),49,0,NULL,'app.b');
            """)
        let sample = AIUsage(calls: 1, input: 100, output: 250, cacheRead: 5_000, cacheWrite: 8)
        let codex = AISourceSummary(fiveMinuteBuckets: [stamp: [.unknown: sample], stamp + 2_700_000: [.unknown: sample],
                                              stamp + 14_400_000: [.unknown: sample]], updated: now)
        let claude = AISourceSummary(fiveMinuteBuckets: [stamp + 3_600_000: [.unknown: sample]], updated: now)
        let report = try ActivityShareSnapshot.load(range: .today, now: now, calendar: calendar, url: url,
                                                    summaries: [.codex: codex, .claude: claude])
        let series = report.series
        XCTAssertEqual(series.granularity, .quarterHour)
        XCTAssertEqual(series.granularity.title, L10n.tr("每 15 分钟"))
        XCTAssertEqual(report.axisTicks.map(\.label), ["00:00", "06:00", "12:00", "18:00", "24:00"])
        XCTAssertEqual(report.axisTicks.map(\.position), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(series.points.count, 96)
        let morning = series.points[36...40] // 09:00, 09:15, 09:30, 09:45, 10:00
        XCTAssertEqual(morning.map(\.keys), [1, 0, 0, 1, 1])
        XCTAssertEqual(series.keyCount, report.activity.keyCount)
        XCTAssertEqual(report.distribution.totalKeys, 2)
        XCTAssertEqual(morning.map { $0.usage?.totalTokens }, [5_358, 0, 0, 5_358, 5_358])
        XCTAssertNil(series.points[49].usage)
        XCTAssertEqual(series.totals?.totalTokens, 16_074)
        XCTAssertEqual(series.totals?.calls, 3)
        XCTAssertEqual(series.byTool[.codex]?.calls, 2)
        XCTAssertFalse(series.isAuthorized(by: [.codex]))
    }

    func testMultiDaySeriesIncludesBothEndpointsAndExcludesAdjacentDays() throws {
        let now = date(26, hour: 10)
        let dates = CalendarDateRange(start: date(20), end: date(21), calendar: calendar)
        let sample = AIUsage(calls: 1, output: 37)
        let fiveMinuteBuckets = Dictionary(uniqueKeysWithValues: [date(19, hour: 23), date(20), date(21, hour: 23), date(22)]
            .map { (ActivityCalculator.milliseconds($0), sample) })
        let report = try ActivityShareSnapshot.load(range: .custom(dates), now: now, calendar: calendar,
                                                    url: database(sql: ""),
                                                    summaries: [.kimiCode: AISourceSummary(fiveMinuteBuckets: fiveMinuteBuckets.mapValues { [.unknown: $0] }, updated: now)])
        XCTAssertEqual(report.series.granularity, .day)
        XCTAssertEqual(report.series.points.map { $0.usage?.totalTokens }, [37, 37])
        XCTAssertEqual(report.series.totals?.totalTokens, 74)
        XCTAssertEqual(report.axisTicks.map(\.label), ["10/20", "10/21"])
        XCTAssertEqual(report.axisTicks.map(\.position), [0.25, 0.75])
    }

    func testLocalClockTicksReflectRepeatedHourAndSyncedEmptySource() throws {
        var local = calendar
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 11, day: 2)))
        let report = try ActivityShareSnapshot.load(range: .yesterday, now: now, calendar: local,
                                                    url: database(sql: ""),
                                                    summaries: [.codex: AISourceSummary(updated: now)])
        XCTAssertEqual(report.series.points.count, 100)
        XCTAssertEqual(report.axisTicks[1].label, "06:00")
        XCTAssertEqual(report.axisTicks[1].position, 7.0 / 25, accuracy: 0.0001)
        XCTAssertEqual(report.series.totals, AIUsage())
    }

    func testYesterdayAndSingleDayIncludeEmptyDaysWithoutInventingApps() throws {
        let url = try database(sql: "")
        let report = try ActivityShareSnapshot.load(range: .yesterday, now: date(26, hour: 12), calendar: calendar, url: url)
        XCTAssertEqual(report.dateLabel, "2026-10-25")
        XCTAssertEqual(report.filename, "Toccata-活动-2026-10-25.png")
        XCTAssertEqual(report.activity.days.count, 1)
        XCTAssertEqual(report.activity.days[0].buckets.count, 96)
        XCTAssertEqual(report.activity.keyCount, 0)
        XCTAssertTrue(report.apps.isEmpty)
        XCTAssertNil(report.series.totals)
        XCTAssertTrue(report.series.byTool.isEmpty)
    }

    func testTodayIsCappedAtSnapshotTimeAndDoesNotChangeAfterLoading() throws {
        let now = date(26, hour: 12)
        let stamp = ActivityCalculator.milliseconds(now)
        let url = try database(sql: """
            INSERT INTO key_events VALUES(\(stamp - 2000),49,0,NULL,'app.current');
            INSERT INTO key_events VALUES(\(stamp + 1000),14,0,NULL,'app.future');
            """)
        let report = try ActivityShareSnapshot.load(range: .today, now: now, calendar: calendar, url: url)
        XCTAssertEqual(report.activity.activeMs, 2000)
        XCTAssertEqual(report.activity.keyCounts, [49: 1])
        XCTAssertEqual(report.apps.map(\.app), ["app.current"])
        XCTAssertEqual(report.apps.first?.usageMs, 2000)
        // Re-reading later cannot mutate the already frozen preview.
        _ = try ActivityShareSnapshot.load(range: .today, now: now.addingTimeInterval(10), calendar: calendar, url: url)
        XCTAssertEqual(report.activity.keyCount, 1)
    }

    func testReadErrorsAreNotExportedAsZeroActivity() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try ActivityShareSnapshot.load(range: .today, url: missing))
        let url = try database(sql: "DROP TABLE key_events;")
        XCTAssertThrowsError(try ActivityShareSnapshot.load(range: .today, url: url))
    }

    @MainActor
    func testPNGRenderCopyAndSaveUseIdenticalImageData() async throws {
        _ = NSApplication.shared
        let url = try database(sql: "")
        let now = date(26, hour: 12)
        let stamp = ActivityCalculator.milliseconds(date(26, hour: 9))
        let source = AISourceSummary(fiveMinuteBuckets: [stamp: [.unknown: AIUsage(calls: 1, output: 10)]], updated: now)
        let allTools = Dictionary(uniqueKeysWithValues: AIHarness.allCases.map { ($0, source) })
        let report = try ActivityShareSnapshot.load(range: .today, now: now, calendar: calendar, url: url,
                                                    summaries: allTools)
        XCTAssertEqual(Set(report.series.byTool.keys), Set(AIHarness.allCases))
        let rendered = try await ActivityShareImage.render(report: report, identities: [:])
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: rendered.png))
        XCTAssertEqual(bitmap.pixelsWide, 1440)
        XCTAssertGreaterThan(bitmap.pixelsHigh, 1500)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try rendered.copy(to: board)
        XCTAssertEqual(board.data(forType: .png), rendered.png)
        XCTAssertNotNil(NSImage(pasteboard: board))
        let destination = url.deletingLastPathComponent().appendingPathComponent(report.filename)
        try rendered.save(to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), rendered.png)
        XCTAssertThrowsError(try rendered.save(to: url.appendingPathComponent("invalid.png")))
    }

    private func database(sql: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ActivityShare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.sqlite")
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let database = try XCTUnwrap(handle)
        defer { sqlite3_close(database) }
        let statement = "CREATE TABLE key_events(ts_ms INTEGER, keycode INTEGER, kind INTEGER, hold_ms INTEGER, app TEXT);\n" + sql
        guard sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "ActivityShareTests", code: 1)
        }
        return url
    }
}
