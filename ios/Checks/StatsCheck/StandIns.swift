import Foundation

// What AllowanceLog needs from the app, without an iPhone: a clock that can be
// set, and a temporary folder for the App Group's.

enum SharedStore {
    static var folder: URL? { FileManager.default.temporaryDirectory.appendingPathComponent("stats-check", isDirectory: true) }
    static var defaults: UserDefaults { .standard }
    nonisolated(unsafe) static var now = Date()
    nonisolated(unsafe) static var used = 0
    static var trustedNow: Date { now }
    static var allowanceUsedToday: Int { used }
}
