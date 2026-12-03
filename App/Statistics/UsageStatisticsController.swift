import ApplicationServices
import NextTypedCore
import Foundation

/// The App-side collector for local usage statistics: it accumulates one
/// surface's worth of counters and commits them against the **same fail-closed eligibility proof** the
/// style profile's capture uses. Every arithmetic decision is pure Core (`UsageStatistics`,
/// `TypingRate`, `AcceptedWordCount`); this class is timing, gating and IO.
///
/// **Fail-closed, for the same reason and by the same mechanism.** Keystrokes reach the tap before
/// anything knows what field they landed in, so the batch accumulates optimistically and is committed
/// only once `noteEligibleSurface` — called from the predict path, which is reached only when
/// `AXContextProvider.currentContext()` returned a context *and* the app is enabled — has proved the
/// surface. A password field, window chrome, a disabled app and a paused session never produce that
/// proof, so their keystrokes are **discarded** at the next context switch rather than counted. That is
/// also what makes the figures interpretable: they describe writing on surfaces NextTyped actually
/// works on, which is the only place "keystrokes per minute" and "words accepted" mean the same thing.
///
/// **It does not obey the learning denylist** (`personalizationLearningDisabledBundleIDs`), and that is
/// a decision rather than an oversight. The surprising case the question raises (a password manager
/// appearing in a usage chart) is closed one layer earlier and more strongly: a secure field yields no
/// context, so it never proves eligible and is never recorded at all.
///
/// **There is no on/off switch**, deliberately: the controls the user asked for are *viewable* and
/// *deletable*, both of which the Statistics pane provides, and a per-app row exists only for apps where
/// completions are enabled in the first place.
@MainActor
final class UsageStatisticsController {
    private let store: UsageStatisticsStore

    /// Counters for the field we are in, not yet committed.
    private var pending = UsageBatch()
    /// Set once the predict path proved the current surface produces a real `TypingContext`.
    private var surfaceProvenEligible = false

    /// Monotonic — a wall clock that steps (DST, an NTP correction) must not be able to inflate measured
    /// typing time. The day the batch lands on still comes from the calendar; a rate must not.
    private let clock = ContinuousClock()
    private var lastKeystrokeAt: ContinuousClock.Instant?

    /// Today's accepted words for the menu bar. The ledger mirrors the store's figure for today so an
    /// accept shows at once and is never counted again when its batch commits.
    private var ledger = TodayAcceptedWords()
    private var lastPublishedWords: Int?
    /// Called on the main actor with the figure whenever it changes.
    var onTodayWordsChange: ((Int) -> Void)?

    // MARK: Retention (what share of accepted text still stands later)

    private var retention: AcceptedRetentionLedger
    /// The focused field of each registered accept, by the token the ledger carries. Dropped with the entry.
    private var retentionFields: [Int: AXUIElement] = [:]
    private var nextFieldToken = 0
    /// Bumped by `reset()`, so a check scheduled before it cannot register or resolve afterwards.
    private var retentionGeneration = 0
    private let retentionEpoch: ContinuousClock.Instant
    /// Whether a ghost is on screen, and where the caret stood when it appeared.
    private var ghostVisible = false
    private var ghostPosition: CaretWordPosition?
    /// Today's measured and kept characters, in memory only, for the harness snapshot.
    private(set) var retentionMeasuredToday = 0
    private(set) var retentionKeptToday = 0

    init(store: UsageStatisticsStore) {
        self.store = store
        self.retentionEpoch = clock.now
        var delay = AcceptedRetentionLedger.defaultCheckDelaySeconds
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["NEXTTYPED_RETENTION_CHECK_SECONDS"],
           HarnessEnvironment.isActive, let seconds = Double(raw), seconds > 0 { delay = seconds }
        #endif
        self.retention = AcceptedRetentionLedger(checkDelaySeconds: delay)
    }

