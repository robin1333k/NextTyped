import Foundation
import Testing
@testable import NextTypedCore

@Suite("LifecycleLog")
struct LifecycleLogTests {
    static let t0 = Date(timeIntervalSince1970: 1_795_000_000)  // 2026-11-18T11:06:40Z

    @Test func formatsOneLinePerEvent() {
        let e = LifecycleEntry(date: Self.t0, pid: 412, event: .launch, detail: .build("42"))
        #expect(e.line == "2026-11-18T11:06:40Z pid=412 event=launch detail=build-42")
        let q = LifecycleEntry(date: Self.t0, pid: 412, event: .quit, detail: .quit(.shutdown))
        #expect(q.line == "2026-11-18T11:06:40Z pid=412 event=quit detail=shutdown")
    }

    @Test func aBuildIdWithLettersIsNotCopied() {
        #expect(LifecycleDetail.build("my secret").token == "build-invalid")
    }

    @Test func readsALineBack() {
        let e = LifecycleEntry(line: "2026-11-18T11:06:40Z pid=7 event=signal detail=sigterm")
        #expect(e == LifecycleEntry(date: Self.t0, pid: 7, event: .signal, detail: .sigterm))
    }

    @Test func rejectsLinesWithFreeText() {
        #expect(LifecycleEntry(line: "2026-11-18T11:06:40Z pid=7 event=signal detail=hello world") == nil)
        #expect(LifecycleEntry(line: "2026-11-18T11:06:40Z pid=7 event=typed detail=ok") == nil)
        #expect(LifecycleEntry(line: "the user typed zqxsentinel42") == nil)
        #expect(LifecycleEntry(line: "2026-11-18T11:06:40Z pid=7 event=quit detail=Secret") == nil)
    }

    @Test func rotatesOnlyWhenTheCapWouldBePassed() {
        #expect(!LifecycleLog.shouldRotate(currentBytes: 0, appendingBytes: 70))
        #expect(!LifecycleLog.shouldRotate(currentBytes: 99_930, appendingBytes: 70))
        #expect(LifecycleLog.shouldRotate(currentBytes: 99_931, appendingBytes: 70))
    }

    @Test func aFirstRunHasNoFindings() {
        #expect(LifecycleLog.startupFindings(previousLast: nil, newestCrashReport: nil).isEmpty)
    }

    @Test func aPreviousQuitIsClean() {
        let last = LifecycleEntry(date: Self.t0, pid: 1, event: .quit, detail: .quit(.user))
        #expect(LifecycleLog.startupFindings(previousLast: last, newestCrashReport: nil).isEmpty)
    }

    @Test func aPreviousRunThatEndedOnSleepIsUnclean() {
        let last = LifecycleEntry(date: Self.t0, pid: 1, event: .sleep, detail: .none)
        let found = LifecycleLog.startupFindings(previousLast: last, newestCrashReport: nil)
        #expect(found.count == 1)
        #expect(found[0].0 == .uncleanPreviousExit)
        #expect(found[0].1 == .after(.sleep))
        #expect(found[0].1.token == "after-sleep")
    }

    @Test func aNewerCrashReportAddsACrashRestart() {
        let last = LifecycleEntry(date: Self.t0, pid: 1, event: .wake, detail: .none)
        let newer = LifecycleLog.startupFindings(previousLast: last, newestCrashReport: Self.t0.addingTimeInterval(5))
        #expect(newer.map(\.0) == [.uncleanPreviousExit, .crashRestart])
        let older = LifecycleLog.startupFindings(previousLast: last, newestCrashReport: Self.t0.addingTimeInterval(-5))
        #expect(older.map(\.0) == [.uncleanPreviousExit])
    }

    @Test func lastEntrySkipsGarbageAtTheEnd() {
        let text = "2026-11-18T11:06:40Z pid=1 event=launch detail=build-1\nnot a line\n"
        #expect(LifecycleLog.lastEntry(in: text)?.event == .launch)
        #expect(LifecycleLog.lastEntry(in: "") == nil)
    }

    @Test func recentEntriesSpanBothFilesAndKeepTheNewest() {
        func l(_ n: Int) -> String {
            LifecycleEntry(date: Self.t0.addingTimeInterval(Double(n)), pid: 1, event: .wake, detail: .none).line
        }
        let older = (0..<30).map(l).joined(separator: "\n")
        let current = (30..<60).map(l).joined(separator: "\n") + "\nfree text here"
        let got = LifecycleLog.recentEntries(older: older, current: current)
        #expect(got.count == 50)
        #expect(got.first?.date == Self.t0.addingTimeInterval(10))
        #expect(got.last?.date == Self.t0.addingTimeInterval(59))
    }

    @Test func quitReasonFollowsTheStrongestSignal() {
        func r(_ u: Bool = false, _ p: Bool = false, _ q: Bool = false, _ a: UInt32? = nil) -> LifecycleQuitReason {
            .resolve(updateInProgress: u, powerOffNotified: p, userChoseQuit: q, appleEventReason: a)
        }
        let rlgo: UInt32 = 0x726C676F, rsdn: UInt32 = 0x7273646E
        #expect(r(true, true, true) == .update)
        #expect(r(false, true) == .shutdown)
        #expect(r(false, false, true, rlgo) == .logout)
        #expect(r(false, false, false, rsdn) == .shutdown)
        #expect(r(false, false, true) == .user)
        #expect(r() == .unknown)
    }
}
