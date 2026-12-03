import Testing
@testable import NextTypedCore

@Suite("StyleProfileStorageNames: where the style profile and its key live")
struct StyleProfileStorageNamesTests {
    @Test("Without an override the shipping names are used")
    func shippingNames() {
        let names = StyleProfileStorageNames.resolve(override: nil, harnessTemp: false)
        #expect(names.keychainService == "com.robinklotz.NextTyped.styleProfile")
        #expect(names.keychainAccount == "profile-encryption-key")
        #expect(names.fileName == "style-profile.enc")
        #expect(names.isRedirected == false)
    }

    @Test("The details file sits beside the profile file under every naming")
    func myDetailsFileName() {
        #expect(StyleProfileStorageNames.resolve(override: nil, harnessTemp: false).myDetailsFileName
                == "my-details.enc")
        #expect(StyleProfileStorageNames.resolve(override: nil, harnessTemp: true).myDetailsFileName
                == "my-details.harness.enc")
        #expect(StyleProfileStorageNames.resolve(override: "nexttyped.verify.42", harnessTemp: false)
                .myDetailsFileName == "my-details.nexttyped.verify.42.enc")
    }

    @Test("The temporary harness profile keeps its own account and file")
    func harnessTemp() {
        let names = StyleProfileStorageNames.resolve(override: nil, harnessTemp: true)
        #expect(names.keychainService == "com.robinklotz.NextTyped.styleProfile")
        #expect(names.keychainAccount == "profile-encryption-key.harness")
        #expect(names.fileName == "style-profile.harness.enc")
    }

    @Test("An override renames the service and the file together")
    func override() {
        let names = StyleProfileStorageNames.resolve(override: "nexttyped.verify.42", harnessTemp: false)
        #expect(names.keychainService == "nexttyped.verify.42")
        #expect(names.keychainAccount == "profile-encryption-key")
        #expect(names.fileName == "style-profile.nexttyped.verify.42.enc")
        #expect(names.isRedirected)
    }

    @Test("An override equal to the real service name is ignored")
    func realServiceIsRefused() {
        let names = StyleProfileStorageNames.resolve(
            override: "com.robinklotz.NextTyped.styleProfile", harnessTemp: false)
        #expect(names.keychainService == "com.robinklotz.NextTyped.styleProfile")
        #expect(names.isRedirected == false)
        #expect(names.fileName == "style-profile.enc")
    }

    @Test("An empty, padded or path-like override is ignored", arguments: [
        "", "  ", "a/b", "a b", "../x", String(repeating: "x", count: 81),
    ])
    func unusableOverride(_ service: String) {
        let names = StyleProfileStorageNames.resolve(override: service, harnessTemp: false)
        #expect(names.isRedirected == false)
        #expect(names.fileName == "style-profile.enc")
    }
}