    private var nowSeconds: Double {
        let elapsed = retentionEpoch.duration(to: clock.now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
    }

    /// A ghost was painted. Counts one shown ghost per appearance (a window slide or a type-along trim
    /// keeps the same ghost on screen and is not a new one).
    func noteGhostPainted(position: CaretWordPosition?) {
        guard !ghostVisible else { return }
        ghostVisible = true
        ghostPosition = position
        if let position { pending.noteShown(position) }
    }

    /// Nothing is shown any more.
    func noteGhostHidden() {
        ghostVisible = false
    }

    /// The host echoed the accept: read the field's size and the accepted range once, then wait for the
    /// check. `text` is digested at once and not kept.
    private func registerRetention(text: String, characters: Int, position: CaretWordPosition) {
        guard characters > 0, surfaceProvenEligible else { return }
        let acceptedAt = nowSeconds
        let digest = RangeDigest.of(text)
        let lengthUTF16 = text.utf16.count
        let acceptedField = AXFieldReader.focusedElement()
        let generation = retentionGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, generation == self.retentionGeneration,
                  let field = AXFieldReader.focused(),
                  let acceptedField, CFEqual(acceptedField, field.element),
                  let caret = AXFieldReader.caretOffset(of: field.element) else { return }
            let start = caret - lengthUTF16
            // The range right before the caret must hold the accepted text, or the entry is not worth a check.
            guard AXFieldReader.digest(of: field.element, start: start, length: lengthUTF16) == digest else {
                #if DEBUG
                acLog("[stats]: retention range-unpinned of=%d", characters)
                #endif
                return
            }
            self.nextFieldToken += 1
            let token = self.nextFieldToken
            self.retentionFields[token] = field.element
            self.retention.register(PendingRetention(
                fieldToken: token, insertedCharacters: characters, fieldLengthAfterInsert: field.length,
                acceptedAtSeconds: acceptedAt, position: position,
                startUTF16: start, lengthUTF16: lengthUTF16, digest: digest))
            let delay = self.retention.checkDelaySeconds
            try? await Task.sleep(for: .seconds(delay))
            guard generation == self.retentionGeneration else { return }
            self.checkRetention(all: false)
        }
    }

    /// Resolve the entries that are due, or every entry when the focus moved on.
    private func checkRetention(all: Bool) {
        let entries = all ? retention.takeAll() : retention.takeDue(atSeconds: nowSeconds)
        guard !entries.isEmpty else { return }
        var batch = UsageBatch()
        for entry in entries {
            let element = retentionFields.removeValue(forKey: entry.fieldToken)
            let current = element.flatMap { AXFieldReader.length(of: $0) }
            let outcome = AcceptedRetentionLedger.outcome(of: entry, currentFieldLength: current) { start, length in
                element.flatMap { AXFieldReader.digest(of: $0, start: start, length: length) }
            }
            batch.noteRetention(outcome, of: entry)
            #if DEBUG
            switch outcome {
            case .kept(let kept): acLog("[stats]: retention kept=%d of=%d", kept, entry.insertedCharacters)
            case .unknown: acLog("[stats]: retention unknown of=%d", entry.insertedCharacters)
            }
            #endif
        }
        retentionMeasuredToday += batch.measuredCharacters
        retentionKeptToday += batch.keptCharacters
        guard !batch.isEmpty else { return }
        let day = UsageDay.today()
        Task { [store] in
            await store.record(batch, on: day)
            self.refreshShares()
        }
    }

    /// Read the file at app start so the first flush pays no decode.
    func preload() {
        Task { [store] in
            await store.preload()
            let stored = await store.snapshot().acceptedWords(on: UsageDay.today())
            ledger.seed(storedToday: stored)
            publishWords()
            refreshShares()
        }
    }

    /// The two shares over the retained window, kept current for the synchronous diagnostics report.
    private(set) var cachedShares: (kept: Int?, suggested: Int?) = (nil, nil)

    /// Re-read the shares from the store. Called where a batch has just landed, not per keystroke.
    private func refreshShares() {
        Task { [store] in
            let totals = await store.snapshot().totals
            self.cachedShares = (totals.keptSharePercent, totals.suggestedSharePercent)
        }
    }

    /// Today's accepted words as the menu bar shows them.
    var todayWords: Int { ledger.displayed }

    /// Emits the figure if it changed (or has never been emitted).
    func publishWords() {
        let words = ledger.displayed
        guard words != lastPublishedWords else { return }
        lastPublishedWords = words
        onTodayWordsChange?(words)
    }

    /// `NSCalendarDayChanged`: a new day starts at 0.
    func dayChanged() {
        retentionMeasuredToday = 0
        retentionKeptToday = 0
        ledger.startNewDay()
        publishWords()
    }

    // MARK: Collection

