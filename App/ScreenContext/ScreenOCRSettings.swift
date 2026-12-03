import NextTypedCore
import Foundation

/// The user-facing settings screen-context OCR reads, resolved fresh each time (the same discipline as
/// `AppSettingsStore.policy`: the loop reads live, so a Settings write takes effect on the next pass
/// with no extra wiring).
struct ScreenOCRSettings: Sendable {
    /// The Privacy-panel toggle. **Default false** — with it off, behaviour and permissions are
    /// identical to today's Accessibility-only app.
    var enabled: Bool
    /// Which apps OCR may read, following the Apps pane and its default mode. An app that is off for
    /// suggestions means **(a)+(b)** for OCR: no OCR while it is focused, *and* excluded from every capture.
    var appScope: OCRAppScope

    init(enabled: Bool = false, appScope: OCRAppScope = .everywhere(except: [])) {
        self.enabled = enabled
        self.appScope = appScope
    }

    /// True when OCR may run while this app is focused.
    func permits(_ bundleID: String) -> Bool { appScope.permits(bundleID) }

    /// True when this app's windows are left out of every capture: the credential denylist, or an app
    /// the Apps pane keeps off.
    func excludesFromCapture(_ bundleID: String) -> Bool {
        Self.credentialBundleIDs.contains(bundleID) || appScope.excludesFromCapture(bundleID)
    }

    /// A starter list of credential holders; the user extends it by switching an app off in the Apps
    /// pane.
    ///
    /// Deliberately overlaps `AppEnablementPolicy.defaultBlocklist` without reusing it: that list
    /// answers "do we complete *in* this app", this one answers "may we photograph it" — different
    /// questions that happen to agree about password managers today.
    static let credentialBundleIDs: Set<String> = [
        // Password managers.
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword7",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.lastpass.lastpassmacdesktop",
        "com.dashlane.Dashlane",
        "com.dashlane.dashlanephonefinal",
        "in.sinew.Enpass-Desktop",
        "com.keepassium.mac",
        "org.keepassxc.keepassxc",
        // Banking / auth apps that render codes and balances.
        "com.apple.Wallet",
        "com.paypal.here",
    ]
}
