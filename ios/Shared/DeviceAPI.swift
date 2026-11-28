import Foundation

/// Calls the `device-event` edge function using the per-device secret.
/// Used by the extensions, which have no user session, and by the app as a fallback.
enum DeviceAPI {
    enum EventType: String {
        case heartbeat
        case requestUnlock = "request_unlock"
        case breakGlassDone = "break_glass_done"
        case creditUsed = "credit_used"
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
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            completion?(ok)
        }.resume()
        return true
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
            status = (response as? HTTPURLResponse)?.statusCode
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return status
    }
}
