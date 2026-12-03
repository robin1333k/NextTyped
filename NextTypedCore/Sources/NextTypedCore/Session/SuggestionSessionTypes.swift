/// The value types of the `SuggestionSession` reducer's interface: the **events** the App feeds in, the
/// **effects** the App interprets, and the **presentation** the App paints. Semantic payloads only — no
/// pixels, no AX types, no clock crosses this seam, so the whole suggestion-decision policy is pure and
/// unit-testable with no running app.

/// What the reducer wants shown for the focused context. The App fetches caret geometry and decides
/// inline-vs-bubble/wrap; the reducer only says *what* (correction › continuation › nothing).
public enum Presentation: Equatable, Sendable {
    /// Paint this continuation ghost.
    case continuation(ContinuationGhost)
    /// Paint this correction (prefix-diff strike + green fix).
    case correction(Correction)
    /// Nothing on screen.
    case none
}

/// The continuation half of a `Presentation`: the text to paint, plus the one fact the App needs to
/// paint it *honestly* — whether accepting will consume the space immediately before the caret. A
/// ghost that will eat that space must be drawn one space-width further left, or the preview reads
/// `Winter . Es` while `Tab` produces `Winter. Es`.
///
/// It rides **inside** `Presentation` rather than beside it as a second session getter, because the
/// App's re-paint guard (`session.currentPresentation == presentation` after the caret `await`) is
/// what keeps a paint from resurrecting superseded state — a fact carried outside the value it
/// guards would not be covered by it.
///
/// `ExpressibleByStringLiteral` so `.continuation("…")` still constructs and pattern-matches the
/// ordinary insert-only ghost: that is the case in every existing call site and assertion, and
/// spelling `consumesPrecedingSpace: false` at each of them would bury the one place it is true.
public struct ContinuationGhost: Equatable, Sendable, ExpressibleByStringLiteral {
    public var text: String
    /// Accepting replaces the character before the caret (a space) rather than inserting after it.
    public var consumesPrecedingSpace: Bool

    public init(_ text: String, consumesPrecedingSpace: Bool = false) {
        self.text = text
        self.consumesPrecedingSpace = consumesPrecedingSpace
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }
}

/// The `Double`/`Bool` caret facts the gates need — carried across the App→Core seam in `.contextReady`
/// so no AX type (`CaretInfo`, `CGRect`) leaks into the pure reducer. Currently just the "is there host
/// text to the right of the caret on this line" signal the mid-text (FIM) gate keys on.
public struct CaretFacts: Equatable, Sendable {
    /// True when visible host text sits immediately right of the caret on the same line — inline ghost
    /// would paint over it. Until FIM is wired, a caret-move suggestion is suppressed when this is true.
    public var hasTextToRight: Bool

    public init(hasTextToRight: Bool) {
        self.hasTextToRight = hasTextToRight
    }
}

