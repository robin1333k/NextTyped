import Foundation

/// The language a cue is read in. The reducer does not detect language itself; the App passes the
/// detected one in the context, and only these two have cue lists.
public enum CueLanguage: String, Equatable, Sendable, Codable, CaseIterable {
    case en, de
}

/// One of the five details the user can store.
public enum MyDetailsField: String, Equatable, Sendable, Codable, CaseIterable {
    case name, email, phone, address
    /// The closing line of a letter or mail, for example the name under "Best regards,".
    case signOff = "sign-off"
}

/// The user's own name, email, phone number, postal address and sign-off line, typed in by the user.
/// An empty or whitespace-only field is unset. Nothing here is a model output, so a ghost made from
/// it is exact and needs no prediction call.
///
/// The type never prints its values: `description`, `debugDescription` and the reflection mirror show
/// only which fields are set, so a stray log line or `dump` cannot leak them. The values leave the
/// type through `value(for:)` and nowhere else.
public struct MyDetails: Codable, Equatable, Sendable, CustomStringConvertible,
                         CustomDebugStringConvertible, CustomReflectable {
    public var name: String
    public var email: String
    public var phone: String
    public var postalAddress: String
    public var signOff: String

    public init(name: String = "", email: String = "", phone: String = "",
                postalAddress: String = "", signOff: String = "") {
        self.name = name
        self.email = email
        self.phone = phone
        self.postalAddress = postalAddress
        self.signOff = signOff
    }

    // Written by hand so a stored file from an older build with fewer fields still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        postalAddress = try c.decodeIfPresent(String.self, forKey: .postalAddress) ?? ""
        signOff = try c.decodeIfPresent(String.self, forKey: .signOff) ?? ""
    }

    /// The stored text of a field with surrounding whitespace removed, or `nil` when it is unset.
    public func value(for field: MyDetailsField) -> String? {
        let raw: String
        switch field {
        case .name: raw = name
        case .email: raw = email
        case .phone: raw = phone
        case .address: raw = postalAddress
        case .signOff: raw = signOff
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var isEmpty: Bool { MyDetailsField.allCases.allSatisfy { value(for: $0) == nil } }

    private var setFieldNames: String {
        let set = MyDetailsField.allCases.filter { value(for: $0) != nil }.map(\.rawValue)
        return set.isEmpty ? "none set" : set.joined(separator: ", ")
    }

    public var description: String { "MyDetails(set: \(setFieldNames))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .struct) }
}
