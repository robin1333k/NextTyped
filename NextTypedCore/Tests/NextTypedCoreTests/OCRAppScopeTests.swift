import Testing
@testable import NextTypedCore

@Suite struct OCRAppScopeTests {
    @Test func everywhereModeReadsAnAppWithoutAnOverride() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(defaultMode: .everywhere))
        #expect(scope.permits("com.apple.TextEdit"))
    }

    @Test func everywhereModeSkipsAnAppSwitchedOff() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": false], defaultMode: .everywhere))
        #expect(!scope.permits("com.apple.Notes"))
        #expect(scope.permits("com.apple.TextEdit"))
    }

    @Test func everywhereModeStillReadsABlocklistedApp() {
        // The blocklist answers "complete in this app", not "never photograph it".
        let scope = OCRAppScope(policy: AppEnablementPolicy(defaultMode: .everywhere))
        #expect(scope.permits("com.apple.Terminal"))
    }

    @Test func onlySwitchedOnModeSkipsAnAppWithoutAnOverride() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": true], defaultMode: .onlySwitchedOn))
        #expect(!scope.permits("com.apple.TextEdit"))
    }

    @Test func onlySwitchedOnModeReadsAnAppSwitchedOn() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": true], defaultMode: .onlySwitchedOn))
        #expect(scope.permits("com.apple.Notes"))
    }

    @Test func onlySwitchedOnModeSkipsAnAppExplicitlySwitchedOff() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": false], defaultMode: .onlySwitchedOn))
        #expect(!scope.permits("com.apple.Notes"))
    }

    @Test func onlySwitchedOnModeWithNoOverridesPermitsNothing() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(defaultMode: .onlySwitchedOn))
        #expect(!scope.permits("com.apple.TextEdit"))
    }

    @Test func excludesAnAppFromCaptureWhenTheModeDoesNotPermitIt() {
        let everywhere = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": false], defaultMode: .everywhere))
        #expect(everywhere.excludesFromCapture("com.apple.Notes"))
        #expect(!everywhere.excludesFromCapture("com.apple.TextEdit"))
        let only = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Notes": true], defaultMode: .onlySwitchedOn))
        #expect(only.excludesFromCapture("com.apple.TextEdit"))
        #expect(!only.excludesFromCapture("com.apple.Notes"))
    }

    @Test func onlySwitchedOnModeSkipsABlocklistedAppUntilItIsSwitchedOn() {
        let untouched = OCRAppScope(policy: AppEnablementPolicy(defaultMode: .onlySwitchedOn))
        #expect(!untouched.permits("com.apple.Terminal"))
        let switchedOn = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Terminal": true], defaultMode: .onlySwitchedOn))
        #expect(switchedOn.permits("com.apple.Terminal"))
    }

    @Test func everywhereModeSkipsABlocklistedAppOnceItIsSwitchedOff() {
        let scope = OCRAppScope(policy: AppEnablementPolicy(
            overrides: ["com.apple.Terminal": false], defaultMode: .everywhere))
        #expect(!scope.permits("com.apple.Terminal"))
    }
}
