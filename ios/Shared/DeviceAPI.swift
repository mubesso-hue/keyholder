import Foundation

/// Calls the `device-event` edge function using the per-device secret.
/// Used by the extensions, which have no user session, and by the app as a fallback.
enum DeviceAPI {
    enum EventType: String {
        case heartbeat
        case requestUnlock = "request_unlock"
        case breakGlassDone = "break_glass_done"
        case creditUsed = "credit_used"
        /// Asks whether the device's account still has a block on.
        case status
        /// Starts time saved earlier, from the locked-app page.
        case useTime = "use_time"
    }

    @discardableResult
    static func post(_ type: EventType,
                     payload: [String: Any] = [:],
                     completion: ((Bool) -> Void)? = nil) -> Bool {
        guard let secret = SharedStore.deviceSecret, !secret.isEmpty else {
            completion?(false)
            return false
        }

        var request = URLRequest(url: SharedConfig.functionsURL.appendingPathComponent("device-event"))
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(SharedConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SharedConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = ["secret": secret, "type": type.rawValue, "payload": payload]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            completion?(false)
            return false
        }
        request.httpBody = data

        URLSession.shared.dataTask(with: request) { _, response, _ in
            SharedStore.noteServerTime(response)
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            completion?(ok)
        }.resume()
        return true
    }

    /// Whether the account this phone's secret belongs to still has a block
    /// on. False when it has none, or the server no longer knows the device.
    /// Nil when the server couldn't be asked.
    static func ownerHasActiveBlock() async -> Bool? {
        guard let secret = SharedStore.deviceSecret, !secret.isEmpty else { return false }
        var request = URLRequest(url: SharedConfig.functionsURL.appendingPathComponent("device-event"))
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(SharedConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SharedConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject:
            ["secret": secret, "type": EventType.status.rawValue, "payload": [String: Any]()])
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        SharedStore.noteServerTime(http)
        if http.statusCode == 401 { return false }
        guard http.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = body["active"] as? Bool else { return nil }
        return active
    }

    /// Sends the event and waits for the server's answer. Nil when it couldn't
    /// be reached in time or refused.
    static func answer(to type: EventType, payload: [String: Any] = [:], timeout: TimeInterval = 4) -> [String: Any]? {
        guard let secret = SharedStore.deviceSecret, !secret.isEmpty else { return nil }
        var request = URLRequest(url: SharedConfig.functionsURL.appendingPathComponent("device-event"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(SharedConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SharedConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["secret": secret, "type": type.rawValue, "payload": payload]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data

        let done = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            SharedStore.noteServerTime(response)
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let data {
                result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return result
    }

    /// Sends the event and waits for the answer: the HTTP status, or nil when
    /// the server couldn't be reached in time. For the extensions, whose
    /// callbacks have to decide before they return.
    static func postAndWait(_ type: EventType, payload: [String: Any] = [:], timeout: TimeInterval = 8) -> Int? {
        guard let secret = SharedStore.deviceSecret, !secret.isEmpty else { return nil }
        var request = URLRequest(url: SharedConfig.functionsURL.appendingPathComponent("device-event"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(SharedConfig.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(SharedConfig.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["secret": secret, "type": type.rawValue, "payload": payload]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data

        let done = DispatchSemaphore(value: 0)
        var status: Int?
        URLSession.shared.dataTask(with: request) { _, response, _ in
            SharedStore.noteServerTime(response)
            status = (response as? HTTPURLResponse)?.statusCode
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return status
    }
}
