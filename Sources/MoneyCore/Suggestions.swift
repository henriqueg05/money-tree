import Foundation

// A suggested label for a merchant no rule knows. A rule comes first, then what the owner chose
// before for the same name, then the model on the device. Nothing here labels anything.

private let modelSection = "model"
private let correctionsSection = "labelCorrections"

private struct ModelSettings: Codable {
    var off: Bool?
}

/// The owner picked another label than the one suggested.
public struct LabelCorrection: Codable, Equatable, Sendable {
    /// The merchant's cleaned name, as the model is told it.
    public var name: String
    public var moneyIn: Bool
    public var label: UUID
}

/// What the model is told about one merchant, and the labels it may answer with.
public struct LabelQuestion: Equatable, Sendable {
    public let instructions: String
    public let prompt: String
    public let field: ModelField
    let labels: [String: UUID]

    /// Nil when there is no model, when it fails, or when it answers with something else than a label.
    public func label(from model: any LocalModel) async -> UUID? {
        guard model.isAvailable,
              let answer = try? await model.choose(instructions: instructions, prompt: prompt, fields: [field]),
              let name = answer[field.name] else { return nil }
        return labels[name]
    }
}

public extension VaultData {
    static let correctionLimit = 20

    /// The owner switched the model off.
    var modelIsOff: Bool {
        get { (try? sections.value(ModelSettings.self, for: modelSection))?.off ?? false }
        set {
            // A section that cannot be read stays as it is.
            do {
                var settings = try sections.value(ModelSettings.self, for: modelSection) ?? ModelSettings()
                settings.off = newValue
                try sections.set(settings, for: modelSection)
            } catch {}
        }
    }

    /// Oldest first. Those whose label is gone are left out.
    var labelCorrections: [LabelCorrection] {
        let all = (try? sections.value([LabelCorrection].self, for: correctionsSection)) ?? []
        return all.filter { c in categories.contains { $0.id == c.label } }
    }

    /// Remembers the owner's choice for this merchant. Nothing is kept for transfers to or from someone.
    mutating func rememberCorrection(for rows: [Transaction], label: UUID) {
        rememberCorrections([(rows, label)])
    }

    /// The same for many merchants, reading and writing the section once.
    internal mutating func rememberCorrections(_ choices: [(rows: [Transaction], label: UUID)]) {
        let new = choices.compactMap { choice in
            Self.nameToAsk(choice.rows, key: nil).map {
                LabelCorrection(name: $0, moneyIn: Self.moneyIn(choice.rows), label: choice.label)
            }
        }
        guard !new.isEmpty else { return }
        do {
            var all = try sections.value([LabelCorrection].self, for: correctionsSection) ?? []
            for c in new {
                all.removeAll { $0.name == c.name && $0.moneyIn == c.moneyIn }
                all.append(c)
            }
            try sections.set(Array(all.suffix(Self.correctionLimit)), for: correctionsSection)
        } catch {}
    }

    /// The label a rule gives, else the one the owner chose before, else a merchant word. No model is asked.
    func knownLabel(for rows: [Transaction]) -> UUID? {
        Labeller(self).suggest(rows, asking: false).label
    }

    /// Nil when the model is not to be asked.
    func labelQuestion(for rows: [Transaction]) -> LabelQuestion? {
        Labeller(self).suggest(rows, asking: true).question
    }

    private static func moneyIn(_ rows: [Transaction]) -> Bool { total(of: rows) > 0 }

    /// The merchant's cleaned name without any word holding a digit. Never the owner's own name for it.
    /// Nil for a transfer to or from someone, or when nothing is left.
    private static func nameToAsk(_ rows: [Transaction], key: String?) -> String? {
        let transfer = #"(?<!\p{L})(TRF|TRANSF|TRANSFERENCIA|TR-IPS|MB WAY|MBWAY|P2P)(?!\p{L})"#
        guard let first = rows.first,
              !rows.contains(where: { $0.isTransfer || $0.text.folded.range(of: transfer, options: .regularExpression) != nil })
        else { return nil }
        let name = (key ?? first.text.merchantKey).cleanName.split(whereSeparator: \.isWhitespace)
            .filter { word in !word.contains { $0.isNumber || $0 == "•" } }
            .joined(separator: " ")
        return name.isEmpty ? nil : name
    }

    /// The rules, choices and words, prepared once so that many merchants can be gone through quickly.
    internal struct Labeller {
        private let matcher: Matcher
        private let words: BuiltInWords.Finder
        private let corrections: [LabelCorrection]
        private let ids: Set<UUID>
        private let modelIsOff: Bool
        private let instructions: String
        private let field: ModelField
        private let labels: [String: UUID]

        init(_ d: VaultData) {
            matcher = Matcher(d)
            words = BuiltInWords.Finder(d)
            let kept = d.labelCorrections
            corrections = kept
            ids = Set(d.categories.map(\.id))
            modelIsOff = d.modelIsOff
            let names = d.categories.map(\.name)
            labels = Dictionary(d.categories.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
            var text = "Choose the label that fits a merchant best.\nLabels: \(names.joined(separator: ", "))"
            let byID = Dictionary(d.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let examples = kept.compactMap { c in
                byID[c.label].map { "\(c.name), \(Self.direction(c.moneyIn)): \($0)" }
            }
            if !examples.isEmpty { text += "\nEarlier choices:\n" + examples.joined(separator: "\n") }
            instructions = text
            field = ModelField(name: "label", choices: names)
        }

        private static func direction(_ moneyIn: Bool) -> String { moneyIn ? "money in" : "money out" }

        /// The known label, or else, when `asking`, what to ask the model. `key` is the rows' merchant key
        /// when the caller has it already.
        func suggest(_ rows: [Transaction], key: String? = nil, asking: Bool) -> (label: UUID?, question: LabelQuestion?) {
            guard let first = rows.first else { return (nil, nil) }
            let key = key ?? first.text.merchantKey
            if let rule = matcher.category(for: first.text, key: key), ids.contains(rule) { return (rule, nil) }
            guard let name = VaultData.nameToAsk(rows, key: key) else { return (nil, nil) }
            let moneyIn = VaultData.moneyIn(rows)
            if let label = corrections.last(where: { $0.name == name && $0.moneyIn == moneyIn })?.label { return (label, nil) }
            if let label = words.category(for: first.text, moneyIn: moneyIn) { return (label, nil) }
            guard asking, !modelIsOff, !ids.isEmpty else { return (nil, nil) }
            let prompt = "Merchant: \(name)\nDirection: \(Self.direction(moneyIn))"
            return (nil, LabelQuestion(instructions: instructions, prompt: prompt, field: field, labels: labels))
        }
    }
}