/// Events the App translates from tap/AX/async callbacks and feeds to `SuggestionSession.handle`
/// (the synchronous `Tab`/`⌥Tab`/`Esc` verdict goes through `interceptKey` instead — it must return a
/// `TapDecision`). `.contextReady`/`.predictionArrived` are the two-phase async-prediction re-entries:
/// the App's single cancelable predict Task fetches context+caret then dispatches `.contextReady`
/// (gates + redundancy run), and — if that asks for inference — spell-checks + predicts then dispatches
/// `.predictionArrived` (value-gate + `setContinuation` run). Cancel-checked around each await App-side,
/// so a superseded pipeline never dispatches a stale event and the reducer needs no stale-guard.
public enum Event: Equatable, Sendable {
    /// A text-producing keystroke (the typed string). Lifts the Esc mute; smart-advances or re-infers.
    case typed(String)
    /// Pure keyboard navigation OR a delete moved/shrank the text under the caret (no character typed).
    case caretMove
    /// A mouse click moved the caret. AX selection-changed doesn't fire for clicks in some apps, so the
    /// tap drives this directly.
    case pointer
    /// A ⌘⇧3/4/5 screenshot shortcut — arm a brief window so the capture-selection drag can't dismiss.
    case screenshotShortcut
    /// The App's 12 s screenshot-disarm timer elapsed.
    case screenshotDisarmExpired
    /// An AX selection-changed echo from OUR own insert (`Tab`-accept) or a SmartAdvance type-along
    /// host insert settled — re-render the remaining ghost in place, or refill the next at the new caret.
    case hostEcho
    /// What the host holds after a `Tab` accept's echo (answer to `.verifyAcceptLanding` with a
    /// `verdictGeneration`, which it carries back). A missing or diverged landing restores the buffer and
    /// gives the `Tab` back. A verdict for an earlier `Tab` than the one awaiting it is dropped.
    case acceptLandingChecked(AcceptLandingOutcome, generation: Int)
    /// The clock of `.scheduleLandingTimeout` ran out before the host echoed a `Tab` accept.
    case acceptLandingTimedOut(generation: Int)
    /// Focus moved to a different field/window — a fresh context.
    case focusChanged
    /// Phase 1 of the predict pipeline: context + caret facts are ready. `context == nil` means no usable
    /// context (AX gave nothing, or the app is policy-disabled) → the cannot-predict clear. `caret == nil`
    /// means AX exposed no caret geometry (treated as "text to the right" by the proactive gate, matching
    /// the prior `caret?.hasTextToRight == false` rule).
    ///
    /// `rejection` says why `context` is `nil`; the reducer logs it as `no-context reason=` (`app-off`
    /// stays silent, because `ContextAssembler` already logged its own `[gate]: app-off` line).
    case contextReady(TypingContext?, caret: CaretFacts?, trigger: SuggestionTrigger,
                      rejection: ContextRejection? = nil)
    /// Phase 2 of the predict pipeline: inference (+ optional spell-fix) landed.
    case predictionArrived(Suggestion, Correction?)
    /// The spell check suspects a typo at the caret: no predict ran. The reducer shows no
    /// continuation, keeps the correction, and logs `[gate]: typo-suspected`.
    case typoSuspected(Correction?)
    /// First-paint streaming: the first words of a decode that is still running. Painted through the
    /// same shaping as `.predictionArrived`; the full decode follows as `.predictionArrived` and
    /// extends the buffer past whatever the user took off the early ghost in between.
    case firstWordsArrived(Suggestion, Correction?)
    /// The App cancelled the pending predict run on its own, outside a `.cancelInFlight` effect (a
    /// scroll or zoom reuses the single slot for its reposition task). No full decode follows, so an
    /// early paint of that run stops waiting for one.
    case runCancelled
    /// The pause toggle flipped. Pausing cancels in-flight work and clears; un-pausing just resumes.
    case setPaused(Bool)
    /// A timed pause ran out. Unpauses without scheduling a predict: an expiring timer shows nothing,
    /// only an explicit resume regenerates.
    case pauseExpired
    /// The mid-text-completion (FIM) toggle flipped in Settings (opt-in, default **off**). It changes
    /// which model a mid-text caret would route to, so a flip tears down anything currently showing
    /// rather than leaving a ghost the other path produced.
    case setFIMEnabled(Bool)
    /// The English spelling variant changed in Settings (CT-20, default **off**). The buffer the ghost
    /// is cut from was already rewritten for the old variant, so a flip tears down what is showing
    /// and the redundancy cache is dropped, so the next keystroke or caret move predicts again in the new one.
    case setSpellingVariant(SpellingVariant)
    /// "Suggest emoji after a colon" changed in Settings (default **on**). Off, a `:fragment` is
    /// never looked up and goes to the normal continuation path; what is showing is torn down.
    case setEmojiSuggestions(Bool)
    /// "Complete the word I am typing" changed in Settings (default **on**). Off, a caret that
    /// touches a word gets no continuation (`[gate]: mid-word-off`); the spell correction stays.
    case setCompleteWithinWords(Bool)
    /// "Pause inside code" changed in Settings (default **on**). Off, the code-span gate never fires;
    /// what is showing is torn down.
    case setCodeSpanGate(Bool)
    case setCaseHabit(Bool)
    /// The "Never suggest" list changed in Settings. Like a spelling variant flip it tears down what
    /// is showing and drops the redundancy cache, so the next predict is cut against the new list.
    case setBlockedWords(BlockedWordList)
    /// The user's stored details changed (or were loaded at launch, or cleared). Like the never-suggest
    /// list it tears down what is showing and drops the redundancy cache.
    case setMyDetails(MyDetails)
    /// The user pressed the **force-activate** shortcut: predict here even though our own cold-start
    /// gates declined to. It overrides only what *we* decided — never the app's own on/off state,
    /// never a pause, never a temporary quiet, all of which sit above the reducer or ahead of this
    /// event.
    case forceActivate
    /// The user asked the app they are writing in to go quiet for a while.
    case temporaryQuietStarted(bundleID: String)
    /// The quiet ended. `resumedExplicitly` carries the asymmetry decision 3c turns on: a user who
    /// pressed *resume* gets a ghost back immediately, an **expiring timer** produces nothing — the
    /// user did nothing at that moment, may not be looking, may be in another app entirely.
    case temporaryQuietEnded(bundleID: String, resumedExplicitly: Bool)
    /// The Short / Medium / Long completion-length picker changed. A
    /// **display-only** flip: the buffer is already decoded, so a visible ghost is simply re-painted at
    /// the new window — never cancelled, never re-inferred.
    case setCompletionLength(CompletionLength)
    /// The App's grace clock for presentation `generation` ran out: that ghost has been on screen for
    /// `tabGraceMs` and may now take `Tab`. Ignored unless `generation` is still the current one, so a
    /// late timer for a replaced ghost cannot settle its successor.
    case ghostSettled(generation: Int)
    /// The rapid-Tab window opened by `.scheduleRapidTabWindow(generation:)` has run out. A stale
    /// generation changes nothing.
    case rapidTabWindowExpired(generation: Int)

