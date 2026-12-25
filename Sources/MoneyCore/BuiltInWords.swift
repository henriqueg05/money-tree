import Foundation

/// Fixed merchant words per category. They suggest a label only when no rule of the owner's and no
/// earlier choice of his fits. They never write a rule and never label anything by themselves.
enum BuiltInWords {
    private struct Group {
        let name: String
        let role: CategoryRole?
        let words: [String]
    }

    /// A category is found by its role when the starter gave it one, else by its starter name.
    private static let groups: [Group] = [
        Group(name: "Groceries", role: nil, words: [
            "MEU SUPER", "AMANHECER", "SPAR", "COVIRAN", "FROIZ", "APOLONIA", "SUPERMERCADO", "MINIMERCADO", "MERCEARIA",
            "TALHO", "PEIXARIA", "FRUTARIA", "HIPERMERCADO", "MAKRO", "RECHEIO", "GLEBA",
        ]),
        Group(name: "Eating out", role: nil, words: [
            "H3", "TELEPIZZA", "DOMINOS", "PIZZA", "STARBUCKS", "VITAMINAS", "BURGUER", "HAMBURG", "TACO", "KEBAB", "CHURRASQ",
            "MARISQ", "TABERNA", "BISTRO", "GELAT", "GELADO", "CAFETARIA", "SNACK", "CANTINA", "BRUNCH", "SANDWICH", "SANDES",
            "PADEIRA", "RAMEN", "WOK", "GRILL", "STEAKHOUSE", "COCKTAIL", "DISCOTECA", "PUB", "COFFEE", "CREPE", "CHOCOLAT", "CERVEJ",
        ]),
        Group(name: "Transport", role: nil, words: [
            "CARRIS", "METROPOLITANO", "FERTAGUS", "TRANSTEJO", "REDE EXPRESSOS", "REDE EXPRESSO", "RYANAIR", "EASYJET", "TAP AIR",
            "VUELING", "INTERRAIL", "RENFE", "TRAINLINE", "UNIR",
        ]),
        Group(name: "Car and rides", role: nil, words: [
            "BP", "CEPSA", "PRIO", "SHELL", "PETROGAL", "FREENOW", "LIME", "BIRD", "EMEL", "TELPARK", "EMPARK", "SABA",
            "ESTACIONAMENTO", "PARQUE DE EST", "PORTAGEM", "ASCENDI", "NORAUTO", "MIDAS", "OFICINA", "INSPECAO",
        ]),
        Group(name: "Bills", role: .bills, words: [
            "NOWO", "WOO", "UZO", "GOLDENERGY", "ENDESA", "IBERDROLA", "AGUAS DE", "AGUAS DO", "SEGURO", "FIDELIDADE",
            "TRANQUILIDADE", "AGEAS", "ALLIANZ",
        ]),
        Group(name: "Health", role: nil, words: [
            "WELLS", "FARMA", "PARAFARMACIA", "DENTAL", "DENTISTA", "OPTICA", "MULTIOPTICAS", "LABORATORIO", "CUF", "LUSIADAS",
            "FISIOTERAPIA", "GYM", "GINASIO", "FITNESS", "SOLINCA", "HOLMES PLACE",
        ]),
        Group(name: "Education", role: nil, words: [
            "BERTRAND", "WOOK", "ALMEDINA", "LIVRARIA", "PAPELARIA", "STAPLES", "UPORTO", "FACULDADE", "COURSERA", "FOTOCOPIAS",
            "REPROGRAFIA",
        ]),
        Group(name: "Subscriptions", role: .subscriptions, words: [
            "ICLOUD", "PRIME VIDEO", "AMAZON PRIME", "TWITCH", "PATREON", "NOTION", "FIGMA", "GITHUB", "CANVA", "DROPBOX",
            "PLAYSTATION", "XBOX", "NINTENDO",
        ]),
        Group(name: "Shopping", role: nil, words: [
            "H AND M", "H&M", "PRIMARK", "PULL AND BEAR", "PULL&BEAR", "STRADIVARIUS", "MANGO", "LEFTIES", "SPRINGFIELD",
            "SPORT ZONE", "JD SPORTS", "FOOT LOCKER", "SHEIN", "TEMU", "ALIEXPRESS", "VINTED", "OLX", "EBAY", "RADIO POPULAR",
            "MEDIA MARKT", "PCDIGA", "GLOBALDATA", "LEROY MERLIN", "AKI", "TIGER", "SEPHORA", "DOUGLAS", "PRIMOR", "PERFUMES",
            "EL CORTE INGLES", "ZALANDO", "CTT", "BARBEARIA", "CABELEIREIRO",
        ]),
        Group(name: "Leisure", role: nil, words: [
            "UCI", "CINEMAS", "TICKETLINE", "BLUETICKET", "SEE TICKETS", "FEVER", "MUSEU", "TEATRO", "BOWLING", "PADEL", "BOOKING",
            "AIRBNB", "HOSTEL", "HOTEL", "FESTIVAL", "LIVRE TRANSITO",
        ]),
        Group(name: "Casino", role: nil, words: [
            "BET365", "LUCKIA", "NOSSAAPOSTA", "MOOSH", "BACANAPLAY", "888", "GOLDENPARK", "SOLVERDE", "EUROMILHOES", "RASPADINHA",
        ]),
        Group(name: "Cash withdrawals", role: nil, words: ["LEV ATM", "ATM"]),
        Group(name: "Bank fees", role: nil, words: ["COM MANUT", "MANUTENCAO CONTA", "IMP SELO", "JUROS DEVED"]),
        Group(name: "Income", role: .income, words: [
            "SALARIO", "REMUNERACAO", "SUBSIDIO", "REEMBOLSO IRS", "AUTORIDADE TRIBUTARIA", "SAS UP",
        ]),
    ]

    /// Only for money in. Money out to the tax office is not income.
    private static let moneyInOnly: Set<String> = ["AUTORIDADE TRIBUTARIA"]

    /// Each group's words, folded once.
    private static let prepared: [[(chars: [Character], moneyInOnly: Bool)]] = groups.map { group in
        group.words.map { (Array($0.folded), moneyInOnly.contains($0)) }
    }

    /// Which categories the groups stand for in this data, worked out once for many texts.
    struct Finder {
        private let ids: [UUID?]

        /// The role's category when the starter gave one and it still exists, else the category with the starter name.
        init(_ d: VaultData) {
            let names = Dictionary(d.categories.map { ($0.name.folded, $0.id) }, uniquingKeysWith: { first, _ in first })
            ids = groups.map { group in
                if let role = group.role, let c = d.categories.first(where: { $0.role == role }) { return c.id }
                return names[group.name.folded]
            }
        }

        /// The category of the longest word found at the start of a word in the text. Nil when none is found.
        /// Words of a category that the owner renamed (or deleted) are left out.
        func category(for text: String, moneyIn: Bool) -> UUID? {
            let folded = Array(text.folded)
            var best: (count: Int, id: UUID)?
            for (words, id) in zip(prepared, ids) {
                guard let id else { continue }
                for word in words where moneyIn || !word.moneyInOnly {
                    guard word.chars.count > (best?.count ?? 0), Matcher.found(word.chars, in: folded) else { continue }
                    best = (word.chars.count, id) // the earlier word wins among equal lengths
                }
            }
            return best?.id
        }
    }
}
