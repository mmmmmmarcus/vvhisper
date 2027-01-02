import Foundation

struct WeeklyDictation {
    static let limit = 500
    static let proKey = "dictation.proExpiration"
    var root: URL? = VoiceIPC.root
    var defaults: UserDefaults = VoiceConfiguration.defaults
    var zone = TimeZone.current

    struct Usage: Codable {
        let start: Date
        var count = 0
        var holds: Set<UUID> = []
    }

    struct Status {
        let used: Int
        let reset: Date
        let pro: Bool
        var allowed: Bool { pro || used < limit }
    }

    // Count graphemes, keeping contractions and decimal numbers together.
    static func units(_ text: String) -> Int {
        enum Kind { case letter, digit, other }
        var last = Kind.other
        var count = 0
        for i in text.indices {
            let c = text[i]
            let value = text[i].unicodeScalars.first!
            if value.properties.isIdeographic || value.value == 0x3007 {
                count += 1
                last = .other
            } else if c.isNumber && !c.unicodeScalars.contains(where: { $0.value == 0x20E3 }) {
                if last != .digit { count += 1 }
                last = .digit
            } else if c.isLetter {
                if last != .letter { count += 1 }
                last = .letter
            } else {
                let next = text.index(after: i)
                if next < text.endIndex {
                    if last == .letter && (c == "'" || c == "’") && text[next].isLetter { continue }
                    if last == .digit && (c == "." || c == ",") && text[next].isNumber { continue }
                }
                last = .other
            }
        }
        return count
    }

    func status(at now: Date = Date()) throws -> Status {
        try access(at: now, charge: nil)
    }

    // Only the keyboard writes usage. The host reads atomic snapshots. No text
    // or audio is persisted for metering, and retries share the hold ID.
    @discardableResult
    func commit(id: UUID, units: Int, at now: Date = Date()) throws -> Status {
        try access(at: now, charge: (id, units))
    }

    private func access(at now: Date, charge: (UUID, Int)?) throws -> Status {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              let file = root?.appendingPathComponent("weekly-dictation-v1.json") else {
            throw CocoaError(.fileReadUnknown)
        }
        let pro = defaults.double(forKey: Self.proKey) > now.timeIntervalSince1970
        if ServiceSession.baseURL != nil,
           let data = defaults.data(forKey: "voiceQuotaSnapshot.v1"),
           let state = try? JSONDecoder().decode(CloudQuota.Snapshot.self, from: data),
           state.reset > now.timeIntervalSince1970 {
            let extra = pro ? 0 : charge?.1 ?? 0
            return Status(used: min(Self.limit, state.used + extra),
                          reset: Date(timeIntervalSince1970: state.reset), pro: pro)
        }
        var usage = Usage(start: week.start)
        do {
            let saved = try JSONDecoder().decode(Usage.self, from: Data(contentsOf: file))
            if saved.start >= week.start { usage = saved }
        } catch CocoaError.fileReadNoSuchFile { }
        if let (id, amount) = charge, !pro, amount > 0, usage.count < Self.limit,
           usage.holds.insert(id).inserted {
            usage.count += min(amount, Self.limit - usage.count)
            try JSONEncoder().encode(usage).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return Status(used: usage.count, reset: week.end, pro: pro)
    }
}
