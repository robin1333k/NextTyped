import Foundation
import Testing
@testable import NextTypedCore

@Suite("DiagnosticsReport")
struct DiagnosticsReportTests {
    static func fixed(settings: DiagnosticsReport.Settings = .init(),
                      crash: DiagnosticsReport.LastCrash? = nil,
                      tally: [DiagnosticsTagTally.Entry] = [],
                      latency: [LatencySummary] = []) -> DiagnosticsReport {
        DiagnosticsReport(
            exportedAt: "2026-10-29 14:05",
            appVersion: .version("1.0"), appBuild: .version("42"),
            system: .init(macOSVersion: .version("27.2"), chip: .chip("Apple M3 Pro"), memoryGB: 36, freeDiskGB: 120),
            signing: .developer, accessibility: .granted, screenRecording: .notAsked,
            model: .init(name: .modelName("/Users/someone/Models/Qwen3.5-4B-Base-MLX-6bit"), source: .local,
                         load: .loaded, tier: .flushed, unloadAfterIdle: .automatic),
            settings: settings, lastCrash: crash, tally: tally, latency: latency)
    }

    @Test func usageSharesRenderAsWholePercents() {
        var r = Self.fixed()
        r.keptSharePercent = 82
        r.suggestedSharePercent = 14
        let text = r.render()
        #expect(text.contains("Kept after 30 s: 82 %"))
        #expect(text.contains("Share of text from suggestions: 14 %"))
    }

    @Test func missingUsageSharesRenderAsNotMeasured() {
        let text = Self.fixed().render()
        #expect(text.contains("Kept after 30 s: not measured"))
        #expect(text.contains("Share of text from suggestions: none"))
    }

    @Test func rendersTheExpectedText() {
        var s = DiagnosticsReport.Settings()
        s.completionLength = .long
        s.appOverrideCount = 2
        let tally: [DiagnosticsTagTally.Entry] = [
            .init(event: .known(.gate, "rtl-text"), count: 4),
            .init(event: .other, count: 7),
        ]
        let text = Self.fixed(settings: s, crash: .init(date: "2026-10-27", exceptionType: "EXC_BAD_ACCESS"),
                              tally: tally,
                              latency: [LatencySummary(series: LatencySeries(kind: .fullDecode, length: .long),
                                                       p50: 310, p90: 540, count: 12)]).render()
        let expected = """
        NextTyped diagnostics report, exported 2026-10-29 14:05

        App
        App version: 1.0
        Build: 42
        Signing: developer

        System
        macOS: 27.2
        Chip: Apple M3 Pro
        Memory: 36 GB
        Free disk: 120 GB

        Permissions
        Accessibility: granted
        Screen Recording: not asked

        Model
        Name: Qwen3.5-4B-Base-MLX-6bit
        Source: local
        Load state: loaded
        Residency: flushed
        modelUnloadAfterIdle: automatic

        Settings
        globallyEnabled: on
        appOverrides: 2 (changed)
        appDefaultMode: everywhere
        showMenuBarIcon: on
        completionLength: long (changed)
        trailingPunctuation: bothShortcuts
        windowContextEnabled: on
        screenOCREnabled: off
        personalization: off
        snapshotReuseEnabled: on
        midTextCompletionEnabled: off
        spellingVariant: off
        launchAtLogin: off

        Last crash
        Date: 2026-10-27
        Exception: EXC_BAD_ACCESS

        Usage
        Kept after 30 s: not measured
        Share of text from suggestions: none

        Status counts
        gate rtl-text 4
        other 7

        Latency (ms, since launch)
        full-decode.long p50=310 p90=540 n=12

        Lifecycle (last 50 lines)
        none

        This report holds no text you typed and no personalization data.

        """
        #expect(text == expected)
    }

    @Test func noCrashAndNoCountsRenderNone() {
        let text = Self.fixed().render()
        #expect(text.contains("Last crash\nnone\n"))
        #expect(text.contains("Status counts\nnone\n"))
        #expect(text.contains("Latency (ms, since launch)\nnone\n"))
    }

    @Test func lifecycleLinesAreListedOldestFirst() {
        let t = Date(timeIntervalSince1970: 1_795_000_000)
        var r = Self.fixed()
        r.lifecycle = [
            LifecycleEntry(date: t, pid: 9, event: .launch, detail: .build("42")),
            LifecycleEntry(date: t.addingTimeInterval(60), pid: 9, event: .signal, detail: .sigterm),
        ]
        let expected = "Lifecycle (last 50 lines)\n"
            + "2026-11-18T11:06:40Z pid=9 event=launch detail=build-42\n"
            + "2026-11-18T11:07:40Z pid=9 event=signal detail=sigterm\n\n"
        #expect(r.render().contains(expected))
    }

    @Test func aTypedWordInTheLifecycleFileNeverReachesTheReport() {
        let text = "2026-11-18T11:06:40Z pid=9 event=launch detail=build-42\nzqxsentinel42\n"
            + "2026-11-18T11:06:41Z pid=9 event=quit detail=Zqxsentinel42\n"
        var r = Self.fixed()
        r.lifecycle = LifecycleLog.recentEntries(older: "", current: text)
        #expect(r.lifecycle.count == 1)
        #expect(!r.render().contains("zqxsentinel42"))
    }

    @Test func changedMarkerOnlyOnDeviatingValues() {
        var s = DiagnosticsReport.Settings()
        s.screenOCREnabled = true
        s.globallyEnabled = false
        let text = Self.fixed(settings: s).render()
        #expect(text.contains("screenOCREnabled: on (changed)\n"))
        #expect(text.contains("globallyEnabled: off (changed)\n"))
        #expect(text.contains("showMenuBarIcon: on\n"))
    }

    @Test func snapshotReuseIsOnByDefaultAndOffIsMarkedChanged() {
        #expect(Self.fixed().render().contains("snapshotReuseEnabled: on\n"))
        var s = DiagnosticsReport.Settings()
        s.snapshotReuseEnabled = false
        #expect(Self.fixed(settings: s).render().contains("snapshotReuseEnabled: off (changed)\n"))
    }

    @Test func wholeGBRoundsToNearest() {
        #expect(DiagnosticsReport.wholeGB(bytes: 120_400_000_000) == 120)
        #expect(DiagnosticsReport.wholeGB(bytes: 120_600_000_000) == 121)
    }
}