    /// A character-producing keystroke seen at the tap. Navigation, deletes and shortcuts are not typing
    /// and are not counted — the rate is meant to describe writing.
    func noteTyped() {
        let now = clock.now
        let gap = lastKeystrokeAt.map { last -> Double in
            let elapsed = last.duration(to: now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
        }
        lastKeystrokeAt = now
        pending.keystrokes += 1
        pending.activeSeconds += TypingRate.activeSeconds(sincePreviousKeystroke: gap)
    }

    /// Words an accept actually inserted (`AcceptedWordCount`, counted at the intercept site so a
    /// correction and a type-along advance cannot be mistaken for one).
    func noteAccepted(words: Int, characters: Int, text: String) {
        guard words > 0 else { return }
        pending.acceptedWords += words
        pending.noteAccept(characters: characters, from: ghostPosition)
        if let ghostPosition { registerRetention(text: text, characters: characters, position: ghostPosition) }
        ledger.noteAccepted(words: words)
        publishWords()
    }

    /// The predict path produced a real context for this surface — the positive eligibility proof, and
    /// the only place a bundle ID enters the statistics.
    func noteEligibleSurface(bundleID: String?) {
        surfaceProvenEligible = true
        ledger.noteEligibleSurface()
        if let bundleID { pending.bundleID = bundleID }
        // Commit here rather than on a keystroke threshold. A predict runs per keystroke anyway, so this
        // is one actor hop against an inference — and it means a quit can only ever lose what has not
        // been typed *and* predicted on, instead of up to a sentence of it.
        flush(force: false)
    }

    /// A context switch (focus change): commit what was written in the field we just left, or discard it
    /// if that field never proved eligible.
    func contextSwitch() {
        checkRetention(all: true)
        ghostVisible = false
        flush(force: true)
        refreshShares()
        surfaceProvenEligible = false
        pending.clear()
        lastKeystrokeAt = nil
        ledger.contextSwitch()
        publishWords()
    }

    /// Ask for a write-through at shutdown. Stated honestly because it is easy to over-trust: nothing
    /// asynchronous is guaranteed to run out of `applicationWillTerminate`, so this is best-effort and
    /// the real protection is the store's short debounce — a quit costs at most the last couple of
    /// seconds of counters, which for a usage counter is the right trade against a write per keystroke.
    func shutdown() {
        flush(force: true)
        Task { [store] in await store.flush() }
    }

    private func flush(force: Bool) {
        guard !pending.isEmpty else { return }
        guard surfaceProvenEligible else {
            // No proof (yet) that this surface is an eligible editable field. Keep accumulating — the
            // proof arrives one predict later and those keystrokes are genuinely this surface's. Only a
            // context switch, which ends the surface's chance to prove itself, discards them.
            guard force else { return }
            #if DEBUG
            acLog("[stats]: discard %d keystrokes (surface never proven eligible)", pending.keystrokes)
            #endif
            pending.clear()
            return
        }
        let batch = pending
        pending.clear()
        // The bundle ID survives the flush: the surface has not changed, only the batch boundary.
        pending.bundleID = batch.bundleID
        let day = UsageDay.today()
        #if DEBUG
        // Not on every batch: with a flush per predict that would be a line per keystroke. An accept is
        // the event worth seeing (it is the figure whose definition is contestable), and a context
        // switch is where a whole field's keystrokes land.
        if batch.acceptedWords > 0 || force {
            acLog("[stats]: record words=%d keys=%d active=%.1fs app=%@",
                  batch.acceptedWords, batch.keystrokes, batch.activeSeconds, batch.bundleID ?? "?")
        }
        #endif
        Task { [store] in await store.record(batch, on: day) }
        ledger.commit()
        publishWords()
    }

    // MARK: The Statistics pane

    func statistics() async -> UsageStatistics {
        await store.snapshot()
    }

    /// Forget everything: the pending batch, the resident copy and the file.
    func reset() async {
        pending.clear()
        retention.clear()
        retentionGeneration += 1
        retentionFields.removeAll()
        retentionMeasuredToday = 0
        retentionKeptToday = 0
        ghostVisible = false
        surfaceProvenEligible = false
        lastKeystrokeAt = nil
        ledger.reset()
        publishWords()
        await store.reset()
        cachedShares = (nil, nil)
    }
}
