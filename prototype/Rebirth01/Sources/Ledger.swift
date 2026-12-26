import Foundation
import Combine

struct Proof: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let name: String
    let data: Data
    let isPDF: Bool
    var isFolio = false
    var isSample = false
    var usedTranscript = false
}

enum Category: String, CaseIterable, Codable, Sendable {
    case hotel, food, transport, shopping, other
}

// The day printed on a folio must not change when the traveller crosses time zones.
@propertyWrapper
struct LocalDay: Codable, Equatable, Sendable {
    private var components: DateComponents
    private static var calendar: Calendar { Calendar(identifier: .gregorian) }

    init(wrappedValue: Date) {
        components = Self.calendar.dateComponents([.year, .month, .day], from: wrappedValue)
    }

    var wrappedValue: Date {
        get { Self.calendar.date(from: components)! }
        set { self = LocalDay(wrappedValue: newValue) }
    }
}

struct Entry: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var merchant: String
    var amount: Decimal
    var currency: String
    @LocalDay var date: Date
    var category: Category
    var proofs: [Proof]

    var isComplete: Bool {
        !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !currency.isEmpty && amount > 0 && Money.validScale(amount, currency)
    }

    func matches(_ other: Entry) -> Bool {
        func key(_ name: String) -> String {
            name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return isComplete && other.isComplete && currency == other.currency && amount == other.amount &&
            Calendar(identifier: .gregorian).isDate(date, inSameDayAs: other.date) &&
            key(merchant) == key(other.merchant)
    }

    static func totals(_ entries: [Entry]) -> [(currency: String, amount: Decimal)] {
        let sums = entries.reduce(into: [String: Decimal]()) { $0[$1.currency, default: 0] += $1.amount }
        return sums.keys.sorted().map { ($0, sums[$0]!) }
    }
}

enum Money {
    static let common = ["CNY","CAD","USD","EUR","GBP","JPY","HKD","TWD","KRW","SGD","AUD","NZD","CHF","THB","MYR","VND","IDR","PHP","AED","MOP","INR"]
    static func digits(_ currency: String) -> Int {
        ["JPY","KRW","VND"].contains(currency) ? 0 : 2
    }
    static func validScale(_ amount: Decimal, _ currency: String) -> Bool {
        var value = amount, rounded = Decimal()
        NSDecimalRound(&rounded, &value, digits(currency), .plain)
        return amount == rounded
    }
    static func read(_ text: String) -> Decimal? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.range(of: #"^[0-9]{1,12}([.,][0-9]{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: s.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }
    static func number(_ amount: Decimal, _ code: String, grouped: Bool = true) -> String {
        let format = NumberFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.numberStyle = .decimal
        format.usesGroupingSeparator = grouped
        format.minimumFractionDigits = digits(code)
        format.maximumFractionDigits = digits(code)
        return format.string(from: amount as NSDecimalNumber) ?? "\(amount)"
    }
}

struct Draft: Identifiable, Equatable, Codable, Sendable {
    var entry: Entry
    var id: UUID { entry.id }
    var dateMissing = false
    var multiple = false
    var unreadable = false
    var originalParts: [Entry] = []

    static var blank: Draft {
        let local = Locale.current.currency?.identifier ?? "USD"
        return Draft(entry: Entry(merchant: "", amount: 0,
                                  currency: Money.common.contains(local) ? local : "USD",
                                  date: Date(), category: .other, proofs: []))
    }

    // A folio and a payment are only suggested together when their original evidence agrees.
    static func grouped(_ input: [Draft]) -> [Draft] {
        var result: [Draft] = []
        for incoming in input {
            // Never choose between several identical charges on the user's behalf.
            let unambiguous = input.filter { $0.entry.matches(incoming.entry) }.count == 2
            let index = result.firstIndex { existing in
                unambiguous && !existing.dateMissing && !incoming.dateMissing &&
                existing.entry.proofs.count == 1 && incoming.entry.proofs.count == 1 &&
                existing.entry.proofs[0].isFolio != incoming.entry.proofs[0].isFolio &&
                existing.entry.matches(incoming.entry)
            }
            if let index {
                let first = result[index].entry
                result[index].originalParts = [first, incoming.entry]
                result[index].entry.proofs += incoming.entry.proofs
                result[index].entry.category = .hotel
                if first.proofs[0].isFolio { result[index].entry.merchant = incoming.entry.merchant }
            } else {
                result.append(incoming)
            }
        }
        return result
    }
}

struct Book: Codable, Equatable {
    var inbox: [Draft] = []
    var entries: [Entry] = []

    mutating func stage(_ drafts: [Draft]) -> Int {
        var known = entries.flatMap(\.proofs) + inbox.flatMap(\.entry.proofs)
        let fresh = drafts.filter { draft in
            guard let proof = draft.entry.proofs.first else { return true }
            if known.contains(where: { $0.data == proof.data }) { return false }
            known.append(proof)
            return true
        }
        inbox.insert(contentsOf: Draft.grouped(fresh), at: 0)
        return drafts.count - fresh.count
    }

    mutating func split(_ draft: Draft) {
        guard let i = inbox.firstIndex(where: { $0.id == draft.id }), draft.originalParts.count > 1 else { return }
        inbox.replaceSubrange(i...i, with: draft.originalParts.map { Draft(entry: $0) })
    }

    mutating func post(_ entry: Entry, attachingTo matchID: UUID? = nil) throws {
        guard entry.isComplete else { throw BookError.invalid }
        if let matchID {
            guard let i = entries.firstIndex(where: { $0.id == matchID }),
                  entries[i].matches(entry), !entry.proofs.isEmpty else { throw BookError.invalid }
            entries[i].proofs += entry.proofs
            if entries[i].category == .other && entry.category == .hotel { entries[i].category = .hotel }
        } else if let i = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[i] = entry
        } else {
            entries.insert(entry, at: 0)
        }
        inbox.removeAll { $0.id == entry.id }
    }
}

enum BookError: Error { case invalid, unreadable, tooLarge }
