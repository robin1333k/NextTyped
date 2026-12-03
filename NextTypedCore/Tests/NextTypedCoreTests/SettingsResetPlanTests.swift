import Foundation
import Testing
@testable import NextTypedCore

@Suite("SettingsResetPlan")
struct SettingsResetPlanTests {
    private let plan = SettingsResetPlan.current

    @Test func removesTheUserSettingsIncludingOverridesSiteRulesAndRebindings() {
        for key in ["completionLength", "appOverrides", "siteRules", "interceptBindings",
                    "appCompletionLengths", "appLanguagePins", "mechanicalFix.doubleSpace",
                    "KeyboardShortcuts_forceActivate"] {
            #expect(plan.disposition(of: key) == .remove, "\(key)")
        }
    }

    @Test func keepsPrivateDataAndSystemState() {
        for key in ["blockedWords", "moveToApplicationsReregisterLaunchAtLogin", "onboarding.tabPracticeFinished",
                    "SUEnableAutomaticChecks", "SULastCheckTime", "personalizationLearningDisabledBundleIDs"] {
            #expect(plan.disposition(of: key) == .keep, "\(key)")
        }
    }

    @Test func noKeyIsInBothLists() {
        #expect(Set(plan.removeKeys).isDisjoint(with: plan.keepKeys))
    }

    @Test func anUnknownKeyIsKept() {
        #expect(plan.disposition(of: "NSWindow Frame Settings") == .keep)
    }

    @Test func outcomeCountsOnlyKeysThatAreThere() {
        let outcome = plan.outcome(presentKeys: ["completionLength", "siteRules", "blockedWords", "SULastCheckTime", "other"])
        #expect(Set(outcome.remove) == ["completionLength", "siteRules"])
        #expect(outcome.keptCount == 2)
    }

    /// Every key the knobs document lists is in the plan, so a new setting cannot ship without a decision.
    /// The knobs document belongs to the development docs; a source copy without it skips both checks.
    @Test(.enabled(if: Self.knobsDocumentExists, "docs/reference/runtime-knobs.md is not in this checkout"))
    func everyDocumentedKeyIsInOneList() throws {
        let doc = try Self.knobsDocument()
        let keys = Self.documentedKeys(in: doc)
        #expect(keys.count > 30)
        let known = Set(plan.removeKeys).union(plan.keepKeys)
        let missing = keys.filter { !known.contains($0) }
        #expect(missing.isEmpty, "keys in runtime-knobs.md and in neither list: \(missing)")
    }

    @Test(.enabled(if: Self.knobsDocumentExists, "docs/reference/runtime-knobs.md is not in this checkout"))
    func everyPlannedKeyIsDocumented() throws {
        let keys = Set(Self.documentedKeys(in: try Self.knobsDocument()))
        let undocumented = (plan.removeKeys + plan.keepKeys).filter { !keys.contains($0) }
        #expect(undocumented.isEmpty, "planned keys missing from runtime-knobs.md: \(undocumented)")
    }

    static var knobsDocumentURL: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("docs/reference/runtime-knobs.md")
    }

    static var knobsDocumentExists: Bool { FileManager.default.fileExists(atPath: knobsDocumentURL.path) }

    static func knobsDocument() throws -> String {
        try String(contentsOf: knobsDocumentURL, encoding: .utf8)
    }

    /// Backticked names in the first cell of each table row that looks like a `defaults` key.
    static func documentedKeys(in doc: String) -> [String] {
        var keys: [String] = []
        for line in doc.split(separator: "\n") where line.hasPrefix("| `") {
            let cell = line.split(separator: "|", omittingEmptySubsequences: false)[1]
            var rest = cell[...]
            while let open = rest.firstIndex(of: "`") {
                let after = rest.index(after: open)
                guard let close = rest[after...].firstIndex(of: "`") else { break }
                let name = String(rest[after..<close])
                if name.range(of: "^[A-Za-z][A-Za-z0-9._]*$", options: .regularExpression) != nil { keys.append(name) }
                rest = rest[rest.index(after: close)...]
            }
        }
        return keys
    }
}