    /// The battery posture changed: power source, the on-demand preference or the force-activate
    /// shortcut assignment. A settings event, so it lands while paused. The App sends it only when the
    /// posture differs from the last one it sent.
    case setBatteryPosture(BatteryPosture)

    /// Ask-only mode became active or inactive: the "Suggest only when I ask" switch or the
    /// force-activate shortcut assignment changed. A settings event, so it lands while paused. `true`
    /// means only force-activate and the accept refill start a ghost, on any power source.
    case setAskOnlyMode(Bool)

    /// The "Pause after many accepts in a row" switch changed. A settings event, so it lands while
    /// paused. Off (the default) the session keeps no accept count and never holds a ghost for it.
    case setAcceptChainBrake(Bool)

    /// The trailing punctuation picker changed. A settings flip with no visible effect: it only
    /// decides how the **next** `Tab` or `⌥Tab` peels, so nothing is repainted or re-inferred.
    case setTrailingPunctuation(TrailingPunctuation)

    /// The Esc behaviour picker changed. A settings flip; switching to `dismissOnly` ends a
    /// running field pause without predicting.
    case setEscBehaviour(EscBehaviour)
    /// The field-pause timer from `.scheduleFieldPauseExpiry` ran out. `generation` matches the Esc
    /// that armed it, so a timer from an earlier Esc cannot end a later pause.
    case fieldPauseExpired(generation: Int)
    /// Another app took Secure Input, so the tap sees no keystrokes. A ghost on screen could not be
    /// accepted, so it is hidden. The next keystroke after the hold ends predicts as usual.
    case eventTapBlinded
    /// The style profile loaded; its kept-as-written words join the ignore list. A settings
    /// event: it lands while paused and produces no effect.
    case keptAsWrittenLoaded(Set<String>)
    /// The profile was reset (Privacy pane or menu). The ignore list empties, so the next correction
    /// for a formerly ignored word shows again without a relaunch.
    case keptAsWrittenCleared
    /// The user removed one kept word from the learned list. Only that word leaves the ignore list;
    /// words ignored in memory alone (refused three times where nothing is stored) stay ignored.
    case keptWordRemoved(String)
    /// Every stored reducer setting at once: at launch, after "Reset all settings" and on a harness
    /// reset. Runs the single settings events for each field in `ReducerSettings.Field` order and
    /// returns their effects in that order; an unchanged field produces nothing, as its single event
    /// would. A settings event, so it lands while paused.
    case applySettings(ReducerSettings)
    /// The confusable-word fix switch changed in Settings (default **off**). A flip tears down what is
    /// showing and drops a pending score request.
    case setConfusableFixes(Bool)
    /// The model scored both windows of the request `token` (summed log-probabilities of the typed and
    /// the swapped window). A token that is no longer the pending one is dropped (`confusable-stale`).
    case confusableScored(token: Int, typed: Double, swapped: Double)
    /// The user asked for the ghost they just dismissed with Esc (an unassigned global shortcut or the
    /// menu item). `context` is the text now around the caret (`nil` when none can be read) and `now`
    /// the App's seconds clock. Shows the kept ghost again when the text still matches and the Esc was
    /// at most `DismissedGhostMemory.windowSeconds` ago; otherwise logs `[gate]: redraw-none`.
    case redrawDismissed(TypingContext?, now: Double)
    /// The force-activate shortcut pressed while a dismissed ghost is kept. Same arguments as
    /// `.redrawDismissed`. When the kept ghost still fits, it comes back with no predict. Otherwise the
    /// reducer logs `[gate]: redraw-none reason=` and goes on as a plain `.forceActivate` would.
    case forceActivateRedrawing(TypingContext?, now: Double)
    /// The score request `token` produced no scores.
    case confusableScoreFailed(token: Int, reason: ConfusableScoreFailure)
}

/// Why a confusable score request produced no scores; the raw value is the `[gate]:` log token.
public enum ConfusableScoreFailure: String, Equatable, Sendable {
    case notLoaded = "not-loaded"
    case cancelled
    case error
    /// The engine in use cannot score at all, so no request ever reaches a model.
    case noScorer = "no-scorer"
}

