import Foundation

/// What a party calls its money. It is only worth what its members make of it.
public struct Currency: Codable, Equatable, Sendable {
    public static let standard = Currency(singular: "tuble", plural: "tubles")
    public static let longestName = 24

    public let singular: String
    public let plural: String

    private init(singular: String, plural: String) {
        self.singular = singular
        self.plural = plural
    }

    /// `nil` without a name. Without a word for a single one, it makes a guess that works for most.
    public init?(plural: String, singular: String = "") {
        guard let plural = plural.trimmed(to: Self.longestName) else { return nil }
        let ending = ["atoes", "sses", "shes", "ches", "xes"].contains(where: plural.hasSuffix) ? 2 : plural.hasSuffix("s") ? 1 : 0
        let guess = plural.count > ending ? String(plural.dropLast(ending)) : plural
        self.init(singular: singular.trimmed(to: Self.longestName) ?? guess, plural: plural)
    }

    /// The name on its own, rather than in the middle of a sentence.
    public var title: String { plural.prefix(1).uppercased() + plural.dropFirst() }

    public func describe(_ amount: Int) -> String {
        "\(amount.formatted()) \(amount == 1 ? singular : plural)"
    }
}

/// What a rider thought a ride was worth. It adds to what the driver has, but takes nothing from the rider, so nobody runs into debt by
/// needing a ride.
public struct Payment: Codable, Equatable, Sendable {
    public static let range = 1...1000

    struct NotPayable: LocalizedError {
        var errorDescription: String? { "This ride can’t be paid for anymore" }
        var recoverySuggestion: String? { "Check your ride history." }
    }

    let trip: Trip.ID
    public let rider: MemberID
    public let driver: MemberID
    public let amount: Int
    let paidAt: Date

    init(_ amount: Int, for trip: Trip, at now: Date) {
        self.trip = trip.id
        rider = trip.rider
        driver = trip.driver
        self.amount = min(max(amount, Self.range.lowerBound), Self.range.upperBound)
        paidAt = now
    }
}

/// Something a member would like from another in return for what they have earned. The other one is free to say no.
public struct Favor: Codable, Equatable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable {
        case asked, promised, declined, withdrawn
    }

    public enum Action: CaseIterable, Sendable {
        case promise, decline, withdraw
    }

    /// The favor no longer allows the action, because the other one was faster.
    struct MovedOn: LocalizedError {
        var errorDescription: String? { "The favor just changed" }
        var recoverySuggestion: String? { "Take another look." }
    }

    struct TooExpensive: LocalizedError {
        let currency: Currency
        var errorDescription: String? { "You don’t have enough \(currency.plural)" }
        var recoverySuggestion: String? { "Give someone a ride to earn more." }
    }

    struct HelperGone: LocalizedError {
        var errorDescription: String? { "They’ve left the party" }
        var recoverySuggestion: String? { "Ask someone else." }
    }

    public static let longestText = 200

    public let id: UUID
    public let asker: MemberID
    public let helper: MemberID
    public let text: String
    public let price: Int
    let askedAt: Date
    private(set) var changedAt: Date
    private(set) var status = Status.asked

    init(_ text: String, by asker: MemberID, from helper: MemberID, for price: Int, at now: Date) {
        id = UUID()
        self.asker = asker
        self.helper = helper
        self.text = text.trimmed(to: Self.longestText) ?? ""
        self.price = max(1, price)
        askedAt = now
        changedAt = now
    }

    public var isOpen: Bool { status == .asked }
    public var isPromised: Bool { status == .promised }

    func asksTheSame(as other: Favor) -> Bool {
        (asker, helper, text, price) == (other.asker, other.helper, other.text, other.price)
    }

    func applying(_ action: Action, by member: MemberID, at now: Date) throws(MovedOn) -> Favor {
        var favor = self
        favor.changedAt = now
        switch (action, status) {
        case (.promise, .asked) where member == helper: favor.status = .promised
        case (.decline, .asked) where member == helper: favor.status = .declined
        case (.withdraw, .asked) where member == asker: favor.status = .withdrawn
        // Already done, by an attempt whose reply got lost.
        case (.promise, .promised) where member == helper, (.decline, .declined) where member == helper: return self
        case (.withdraw, .withdrawn) where member == asker: return self
        default: throw MovedOn()
        }
        return favor
    }
}

/// How much someone has.
public struct Balance: Equatable, Identifiable, Sendable {
    public let member: Member
    public let amount: Int

    public var id: MemberID { member.id }
}

/// One line in the party's books.
public enum Entry: Equatable, Identifiable, Sendable {
    case payment(Payment)
    case favor(Favor)

    public var id: UUID {
        switch self {
        case .payment(let payment): payment.trip
        case .favor(let favor): favor.id
        }
    }

    public var date: Date {
        switch self {
        case .payment(let payment): payment.paidAt
        case .favor(let favor): favor.changedAt
        }
    }
}

extension Party {
    func payableTrip(_ id: Trip.ID, by rider: MemberID) -> Trip? {
        guard let trip = trips[id], trip.rider == rider, payments[id] == nil else { return nil }
        guard members[rider] != nil, members[trip.driver] != nil else { return nil }
        return trip
    }

    private var chargedFavors: some Sequence<Favor> {
        favors.values.lazy.filter { $0.isOpen || $0.isPromised }
    }

    /// What someone has earned with rides and not spent. A favor costs them from the moment they ask, so that they can't spend the same
    /// money twice, until the answer is no.
    public func balance(of member: MemberID) -> Int {
        let earned = payments.values.reduce(0) { $1.driver == member ? $0 + $1.amount : $0 }
        let spent = chargedFavors.reduce(0) { $1.asker == member ? $0 + $1.price : $0 }
        return earned - spent
    }

    /// Everyone who is still in the party, starting with the richest.
    public var balances: [Balance] {
        var amounts: [MemberID: Int] = [:]
        for payment in payments.values { amounts[payment.driver, default: 0] += payment.amount }
        for favor in chargedFavors { amounts[favor.asker, default: 0] -= favor.price }
        let balances = members.values.map { Balance(member: $0, amount: amounts[$0.id, default: 0]) }
        return balances.sorted { ($1.amount, $0.member.name) < ($0.amount, $1.member.name) }
    }

    /// What was paid, and which favors got an answer, newest first.
    public var entries: [Entry] {
        let answered = favors.values.filter { $0.status == .promised || $0.status == .declined }
        let entries = payments.values.map(Entry.payment) + answered.map(Entry.favor)
        return entries.sorted { $0.date > $1.date }
    }

    /// The favors that `member` has asked for or has been asked for, and that nobody has answered. Oldest first.
    func openFavors(of member: MemberID) -> [Favor] {
        favors.values.filter { $0.isOpen && ($0.asker == member || $0.helper == member) }.sorted { $0.askedAt < $1.askedAt }
    }

    public func payment(for trip: Trip) -> Payment? { payments[trip.id] }
}
