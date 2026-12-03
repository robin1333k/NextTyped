import Foundation
import Testing
@testable import NextTypedCore

@Suite struct MyDetailsCueTests {
    private func field(_ text: String, _ lang: CueLanguage = .en) -> MyDetailsField? {
        MyDetailsCue.field(textBeforeCaret: text, language: lang)
    }

    @Test func everyEnglishCueFires() {
        #expect(field("Hi, my email is") == .email)
        #expect(field("Hi, my email address is ") == .email)
        #expect(field("Write to me, email me at") == .email)
        #expect(field("my number is") == .phone)
        #expect(field("Please call me on ") == .phone)
        #expect(field("Hello, my name is") == .name)
        #expect(field("my address is") == .address)
        #expect(field("Thanks for your time.\n\nBest regards,") == .signOff)
        #expect(field("Thanks.\n\nKind regards, ") == .signOff)
        #expect(field("Thanks.\n\nSincerely,") == .signOff)
    }

    @Test func everyGermanCueFires() {
        #expect(field("Hallo, meine E-Mail ist", .de) == .email)
        #expect(field("meine E-Mail-Adresse ist ", .de) == .email)
        #expect(field("Schreib mir an", .de) == .email)
        #expect(field("meine Telefonnummer ist", .de) == .phone)
        #expect(field("Ruf mich an unter ", .de) == .phone)
        #expect(field("Mein Name ist", .de) == .name)
        #expect(field("Ich heiße", .de) == .name)
        #expect(field("meine Adresse ist", .de) == .address)
        #expect(field("Danke.\n\nMit freundlichen Grüßen", .de) == .signOff)
        #expect(field("Danke.\n\nViele Grüße,", .de) == .signOff)
        #expect(field("Danke.\n\nViele Grüße, ", .de) == .signOff)
    }

    @Test func aCueOfTheOtherLanguageDoesNotFire() {
        #expect(field("my email is", .de) == nil)
        #expect(field("meine E-Mail ist", .en) == nil)
    }

    @Test func aSignOffAcceptsOneLineBreakButOtherCuesDoNot() {
        #expect(field("Best regards,\n") == .signOff)
        #expect(field("my email is\n") == nil)
    }

    @Test func aCueNotAtTheCaretDoesNotFire() {
        #expect(field("my email is broken") == nil)
        #expect(field("my email is  ") == nil)
        #expect(field("my email is a@b.c and") == nil)
        #expect(field("Best regards,\n\n") == nil)
        #expect(field("") == nil)
    }

    @Test func aCueGluedToALongerWordDoesNotFire() {
        #expect(field("Amy email is") == nil)
        #expect(field("the best,") == .signOff) // "best," after a space is a sign-off shape
        #expect(field("bestbest,") == nil)
    }

    @Test func aBareBestWithoutACommaIsNotASignOff() {
        #expect(field("Wishing you all the best") == nil)
        #expect(field("Sincerely") == nil)
    }

    @Test func aCueInsideAQuotedLineDoesNotFire() {
        #expect(field("He said \"my email is") == nil)
        #expect(field("Er sagte: „meine E-Mail ist", .de) == nil)
        #expect(field("She wrote \u{201C}call me on ") == nil)
        #expect(field("He said \"hi\" and my email is") == .email)
        #expect(field("\"quote\"\nmy email is") == .email)
        #expect(field("\"open quote\nmy email is") == .email)
    }

    @Test func ghostTextLeadsWithASpaceOnlyWhenTheCaretFollowsAWord() {
        #expect(MyDetailsCue.ghostText(for: "a@b.c", field: .email, textBeforeCaret: "my email is") == " a@b.c")
        #expect(MyDetailsCue.ghostText(for: "a@b.c", field: .email, textBeforeCaret: "my email is ") == "a@b.c")
        #expect(MyDetailsCue.ghostText(for: "Alex", field: .signOff, textBeforeCaret: "Best regards,") == "\nAlex")
        #expect(MyDetailsCue.ghostText(for: "Alex", field: .signOff, textBeforeCaret: "Best regards,\n") == "Alex")
    }
}

@Suite struct MyDetailsTests {
    @Test func emptyAndWhitespaceFieldsAreUnset() {
        let d = MyDetails(name: "  ", email: "a@b.c")
        #expect(d.value(for: .name) == nil)
        #expect(d.value(for: .email) == "a@b.c")
        #expect(MyDetails().isEmpty)
        #expect(!d.isEmpty)
    }

    @Test func valuesAreTrimmedAndSpelledAsTyped() {
        let d = MyDetails(email: "  Anna.Muster@Example.com \n", postalAddress: "Weg 1\n12345 Ort")
        #expect(d.value(for: .email) == "Anna.Muster@Example.com")
        #expect(d.value(for: .address) == "Weg 1\n12345 Ort")
    }

    @Test func codableRoundTripKeepsEveryField() throws {
        let d = MyDetails(name: "A", email: "b", phone: "c", postalAddress: "d", signOff: "e")
        let back = try JSONDecoder().decode(MyDetails.self, from: JSONEncoder().encode(d))
        #expect(back == d)
    }

