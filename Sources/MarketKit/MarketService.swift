import Foundation
import MarketShared
import SafeWeb

// The market helper's logic. Nothing here writes a file or logs anything. The key is part of the
// address, so a failure carries only its code: never an error's text, an address or a reply.

public struct MarketService: Sendable {
    private let transport: SafeTransport
    private let now: @Sendable () -> Date

    public init() { self.init(transport: SafeSessionTransport(host: MarketNames.host)) }

    init(transport: SafeTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport; self.now = now
    }

    public func search(key: String, text: String) async -> MarketReply<[MarketMatch]> {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard Self.safeKey(key), Self.safeText(text),
              let encoded = text.addingPercentEncoding(withAllowedCharacters: Self.unreserved)
        else { return MarketReply(failure: MarketFailure(.badRequest)) }
        return await answer("/api/search/" + encoded, key: key, more: "", read: Self.matches)
    }

    /// Always the last 366 days, so that no date of the owner's can reach the request.
    public func closes(key: String, symbol: String) async -> MarketReply<[MarketClose]> {
        guard Self.safeKey(key), Self.safeSymbol(symbol) else { return MarketReply(failure: MarketFailure(.badRequest)) }
        let from = Self.day(now().addingTimeInterval(-366 * 86_400))
        return await answer("/api/eod/" + symbol, key: key, more: "&from=" + from, read: Self.closeRows)
    }

    // MARK: - Request

    /// The only place a request is made: one for each call, never repeated.
    private func answer<T: Codable>(_ path: String, key: String, more: String,
                                    read: (Data) -> T?) async -> MarketReply<T> {
        func failed(_ code: MarketFailure.Code) -> MarketReply<T> { MarketReply(failure: MarketFailure(code)) }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = MarketNames.host
        parts.percentEncodedPath = path
        // The key and the date hold only characters that need no encoding.
        parts.percentEncodedQuery = "api_token=" + key + "&fmt=json" + more
        guard let url = parts.url, SafeAddress.allows(url, host: MarketNames.host) else { return failed(.badRequest) }
        // The app went away, so nothing is asked.
        if Task.isCancelled { return failed(.offline) }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let status: Int
        do {
            let (body, response) = try await transport.send(request)
            data = body
            status = response.statusCode
        } catch is RefusedAddress {
            return failed(.refused)
        } catch {
            return failed(.offline)
        }
        switch status {
        case 200..<300:
            guard let value = read(data) else { return failed(.unreadable) }
            return MarketReply(value: value)
        case 401: return failed(.wrongKey)
        case 402, 429: return failed(.limit)
        case 404: return failed(.notFound)
        case 500...: return failed(.offline)
        default: return failed(.refused)
        }
    }

    // MARK: - What may be sent

    private static let plain = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    private static let unreserved = CharacterSet(charactersIn: plain + "-._~")
    private static let named = Set(plain + "._-")

    static func safeKey(_ key: String) -> Bool {
        (1...100).contains(key.utf8.count) && key.allSatisfy { named.contains($0) }
    }

    /// No leading dot and no "..", which would ask another address.
    static func safeSymbol(_ symbol: String) -> Bool {
        (1...40).contains(symbol.utf8.count) && symbol.allSatisfy { named.contains($0) }
            && !symbol.hasPrefix(".") && !symbol.contains("..")
    }

    static func safeText(_ text: String) -> Bool {
        let barred: Set<Unicode.Scalar> = ["/", "?", "#", "\\"]
        return (1...80).contains(text.unicodeScalars.count) && text != "." && !text.contains("..")
            && !text.unicodeScalars.contains { barred.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }

    // MARK: - Reading answers

    private static func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    private static func isDay(_ text: String) -> Bool {
        text.range(of: #"^[1-9][0-9]{3}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
    }

    /// A field that is missing or of another kind reads as nil.
    private struct Found: Decodable {
        var code, exchange, name, type, country, currency, isin, date: String?
        var close: Decimal?

        enum Key: String, CodingKey {
            case code = "Code", exchange = "Exchange", name = "Name", type = "Type", country = "Country"
            case currency = "Currency", isin = "ISIN", close = "previousClose", date = "previousCloseDate"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func text(_ key: Key) -> String? { try? c.decode(String.self, forKey: key) }
            code = text(.code); exchange = text(.exchange); name = text(.name); type = text(.type)
            country = text(.country); currency = text(.currency); isin = text(.isin); date = text(.date)
            close = try? c.decode(Decimal.self, forKey: .close)
        }
    }

    private struct Row: Decodable {
        var date: String?
        var close: Decimal?
    }

    private static func matches(_ data: Data) -> [MarketMatch]? {
        guard let found = try? JSONDecoder().decode([Found].self, from: data) else { return nil }
        let matches = found.compactMap { f -> MarketMatch? in
            guard let code = f.code, !code.isEmpty, let exchange = f.exchange, !exchange.isEmpty else { return nil }
            return MarketMatch(code: code, exchange: exchange, name: f.name ?? "", type: f.type ?? "",
                               country: f.country ?? "", currency: f.currency ?? "",
                               isin: f.isin.flatMap { $0.isEmpty ? nil : $0 }, previousClose: f.close,
                               previousCloseDate: f.date.flatMap { isDay($0) ? $0 : nil })
        }
        return matches.isEmpty && !found.isEmpty ? nil : matches
    }

    private static func closeRows(_ data: Data) -> [MarketClose]? {
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return nil }
        let closes = rows.compactMap { row -> MarketClose? in
            guard let day = row.date, isDay(day), let close = row.close else { return nil }
            return MarketClose(day: day, close: close)
        }
        return closes.isEmpty && !rows.isEmpty ? nil : closes.sorted { $0.day < $1.day }
    }
}