/// Effects the reducer returns for the App's thin runtime to interpret (IO, timers, the single
/// cancelable predict Task). Carry semantic payloads only.
public enum Effect: Equatable, Sendable {
    /// Insert this text at the caret via synthetic key events.
    case insert(String)
    /// Replace `charactersBack` characters before the caret with `with` (apply a correction).
    case replace(charactersBack: Int, with: String)
    /// Paint this presentation (the App fetches caret geometry; `.none` hides + stops the geometry poll).
    case present(Presentation)
    /// Start the (single, cancelable) predict pipeline after `debounceMs`: re-issuing it cancels any
    /// in-flight predict first. The App fetches context+caret and re-enters via `.contextReady`.
    case schedulePredict(trigger: SuggestionTrigger, debounceMs: Int)
    /// Continue the current predict Task into inference: spell-check (iff `wantsCorrection`) + predict
    /// (iff `wantsContinuation`), then re-enter via `.predictionArrived`. Emitted only by
    /// `.contextReady`; interpreted inline by the predict Task, not as a standalone runtime action.
    ///
    /// The two halves are separately switchable because the cold-start gates are **continuation**
    /// gates: refusing a continuation in a small search field or at a sentence with no running thought
    /// must not also refuse the spell fix, or the first word of every line is permanently outside it.
    /// Deliberately a second flag rather than a second effect case — the App has one async pipeline
    /// built around this effect (single in-flight Task, cancel-checked around each await), and a
    /// second case would either duplicate that pipeline or open a second door into it. With
    /// `wantsContinuation` false the interpreter skips the model entirely and re-enters with an empty
    /// suggestion, so the correction still resolves through the one presentation path.
    case runInference(TypingContext, wantsCorrection: Bool, wantsContinuation: Bool)
    /// Cancel the in-flight predict Task (a teardown that does not itself re-schedule).
    case cancelInFlight
    /// Start/restart the screenshot-disarm timer; on elapse the App dispatches `.screenshotDisarmExpired`.
    case scheduleScreenshotDisarm(seconds: Int)
    /// A fresh ghost was just presented and is **unsettled**: start the `tabGraceMs` clock once the
    /// overlay has painted it, then dispatch `.ghostSettled(generation:)`. Always emitted right after the
    /// `.present` it belongs to, so the list-order walk starts the clock after the paint. A newer
    /// generation supersedes an older clock.
    case scheduleSettle(generation: Int)
    /// A `Tab` just took the last word of a ghost: start the `rapidTabSwallowMs` clock, then dispatch
    /// `.rapidTabWindowExpired(generation:)`. A newer generation supersedes an older clock.
    case scheduleRapidTabWindow(generation: Int)

    /// Start the Esc field-pause timer; on elapse the App dispatches
    /// `.fieldPauseExpired(generation:)` with the same generation. A newer one replaces an older one.
    case scheduleFieldPauseExpiry(seconds: Int, generation: Int)
    /// A DEBUG observability token the reducer wants in the app log, emitted as `[gate]: <payload>`.
    /// If the app falls silent across paragraphs the signature is too broad, not the bar too high —
    /// and this token is what lets a harness scenario assert that rather than a human feeling it.
    case logGate(String)
    /// The host echo of an accept arrived: the App reads the host's text before the caret and compares it
    /// with `expectedBefore + inserted` through `AcceptLandingCheck`, then logs the `[accept]:` line. It
    /// repairs nothing and posts no key, except for a `Tab` accept (`verdictGeneration`, the landing clock of
    /// that accept): then the App answers with `.acceptLandingChecked` carrying the same generation, and the
    /// reducer logs the line itself and may give the `Tab` back.
    case verifyAcceptLanding(expectedBefore: String, inserted: String, verdictGeneration: Int? = nil)
    /// A `Tab` accept was just sent: start the landing clock, then dispatch `.acceptLandingTimedOut(generation:)`.
    /// A host that ignores the synthetic key never echoes, so without this clock no verdict would come.
    case scheduleLandingTimeout(generation: Int)
    /// Post the original `Tab` to the host, tagged so our own tap lets it through. Follows an accept
    /// whose insertion did not land: the swallowed key is given back instead of lost.
    case passThroughTab
    /// An `[accept]:` line the reducer can already settle without a host read (an accept whose echo never
    /// arrived, or whose text before the caret was not recorded). Payload as in `AcceptLandingOutcome.logToken`.
    case logAccept(String)
    /// A word just entered the ignore list. The App adds it to the style profile when personalization
    /// is on, the surface is eligible and the app is not on the learning denylist.
    case persistKeptAsWritten(String)
    /// What this predict run decided about the surface: exactly one per `.contextReady`, ahead of the
    /// run's other effects. The App keeps the last one in memory for the menu-bar status line.
    case surfaceVerdict(SurfaceVerdict)
    /// Score both windows of this candidate with the model and answer with `.confusableScored` or
    /// `.confusableScoreFailed`, echoing `token`. Off the typing path: a typing predict may cancel it.
    case scoreConfusable(ConfusableCandidate, token: Int)
}
