import Foundation

/// One day's allowance as it was used.
struct AllowanceDay: Codable, Equatable {
    /// Minutes used before the count last started from nothing (a second lock the same day).
    var base = 0
    /// Each mark: the minute of the day, and the minutes used by then.
    var marks: [[Int]] = []
    /// The minute of the day it ran out.
    var doneAt: Int?

    var total: Int { marks.last?.last ?? 0 }

    /// Minutes used by a minute of the day.
    func used(by minute: Int) -> Int { marks.last { $0[0] <= minute }?[1] ?? 0 }

    /// Minutes used between two minutes of the day. A mark says how much was
    /// used by then, so its minutes are the ones just before it. Marks can come
    /// late and all at once: then they fill the time since the one before.
    func used(from: Int, to: Int) -> Double {
        var sum = 0.0, before = 0, used = 0
        for mark in marks {
            let minutes = mark[1] - used, start = max(before, mark[0] - minutes)
            if mark[0] > start {
                sum += Double(minutes * max(0, min(mark[0], to) - max(start, from))) / Double(mark[0] - start)
            } else if mark[0] >= from, mark[0] < to {
                sum += Double(minutes)
            }
            (before, used) = (mark[0], mark[1])
        }
        return sum
    }

    /// Screen Time has counted `used` minutes since the count started.
    mutating func note(used: Int, at minute: Int) {
        let sum = base + used
        guard sum > total else { return }
        // The clock can be set back: the marks still go forward.
        let minute = max(minute, marks.last?.first ?? 0)
        if marks.last?.first == minute { marks.removeLast() }
        marks.append([minute, sum])
    }

    mutating func ranOut(at minute: Int) {
        if doneAt == nil { doneAt = max(minute, marks.last?.first ?? 0) }
    }

    /// The count starts from nothing again; what was used stays used.
    mutating func startAgain() { base = total }
}

/// How much of the daily allowance was used, day by day, for the statistics
/// page. It stays on this phone, in a folder of the App Group apart for each
/// account: never sent anywhere, and gone with the app. A file a month, so the
/// monitor extension only ever reads a small one.
enum AllowanceLog {
    typealias Month = [String: AllowanceDay]

    private static let lock = NSLock()
    /// The last months kept, this one included.
    static let monthsKept = 13

    // MARK: Writing

    /// Called by the app with whoever is signed in. The first time, today
    /// becomes the first day counted, with what is known of it.
    static func start(owner: String) {
        let owner = owner.lowercased()
        SharedStore.defaults.set(owner, forKey: "allowanceLogOwner")
        guard since == nil, let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(key(SharedStore.trustedNow).utf8).write(to: folder.appendingPathComponent("since"), options: .atomic)
        let used = SharedStore.allowanceUsedToday
        if used > 0 { change { $0.note(used: used, at: $1) } }
    }

    static func note(used: Int) { change { $0.note(used: used, at: $1) } }
    static func ranOut() { change { $0.ranOut(at: $1) } }
    static func startAgain() { change { day, _ in day.startAgain() } }

    /// The account is gone: so are its numbers.
    static func forget(owner: String) {
        guard let root else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent(owner.lowercased(), isDirectory: true))
    }

    private static func change(_ edit: (inout AllowanceDay, Int) -> Void) {
        guard let folder else { return }
        lock.lock()
        defer { lock.unlock() }
        let now = SharedStore.trustedNow
        let day = key(now), file = folder.appendingPathComponent(String(day.prefix(7)) + ".json")
        let new = !FileManager.default.fileExists(atPath: file.path)
        var month = read(file)
        let before = month[day] ?? AllowanceDay()
        var after = before
        edit(&after, minute(of: now))
        guard after != before else { return }
        month[day] = after
        guard let data = try? JSONEncoder().encode(month) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        if new { clearOut(folder) }
    }

    private static func clearOut(_ folder: URL) {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.sorted()
        for name in files.dropLast(monthsKept) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: Reading

    /// The first day counted, "2026-12-26". Nil before the first one.
    static var since: String? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("since")) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Every day kept.
    static func all() -> Month {
        guard let folder else { return [:] }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        return files.reduce(into: [:]) { days, name in
            days.merge(read(folder.appendingPathComponent(name))) { _, new in new }
        }
    }

    private static func read(_ file: URL) -> Month {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode(Month.self, from: data)) ?? [:]
    }

    // MARK: Days and places

    /// "2026-12-25", in the phone's time zone. They sort by date.
    static func key(_ date: Date, calendar: Calendar? = nil) -> String {
        let c = (calendar ?? gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func minute(of date: Date, calendar: Calendar? = nil) -> Int {
        let c = (calendar ?? gregorian).dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private static var gregorian: Calendar { Calendar(identifier: .gregorian) }

    private static var root: URL? {
        SharedStore.folder?.appendingPathComponent("AllowanceLog", isDirectory: true)
    }

    private static var folder: URL? {
        guard let owner = SharedStore.defaults.string(forKey: "allowanceLogOwner") else { return nil }
        return root?.appendingPathComponent(owner, isDirectory: true)
    }
}
