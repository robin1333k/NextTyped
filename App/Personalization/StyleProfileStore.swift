import NextTypedCore
import CryptoKit
import Foundation
import NaturalLanguage
import Security

/// One row of "What NextTyped has learned" that the user can remove.
enum LearnedItem: Sendable {
    /// `index` is the position in `StyleProfile.exemplars`; `text` guards against a list that changed
    /// since the view read it.
    case exemplar(index: Int, text: String)
    case term(String)
    case keptWord(String)

    /// The `kind=` value of the `[profile]: item-removed` log line. Never the text.
    var logKind: String {
        switch self {
        case .exemplar: return "exemplar"
        case .term: return "term"
        case .keptWord: return "kept"
        }
    }
}

/// The at-rest half of the personalization profile: an **encrypted** `Codable` JSON store in Application
/// Support, plus the two heavy pure-Core operations (ingest, retrieval) run **off the main actor** on
/// this actor's own executor.
///
/// Four properties are load-bearing:
///
/// - **Encrypted at rest with a Keychain-held key.** AES-GCM (CryptoKit); the key is a 256-bit symmetric
///   key stored as a generic password. The AES job is purely *file* protection — the resident decrypted
///   copy is guarded by OS process isolation, not by this cipher (swap is encrypted; an unprivileged
///   same-user process cannot read another process's heap).
///   under 1 MB it is negligible against the ~0.2 GB Tier-2 idle target, and keeping it resident is what
///   makes selection free of reload latency. An implementer must **not** wire a profile-drop into
///   `unload()` (that invariant is about MLX buffers, not arbitrary heap).
/// - **Retrieval is model-independent.** Selection is lexical, so it runs fine while the model is
///   Tier-2-unloaded — priming is never blocked by a reload stall.
/// - **The lost-key downside is neutralized.** The profile is regenerable (it re-learns) and deletable by
///   design, so an unreadable file or a missing key just means "reset", a supported operation.
actor StyleProfileStore {
    /// Written once, then read on every commit — kept in memory for the whole process lifetime.
    private var profile: StyleProfile?
    /// Latched when an existing file could not be decrypted. It suppresses `persist` (see there) — which
    /// is why it must also be *visible*: while it is set, everything learned lives in RAM and dies at
    /// quit, and the transparency view would otherwise list sentences that are already doomed.
    private var loadFailed = false
    /// Set once a commit has actually **changed** the resident profile while the latch was up. It is what
    /// makes the retry in `ingest` safe: re-reading the file replaces the resident copy, so it may only
    /// happen while that copy still holds nothing the user would lose.
    ///
    /// "Changed", not "ran": `ingest` is a no-op for text that is too short or a near-duplicate of what is
    /// already stored, and latching on a no-op commit would strand a *self-healable* session (a keychain
    /// that unlocks a minute later) in the stall for the rest of the process.
    private var learnedWhileStalled = false

    // Under `NEXTTYPED_PERSONALIZATION=temp` (runtime harness runs) the harness gets its own file +
    // Keychain item, so an opted-in learning scenario can never read or write the user's profile.
    // `NEXTTYPED_STYLE_KEYCHAIN_SERVICE` (DEBUG) moves the service and the file to a throwaway name.
    private nonisolated static let names = StyleProfileStorageNames.resolve(
        override: HarnessEnvironment.styleKeychainServiceOverride,
        harnessTemp: HarnessEnvironment.personalization == .temp)
    private nonisolated static var fileName: String { names.fileName }
    /// Process-lifetime key for the harness's throwaway profile (never persisted — see `key(detailsUnreadable:)`).
    private var ephemeralKey: SymmetricKey?

    private let keychainService = StyleProfileStore.names.keychainService
    private let keychainAccount = StyleProfileStore.names.keychainAccount

    // MARK: Read paths

    /// Whether the encrypted profile file is on disk. Key-free by design: no decrypt, no Keychain read,
    /// no directory creation, so it is safe to call at launch while learning is off. The harness's
    /// `.off` posture reports no file, because there the store would point at the user's real file.
    nonisolated func profileFileExists() -> Bool {
        if HarnessEnvironment.personalization == .off { return false }
        guard let url = Self.profileURL(createDirectory: false) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Bring the store into memory (called at app start so the first context switch pays no decrypt).
    func preload() {
        _ = current()
    }

    /// A copy for the "what NextTyped has learned from you" view (the user sees the profile through
    /// the app, so the file can stay encrypted).
    func snapshot() -> StyleProfile {
        current()
    }

    /// Select the frozen segment for a context switch. Runs **here**, not on the main actor: the scan
    /// tokenizes every stored exemplar, which is a few milliseconds we don't want on the UI thread.
    func select(
        query: String,
        budget: Int,
        termLine: PersonalizationRetrieval.TermLineFormat
    ) -> PersonalizationSelection? {
        PersonalizationRetrieval.select(
            profile: current(), query: query, budget: budget, termLine: termLine)
    }

    // MARK: Write paths

    /// Learn from one field's worth of own-inserted text and persist. The language tag is derived here
    /// (`NLLanguageRecognizer`, on-device, no resident model) so a later **language-selective ship**
    /// needs no re-learn.
    func ingest(ownText: String) {
        retryLoadIfStalled()
        var profile = current()
        let before = profile.exemplars.count
        let unchanged = profile
        profile.ingest(ownText: ownText, language: Self.dominantLanguage(of: ownText))
        self.profile = profile
        persist(profile)
        if loadFailed, profile != unchanged { learnedWhileStalled = true }
        #if DEBUG
        acLog("[style]: commit chars=%d exemplars=%d(+%d) terms=%d",
              ownText.count, profile.exemplars.count, profile.exemplars.count - before, profile.terms.count)
        #else
        _ = before
        #endif
    }

    /// The words kept as written, for seeding the ignore list at launch.
    func keptAsWritten() -> Set<String> {
        current().keptAsWritten
    }

    /// Add a word the user kept against a correction and persist. Same stall rules as `ingest`.
    func keepAsWritten(_ word: String) {
        retryLoadIfStalled()
        var profile = current()
        let unchanged = profile
        guard profile.keepAsWritten(word) else { return }
        self.profile = profile
        persist(profile)
        if loadFailed, profile != unchanged { learnedWhileStalled = true }
        #if DEBUG
        acLog("[style]: kept-word stored count=%d", profile.keptAsWritten.count)
        #endif
    }

    /// Remove one learned item and write the profile. Returns `true` only when the item is gone from the
    /// file as well; while the file is unreadable (nothing can be written) or the write fails, the
    /// resident profile stays as it was, so the view keeps showing the item.
    func remove(_ item: LearnedItem) -> Bool {
        retryLoadIfStalled()
        guard !loadFailed else {
            acLog("[profile]: item-remove-failed kind=%@ reason=unreadable", item.logKind)
            return false
        }
        var profile = current()
        let removed: Bool
        switch item {
        case .exemplar(let index, let text):
            guard profile.exemplars.indices.contains(index), profile.exemplars[index].text == text else {
                acLog("[profile]: item-remove-failed kind=%@ reason=stale", item.logKind)
                return false
            }
            removed = profile.removeExemplar(at: index)
        case .term(let term):
            removed = profile.removeTerm(term)
        case .keptWord(let word):
            removed = profile.removeKeptWord(word)
        }
        guard removed else {
            acLog("[profile]: item-remove-failed kind=%@ reason=missing", item.logKind)
            return false
        }
        guard persist(profile) else {
            acLog("[profile]: item-remove-failed kind=%@ reason=not-saved", item.logKind)
            return false
        }
        self.profile = profile
        acLog("[profile]: item-removed kind=%@", item.logKind)
        return true
    }

    /// The one-click reset: drop the resident copy, delete the file **and** the Keychain key. Deleting the
    /// key matters — a surviving key plus a restored backup file would resurrect the profile.
    func reset() {
        profile = StyleProfile()
        loadFailed = false
        learnedWhileStalled = false
        if let url = fileURL() { try? FileManager.default.removeItem(at: url) }
        // The details are sealed with the same key, so they go with it.
        if let url = Self.myDetailsURL(createDirectory: false) { try? FileManager.default.removeItem(at: url) }
        memoryDetails.file = nil
        myDetailsVault.clear()
        deleteKey()
        acLog("[mydetails]: reset (file deleted)")
        #if DEBUG
        acLog("[style]: reset (file + key deleted)")
        #endif
    }

    // MARK: My details

    /// The user's name, email, phone, address and sign-off line, sealed with the profile key in a file
    /// beside the profile. Read whatever the learning switch says: the details are typed in, not learned.
    private var myDetailsVault = MyDetailsVault()
    /// A harness run that did not ask for a throwaway profile still resolves the user's real names, so
    /// its details live in memory only and never read or write the user's file.
    private let memoryDetails = InMemoryDetailsFile()
    private var myDetailsInMemoryOnly: Bool { HarnessEnvironment.personalization == .off }
    private var discardedHarnessDetailsFile = false

    /// The stored details and whether a stored file could not be opened. Never creates a key.
    func myDetails() -> (details: MyDetails, unreadable: Bool) {
        let io = myDetailsIO()
        let details = myDetailsVault.load(from: io)
        let set = MyDetailsField.allCases.filter { details.value(for: $0) != nil }.count
        if myDetailsVault.isUnreadable {
            acLog("[mydetails]: load unreadable")
        } else {
            acLog("[mydetails]: load set=%d", set)
        }
        return (details, myDetailsVault.isUnreadable)
    }

    func saveMyDetails(_ details: MyDetails) -> MyDetailsSaveResult {
        let result = myDetailsVault.save(details, to: myDetailsIO())
        switch result {
        case .saved:
            let set = MyDetailsField.allCases.filter { details.value(for: $0) != nil }.count
            acLog("[mydetails]: saved set=%d", set)
            if let url = Self.myDetailsURL(createDirectory: false), !myDetailsInMemoryOnly {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        case .unreadable: acLog("[mydetails]: save-refused reason=unreadable")
        case .notSaved: acLog("[mydetails]: save-refused reason=not-saved")
        }
        return result
    }

    /// Key-free, like `profileFileExists()`.
    nonisolated func myDetailsFileExists() -> Bool {
        if HarnessEnvironment.personalization == .off { return false }
        guard let url = Self.myDetailsURL(createDirectory: false) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func myDetailsIO() -> MyDetailsPersistence {
        if myDetailsInMemoryOnly { return memoryDetails }
        // The harness seals with a per-process key, so a file from an earlier run can never be opened.
        if HarnessEnvironment.personalization == .temp, !discardedHarnessDetailsFile,
           let url = Self.myDetailsURL(createDirectory: false) {
            discardedHarnessDetailsFile = true
            try? FileManager.default.removeItem(at: url)
        }
        return DetailsFile(
            url: Self.myDetailsURL(createDirectory: true),
            readKey: { self.lookupKey() },
            // The vault asks for a fresh key only after it read the stored details (or found none), so
            // the details side is not latched unreadable at that point.
            makeKey: { try? self.key(detailsUnreadable: false) })
    }

    /// The details file on disk, keyed through the actor's Keychain calls. Built and used inside one
    /// actor call, so the closures never leave the actor.
    private struct DetailsFile: MyDetailsPersistence {
        let url: URL?
        let readKey: () -> SymmetricKey?
        let makeKey: () -> SymmetricKey?

        func readFile() -> Data? {
            guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try? Data(contentsOf: url)
        }

        func writeFile(_ data: Data) -> Bool {
            guard let url else { return false }
            do {
                try data.write(to: url, options: [.atomic])
                return true
            } catch {
                acLog("[mydetails]: write failed (%@)", String(describing: error))
                return false
            }
        }

        func existingKey() -> SymmetricKey? { readKey() }
        func createKey() -> SymmetricKey? { makeKey() }
    }

    /// Memory-only stand-in for the file and the key.
    private final class InMemoryDetailsFile: MyDetailsPersistence {
        var file: Data?
        private let key = SymmetricKey(size: .bits256)
        func readFile() -> Data? { file }
        func writeFile(_ data: Data) -> Bool { file = data; return true }
        func existingKey() -> SymmetricKey? { key }
        func createKey() -> SymmetricKey? { key }
    }

    private nonisolated static func myDetailsURL(createDirectory: Bool) -> URL? {
        profileURL(createDirectory: createDirectory)?
            .deletingLastPathComponent()
            .appendingPathComponent(names.myDetailsFileName, isDirectory: false)
    }

    /// Whether the store is in the silent RAM-only stall: an existing profile file exists but could not
    /// be decrypted, so nothing learned this session will survive the quit. Read by the Privacy pane and
    /// the transparency view, which offer the reset as the repair.
    func isUnreadable() -> Bool {
        _ = current()   // a stall is only known once a load has been attempted
        return loadFailed
    }

    // MARK: Load / persist

    /// Give the file one more chance at each commit. The common cause of a load failure is *transient* —
    /// a keychain still locked during login — and that case self-heals here with no UI at all.
    ///
    /// Only while nothing has been learned since the failure: a successful re-read **replaces** the
    /// resident profile, so retrying after a session's worth of commits would trade a stall for actual
    /// data loss.
    ///
    /// The rule stays here rather than in Core on purpose: it is two flags whose whole meaning is "what
    /// the file IO on the next two lines is allowed to do", and lifting it would buy a test of `a && !b`
    /// at the cost of a Core type that models nothing the domain has a name for.
    private func retryLoadIfStalled() {
        guard loadFailed, !learnedWhileStalled else { return }
        loadFailed = false
        if let recovered = load() {
            profile = recovered
            acLog("[style]: load retry ok — saving resumes")
        }
        // `load()` re-latches on a second failure; a missing file leaves the latch down, which is right —
        // there is no longer anything to protect from being overwritten.
    }

    private func current() -> StyleProfile {
        if let profile { return profile }
        // The harness seals with a per-process key, so a file left by an earlier run can never be
        // read again. Start each harness process from an empty profile instead of latching `loadFailed`.
        if HarnessEnvironment.personalization == .temp, let url = fileURL() {
            try? FileManager.default.removeItem(at: url)
        }
        let loaded = load() ?? StyleProfile()
        profile = loaded
        return loaded
    }

    private func load() -> StyleProfile? {
        guard let url = fileURL(), FileManager.default.fileExists(atPath: url.path) else { return nil }
        // Reading never creates a Keychain key: a missing key is an unreadable file, and the reset
        // repairs it. Only `persist` creates a key, when there is a profile to write.
        let data = try? Data(contentsOf: url)
        switch StyleProfileLoading.load(fileData: data, keys: ClosureKeyLookup { self.lookupKey() }) {
        case .loaded(let opened):
            acLog("[style]: load ok exemplars=%d", opened.exemplars.count)
            return opened
        case .absent:
            return nil
        case .unreadable:
            // A corrupt file or a lost key is recoverable by design: start empty and re-learn rather than
            // failing the loop. Do NOT delete the file here, since a transient Keychain failure (locked
            // keychain during login) would otherwise destroy a good profile.
            loadFailed = true
            acLog("[style]: load failed (unreadable) — starting from an empty profile")
            return nil
        }
    }

    /// Adapts the actor's non-creating key read to the Core lookup port.
    private struct ClosureKeyLookup: StyleProfileKeyLookup {
        let read: () -> SymmetricKey?
        init(_ read: @escaping () -> SymmetricKey?) { self.read = read }
        func existingKey() -> SymmetricKey? { read() }
    }

    private func lookupKey() -> SymmetricKey? {
        if HarnessEnvironment.personalization == .temp { return ephemeralKey ?? makeEphemeralKey() }
        return readKey()
    }

    private func makeEphemeralKey() -> SymmetricKey {
        let fresh = SymmetricKey(size: .bits256)
        ephemeralKey = fresh
        return fresh
    }

    /// Seal and write the profile. `false` when nothing was written (see the stall rule below, or an IO
    /// or Keychain failure).
    @discardableResult
    private func persist(_ profile: StyleProfile) -> Bool {
        guard !loadFailed else {
            // We couldn't read the existing file; overwriting it would turn a temporary failure into
            // permanent data loss. Stay in memory for this session.
            return false
        }
        guard let url = fileURL() else { return false }
        do {
            let combined = try StyleProfileSealing.seal(
                profile, key: try key(detailsUnreadable: myDetailsVault.isUnreadable))
            try combined.write(to: url, options: [.atomic])
            // Owner-only: the ciphertext needs no help, but the file's existence and size shouldn't be
            // readable by other users on a shared Mac either.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            acLog("[style]: persist failed (%@)", String(describing: error))
            return false
        }
    }

    private func fileURL() -> URL? { Self.profileURL(createDirectory: true) }

    /// The one place the profile path is written out; the read path and the menu's existence check both
    /// go through it. `createDirectory: false` leaves the disk untouched.
    private nonisolated static func profileURL(createDirectory: Bool) -> URL? {
        guard let support = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
            create: createDirectory)
        else { return nil }
        let directory = support.appendingPathComponent("com.robinklotz.NextTyped", isDirectory: true)
        if createDirectory, !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        return directory.appendingPathComponent(fileName, isDirectory: false)
    }

    // MARK: Keychain-held encryption key

    /// The stored key, or a fresh one when none can be read and nothing sealed with the old one would
    /// be lost. `detailsUnreadable` is passed in because the details vault may be mid-save when it asks.
    private func key(detailsUnreadable: Bool) throws -> SymmetricKey {
        // Harness runs (`NEXTTYPED_PERSONALIZATION=temp`) never touch the Keychain: the
        // profile is throwaway, and a Keychain item whose ACL is bound to the app's signature raises a
        // SecurityAgent password dialog after every rebuild — which would both stall the run and steal
        // the keystrokes the run is posting. An ephemeral per-process key is exactly right for a store
        // that is deleted afterwards.
        if HarnessEnvironment.personalization == .temp {
            if let cached = ephemeralKey { return cached }
            let fresh = SymmetricKey(size: .bits256)
            ephemeralKey = fresh
            return fresh
        }
        if let existing = readKey() { return existing }
        // The read also fails for a denied access prompt or a locked keychain. Replacing the key then
        // would leave the profile or the details file sealed with a key that no longer exists.
        let files = ProfileKeyCreationPolicy.SealedFiles(
            profileFileExists: Self.fileExists(Self.profileURL(createDirectory: false)),
            detailsFileExists: Self.fileExists(Self.myDetailsURL(createDirectory: false)),
            profileUnreadable: loadFailed,
            detailsUnreadable: detailsUnreadable)
        if case .refused(let reason) = ProfileKeyCreationPolicy.verdict(files) {
            acLog("[gate]: key-create-refused reason=%@", reason)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInteractionNotAllowed))
        }
        let fresh = SymmetricKey(size: .bits256)
        try storeKey(fresh)
        return fresh
    }

    private nonisolated static func fileExists(_ url: URL?) -> Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func readKey() -> SymmetricKey? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 32
        else { return nil }
        return SymmetricKey(data: data)
    }

    private func storeKey(_ key: SymmetricKey) throws {
        let status = add(key)
        if status == errSecSuccess { return }
        // A duplicate means an item exists that `readKey` could not use (unreadable, or the wrong size).
        // Returning the fresh key here would seal the profile with a key that was never written — learning
        // would then silently fail to survive every restart, forever, with nothing to repair. So replace
        // the unusable item instead, and surface a genuine failure rather than swallowing it. `key` only
        // gets here when no file sealed with the old item exists, so the replacement loses nothing.
        guard status == errSecDuplicateItem else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        deleteKey()
        let retry = add(key)
        guard retry == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(retry))
        }
    }

    private func add(_ key: SymmetricKey) -> OSStatus {
        var attributes = baseQuery()
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        // `WhenUnlocked` (not `…ThisDeviceOnly`) so the key follows a migration the way the profile file
        // does; the profile is regenerable either way.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private func deleteKey() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount]
    }

    // MARK: Language tagging

    /// Dominant language of the committed buffer, for the future language-selective injection gate. Nil
    /// when the recognizer is unsure — nothing depends on it yet, so an unknown tag costs nothing.
    private static func dominantLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }
}
