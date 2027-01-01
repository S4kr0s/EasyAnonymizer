import Foundation
import FoundationModels

/// The text model built into macOS 26 and later. Only `SystemLanguageModel` is used: it runs on this Mac.
/// Apple also offers a model on its servers. It must never appear in this code; a test checks that.
public enum LocalModel {
    public enum State: Sendable, Equatable { case ready, needsNewerSystem, notSupported, turnedOff, downloading }

    public static var state: State {
        guard #available(macOS 26, *) else { return .needsNewerSystem }
        switch SystemLanguageModel.default.availability {
        case .available: return .ready
        case .unavailable(.deviceNotEligible): return .notSupported
        case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
        case .unavailable(.modelNotReady): return .downloading
        case .unavailable: return .notSupported
        }
    }
    public static var isReady: Bool { state == .ready }

    struct Hit: Sendable { var text: String; var category: Category }
    /// `isWhole` is false if the model refused or failed on a part of the text.
    struct Answer<T: Sendable>: Sendable { var found: T; var isWhole = true }

    static func find(in text: String) async -> Answer<[Hit]>? { guard #available(macOS 26, *) else { return nil }; return await AppleModel.find(in: text) }
    static func find(_ wish: String, in text: String) async -> Answer<[String]>? { guard #available(macOS 26, *) else { return nil }; return await AppleModel.find(wish, in: text) }
    static func judge(fields: [(name: String, samples: [String])]) async -> Answer<[Int: Category]>? { guard #available(macOS 26, *) else { return nil }; return await AppleModel.judge(fields) }
    static func plan(for wish: String) async -> Plan? { guard #available(macOS 26, *) else { return nil }; return await AppleModel.plan(for: wish) }
}

@available(macOS 26, *)
private enum AppleModel {
    static let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    static var options: GenerationOptions { var o = GenerationOptions(temperature: 0); o.maximumResponseTokens = 1400; return o }

    @Generable enum Kind: String {
        case person, organization, address, place, birthDate, idNumber, username, phone, email, other
        var category: Category? {
            switch self {
            case .person: .person
            case .organization: .organization
            case .address: .address
            case .place: .place
            case .birthDate: .birthDate
            case .idNumber: .idNumber
            case .username: .username
            case .phone: .phone
            case .email: .email
            case .other: nil
            }
        }
    }
    @Generable struct Item {
        @Guide(description: "the detail, copied exactly from the text") var text: String
        var kind: Kind
    }
    @Generable struct Items { @Guide(description: "every personal detail in the text, in order") var items: [Item] }
    @Generable struct Texts { @Guide(description: "matching passages, each copied exactly from the text; empty if there are none") var passages: [String] }

    static func find(in text: String) async -> LocalModel.Answer<[LocalModel.Hit]> {
        let instructions = """
        You find personal details in documents so they can be removed to protect people. List every name of a person \
        (also first names or surnames alone), organization (company, school, clinic, authority), postal address, town or other \
        specific place, date of birth, customer or ID number and user name. Copy each one exactly as written, without titles such as \
        Mr, Frau or Dr. Do not list job titles, products, programming languages, countries, weekdays or ordinary words.
        """
        do {
            let r = try await LanguageModelSession(model: model, instructions: instructions).respond(to: "Text:\n\(text)", generating: Items.self, options: options)
            return .init(found: r.content.items.compactMap { i in i.kind.category.map { .init(text: i.text, category: $0) } })
        } catch {
            // Too long, refused, or an answer that broke off: smaller pieces mostly work.
            guard !Task.isCancelled, text.count > 400 else { return .init(found: [], isWhole: false) }; return await halves(text)
        }
    }
    private static func halves(_ text: String) async -> LocalModel.Answer<[LocalModel.Hit]> {
        let mid = text.index(text.startIndex, offsetBy: text.count / 2), cut = text[mid...].firstIndex(where: \.isWhitespace) ?? mid
        let a = await find(in: String(text[..<cut])), b = await find(in: String(text[cut...]))
        return .init(found: a.found + b.found, isWhole: a.isWhole && b.isWhole)
    }

    static func find(_ wish: String, in text: String) async -> LocalModel.Answer<[String]> {
        do {
            let r = try await LanguageModelSession(model: model, instructions: "You find passages in a text so they can be removed. Return only the shortest exact passages that match the request. Copy them exactly. If nothing matches, return an empty list.")
                .respond(to: "Request: find \(wish)\n\nText:\n\(text)", generating: Texts.self, options: options)
            return .init(found: r.content.passages)
        } catch { return .init(found: [], isWhole: false) }
    }

    @Generable struct FieldAnswer { @Guide(description: "number of the field") var field: Int; var kind: FieldKind }
    @Generable enum FieldKind: String {
        case personName, organization, address, place, birthDate, idNumber, username, phone, email, bankDetails, password, notPersonal
        var category: Category? {
            switch self {
            case .personName: .person
            case .organization: .organization
            case .address: .address
            case .place: .place
            case .birthDate: .birthDate
            case .idNumber: .idNumber
            case .username: .username
            case .phone: .phone
            case .email: .email
            case .bankDetails: .bank
            case .password: .secret
            case .notPersonal: nil
            }
        }
    }
    @Generable struct FieldAnswers { var fields: [FieldAnswer] }

    static func judge(_ fields: [(name: String, samples: [String])]) async -> LocalModel.Answer<[Int: Category]> {
        var out = LocalModel.Answer(found: [Int: Category]())
        for start in stride(from: 0, to: fields.count, by: 12) {
            let part = fields[start..<min(start + 12, fields.count)].enumerated().map { "\($0.offset + 1). \($0.element.name): \($0.element.samples.prefix(4).map { "“\($0.prefix(40))”" }.joined(separator: ", "))" }.joined(separator: "\n")
            do {
                let r = try await LanguageModelSession(model: model, instructions: "You classify the fields of a data table. For each numbered field decide which personal detail its values are, or notPersonal for technical values, product data, measurements, categories and free text. When in doubt choose notPersonal.")
                    .respond(to: part, generating: FieldAnswers.self, options: options)
                for a in r.content.fields { if let c = a.kind.category, a.field >= 1, a.field <= 12, start + a.field - 1 < fields.count { out.found[start + a.field - 1] = c } }
            } catch { out.isWhole = false; if Task.isCancelled { return out } }
        }
        return out
    }

    @Generable enum Topic: String {
        case names, faces, emails, phoneNumbers, postalAddresses, birthDates, userNames, companies, places, licensePlates, idNumbers, bankDetails, passwords, networkAddresses, links, deviceIDs, coordinates, qrCodes, fileMetadata, dates, moneyAmounts
        var category: Category {
            switch self {
            case .names: .person
            case .faces: .face
            case .emails: .email
            case .phoneNumbers: .phone
            case .postalAddresses: .address
            case .birthDates: .birthDate
            case .userNames: .username
            case .companies: .organization
            case .places: .place
            case .licensePlates: .plate
            case .idNumbers: .idNumber
            case .bankDetails: .bank
            case .passwords: .secret
            case .networkAddresses: .network
            case .links: .link
            case .deviceIDs: .device
            case .coordinates: .coordinates
            case .qrCodes: .code
            case .fileMetadata: .metadata
            case .dates: .date
            case .moneyAmounts: .money
            }
        }
    }
    @Generable struct Draft {
        @Guide(description: "kinds of details the user wants hidden; only kinds the user mentions") var hideKinds: [Topic]
        @Guide(description: "kinds of details the user wants to stay readable; only kinds the user mentions") var keepKinds: [Topic]
        @Guide(description: "specific names or terms from the request to hide, copied exactly") var hideTerms: [String]
        @Guide(description: "specific names or terms from the request that must stay readable, copied exactly") var keepTerms: [String]
        @Guide(description: "other things to hide that are not covered by the kinds, each as a short noun phrase") var otherThingsToHide: [String]
        @Guide(description: "true only if the user says that nothing else should be hidden") var onlyThese: Bool
    }

    static func plan(for wish: String) async -> Plan? {
        do {
            let r = try await LanguageModelSession(model: model, instructions: """
                An app removes personal details from files. The user says in their own words, in any language, what to hide and what to keep. \
                Turn the request into settings. Use only what the user says. Leave lists empty when the user says nothing about them.
                Example: "Remove everything but keep company names" gives keepKinds [companies].
                Example: "Only black out the faces" gives hideKinds [faces], onlyThese true.
                Example: "Also hide the project name Nightfall and all diagnoses" gives hideTerms [Nightfall], otherThingsToHide [diagnoses].
                """).respond(to: "Request: \(wish)", generating: Draft.self, options: options).content
            var p = Plan(); let l = wish.lowercased()
            p.hide = Set(r.hideKinds.map(\.category)); p.keep = Set(r.keepKinds.map(\.category)).subtracting(p.hide)
            // Terms must really be in the request.
            let keep = r.keepTerms.filter { $0.count > 1 && l.contains($0.lowercased()) }
            p.keepWords = keep; p.hideWords = r.hideTerms.filter { t in t.count > 1 && l.contains(t.lowercased()) && !keep.contains(t) }
            p.wishes = r.otherThingsToHide.filter { w in w.count > 2 && !p.hideWords.contains { $0.lowercased() == w.lowercased() } }
            p.only = r.onlyThese && (!p.hide.isEmpty || !p.hideWords.isEmpty || !p.wishes.isEmpty)
            return p
        } catch { return nil }
    }
}
