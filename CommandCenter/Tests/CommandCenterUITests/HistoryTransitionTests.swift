import CommandCenterCore
import CommandCenterUI
import Darwin
import Foundation
import Testing

@MainActor
struct HistoryTransitionTests {
    @Test func enteringReviewCancelsPendingSignalsAndReturningToLiveRestoresLogStream() throws {
        let suite = "CommandCenter.HistoryTransitionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CommandCenterStore(userDefaults: defaults)
        let now = Date()
        store.recordTelemetrySampleForTesting(SystemTelemetrySnapshot(timestamp: now))
        store.requestSignal(pid: 4242, signal: SIGTERM, label: "Quit")
        #expect(store.pendingKillPID == 4242)
        store.selectNearestHistorySample(to: now)
        #expect(store.pendingKillPID == nil)
        #expect(store.isReviewingHistory)
        store.requestSignal(pid: 4242, signal: SIGTERM, label: "Quit")
        #expect(store.pendingKillPID == nil)
        store.viewLogsAround(timestamp: now)
        #expect(store.logTimeWindowFilter != nil)
        store.returnToLive()
        #expect(store.logTimeWindowFilter == nil)
        #expect(store.logAutoScroll)
        store.selectNearestHistorySample(to: now)
        store.activeSection = .processes
        #expect(!store.isReviewingHistory)
    }

    @Test func logTimeWindowHandlesOffsetsAndFractionalSecondsAcrossMidnight() throws {
        let start = try #require(LogStreamParser.parseTimestampDate("2026-12-19 23:59:59+0000"))
        let later = try #require(LogStreamParser.parseTimestampDate("2026-12-20 01:00:00.500000+0100"))
        #expect(abs(later.timeIntervalSince(start) - 1.5) < 0.001)
        #expect(LogStreamParser.parseTimestampDate("not a timestamp") == nil)
    }
}