    @Test func aFileWithMissingFieldsStillLoads() throws {
        let back = try JSONDecoder().decode(MyDetails.self, from: Data(#"{"email":"a@b.c"}"#.utf8))
        #expect(back == MyDetails(email: "a@b.c"))
    }

    @Test func noPrintedFormOfTheTypeShowsAValue() {
        let d = MyDetails(name: "Zebediah Quux", email: "zq@example.org", phone: "+49 170 1234567",
                          postalAddress: "Teststrasse 99", signOff: "Greetings Zebediah")
        var dumped = ""
        dump(d, to: &dumped)
        let printed = [String(describing: d), String(reflecting: d), "\(d)", dumped].joined(separator: "\n")
        for secret in ["Zebediah", "zq@example.org", "1234567", "Teststrasse", "Greetings"] {
            #expect(!printed.contains(secret))
        }
        #expect(String(describing: d).contains("email"))
    }
}

@Suite struct MyDetailsSessionTests {
    private let details = MyDetails(name: "Alex Example", email: "alex.example@example.org",
                                    phone: "+49 170 1234567", postalAddress: "Musterweg 1, 12345 Stadt",
                                    signOff: "Alex Example")

    private func session(_ d: MyDetails? = nil) -> SuggestionSession {
        var s = SuggestionSession()
        _ = s.handle(.setMyDetails(d ?? details))
        return s
    }

    private func ctx(_ before: String, lang: CueLanguage? = .en, after: String = "") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: after, bundleID: "com.test", cueLanguage: lang)
    }

    private func ready(_ s: inout SuggestionSession, _ c: TypingContext,
                       _ trigger: SuggestionTrigger = .typing) -> [Effect] {
        s.handle(.contextReady(c, caret: CaretFacts(hasTextToRight: false), trigger: trigger))
    }

    private func isInference(_ e: Effect) -> Bool {
        if case .runInference = e { return true } else { return false }
    }

    @Test func aCueShowsTheStoredEmailWithoutAPredictionCall() {
        var s = session()
        let effects = ready(&s, ctx("Hello, my email is"))
        #expect(effects.contains(.present(.continuation(" alex.example@example.org"))))
        #expect(!effects.contains(where: isInference))
    }

    @Test func theGateLineNamesFieldAndLanguageButNeverTheValue() {
        var s = session()
        let effects = ready(&s, ctx("Hallo, meine Telefonnummer ist", lang: .de))
        #expect(effects.contains(.logGate("my-details field=phone lang=de")))
        for case .logGate(let token) in effects {
            #expect(!token.contains("1234567"))
        }
    }

    @Test func aSignOffCueOffersTheSignOffLine() {
        var s = session()
        let effects = ready(&s, ctx("Thanks.\n\nBest regards,\n"))
        #expect(effects.contains(.present(.continuation("Alex Example"))))
    }

    @Test func tabAcceptsTheStoredValueLikeAnyGhost() {
        var s = session()
        _ = ready(&s, ctx("my email is"))
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
        #expect(effects.contains(.insert(" alex.example@example.org")))
    }

    @Test func theStoredValuePassesTheContactGuardThatDropsTheSameStringFromTheModel() {
        var model = SuggestionSession()
        let c = ctx("Hello, my email is")
        _ = ready(&model, c)
        let dropped = model.handle(.predictionArrived(Suggestion(text: " alex.example@example.org"), nil))
        #expect(dropped.contains(.logGate("ghost-contact-shape kind=email len=25")))
        #expect(dropped.contains(.present(.none)))

        var stored = session()
        let shown = ready(&stored, c)
        #expect(shown.contains(.present(.continuation(" alex.example@example.org"))))
        #expect(!shown.contains { if case .logGate(let t) = $0 { return t.hasPrefix("ghost-contact-shape") } else { return false } })
    }

    @Test func aPhoneNumberTheModelCouldNotSupportIsStillShownFromTheStore() {
        var s = session()
        let effects = ready(&s, ctx("Call me on"))
        #expect(effects.contains(.present(.continuation(" +49 170 1234567"))))
    }

    @Test func anUnsetFieldFallsThroughToThePrediction() {
        var s = session(MyDetails(name: "Alex"))
        let effects = ready(&s, ctx("Hello, my email is"))
        #expect(effects.contains(where: isInference))
        #expect(!effects.contains { if case .logGate(let t) = $0 { return t.hasPrefix("my-details") } else { return false } })
    }

    @Test func noDetailsNoLanguageOrNoCueFallsThrough() {
        var none = session(MyDetails())
        #expect(ready(&none, ctx("Hello, my email is")).contains(where: isInference))
        var noLang = session()
        #expect(ready(&noLang, ctx("Hello, my email is", lang: nil)).contains(where: isInference))
        var noCue = session()
        #expect(ready(&noCue, ctx("Hello, my email is broken")).contains(where: isInference))
    }

    @Test func aCueInAQuotedLineFallsThrough() {
        var s = session()
        let effects = ready(&s, ctx("He said \"my email is"))
        #expect(effects.contains(where: isInference))
    }

    @Test func textRightOfTheCaretOnTheSameLineFallsThrough() {
        var s = session()
        let effects = ready(&s, ctx("my email is", after: " and more"))
        #expect(!effects.contains { if case .logGate(let t) = $0 { return t.hasPrefix("my-details") } else { return false } })
    }

    @Test func clearingTheDetailsTearsDownTheShownGhost() {
        var s = session()
        _ = ready(&s, ctx("my email is"))
        let effects = s.handle(.setMyDetails(MyDetails()))
        #expect(effects.contains(.present(.none)))
        #expect(s.currentPresentation == .none)
    }
}
