#if DEBUG
import Foundation
import ManagedSettings

/// Three made-up weeks for the habit test, in Debug builds launched with
/// `-StoreShot home -ShowTests -HabitSample`: the simulator has no Screen Time,
/// so this is the only way to see its pages filled in. Written to a folder of
/// its own, as the lines Screen Time's alerts would have left.
enum HabitSample {
    static func install(now: Date = Date()) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HabitSample", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // 0: turning into a habit. 1: maps, a lot but for a reason. 2: chess, late. 3: marked useful.
        let plan = HabitPlan(watched: Set(0..<104), coarse: [5, 20], close: [0, 1, 2, 3])
        let calendar = Calendar.current
        for back in 0...HabitRules.history {
            guard let date = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
            let midnight = calendar.startOfDay(for: date)
            var lines: [(Double, String)] = [(0, "began"), (0, "plan \(plan.line)")]
            let recent = back <= HabitRules.window
            // Opened again and again: a minute at a time, half an hour apart.
            for minute in 1...(recent ? 26 : 8) { lines.append((480 + Double(minute) * 30, "habit.a0.\(minute)")) }
            // Two drives.
            for minute in 1...(back % 3 == 0 ? 12 : 24) { lines.append((Double(minute > 12 ? 1_000 : 500) + Double(minute), "habit.a1.\(minute)")) }
            // One long game before bed.
            if back % 7 < 5 { for minute in 1...22 { lines.append((1_330 + Double(minute), "habit.a2.\(minute)")) } }
            for minute in 1...30 { lines.append((600 + Double(minute), "habit.a3.\(minute)")) }
            lines.append((1_200, "habit.phone.120"))
            if back % 2 == 1 { lines.append((1_350, "late.a0")) }
            if back % 7 < 5 { lines.append((1_380, "late.a2")) }
            let text = lines.map { "\(Int(midnight.timeIntervalSince1970 + $0.0 * 60)) \($0.1)" }
                .filter { back > 0 || Double($0.split(separator: " ")[0]) ?? 0 <= now.timeIntervalSince1970 }
            write(text.joined(separator: "\n") + "\n", "log-\(HabitWatch.dayName(date)).txt", in: folder)
        }
        write("\(Int(now.timeIntervalSince1970) - 86_400) 3 useful\n", "answers.txt", in: folder)

        var settings = HabitWatch.Settings()
        settings.on = true
        settings.watched = Array(0..<104)
        settings.coarse = plan.coarse
        settings.close = plan.close.sorted()
        settings.events = 496
        settings.startedAt = calendar.date(byAdding: .day, value: -HabitRules.history, to: now)
        settings.version = HabitWatch.version
        if let data = try? JSONEncoder().encode(settings) { try? data.write(to: folder.appendingPathComponent("settings.json")) }
        HabitWatch.sample = folder
    }

    private static func write(_ text: String, _ name: String, in folder: URL) {
        try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
#endif
