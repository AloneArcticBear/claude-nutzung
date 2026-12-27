//claude
import Foundation
import Network

/// Uhrzeit aus dem Internet. Zwischen zwei Abgleichen läuft sie mit einem Zähler weiter, den eine
/// verstellte Mac-Uhr nicht beeinflusst. Ohne Abgleich gilt die Mac-Uhr.
enum NetworkClock {
    private static let lock = NSLock()
    private static var anchor: (time: Date, counter: Double)?
    private static var enabled = true

    static var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set { lock.withLock { enabled = newValue } }
    }

    static var now: Date {
        lock.withLock {
            guard enabled, let anchor else { return Date() }
            return anchor.time.addingTimeInterval(counter() - anchor.counter)
        }
    }

    /// Um wie viele Sekunden die Mac-Uhr vorgeht, nil ohne Abgleich.
    static var macDeviation: TimeInterval? {
        lock.withLock { anchor.map { Date().timeIntervalSince($0.time) - (counter() - $0.counter) } }
    }

    /// nil verwirft den letzten Abgleich.
    static func set(_ time: Date?) {
        lock.withLock { anchor = time.map { ($0, counter()) } }
    }

    /// Sekunden seit dem Einschalten des Macs, Ruhezustand eingerechnet.
    static func counter() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    /// Fragt die Zeit ab. Bei einem Fehler bleibt der letzte Abgleich gültig.
    static func sync() async -> Bool {
        var time = try? await askTimeServer()
        if time == nil, testServer == nil { time = try? await askWebServer() }
        guard let time else { return false }
        set(time)
        return true
    }

    /// "server:port", nur für Tests gedacht.
    private static let testServer = ProcessInfo.processInfo.environment["CLAUDE_USAGE_TIME_SERVER"]

    /// Derselbe Zeitserver, den auch macOS benutzt.
    private static func askTimeServer() async throws -> Date {
        let parts = (testServer ?? "time.apple.com:123").split(separator: ":").map(String.init)
        guard parts.count == 2, let port = NWEndpoint.Port(parts[1]) else { throw URLError(.badURL) }
        let connection = NWConnection(host: .init(parts[0]), port: port, using: .udp)
        let request = NTP.request()
        let started = counter()
        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "zeitserver")
            var isDone = false
            func finish(_ result: Result<Date, Error>) {
                guard !isDone else { return }
                isDone = true
                connection.cancel()
                continuation.resume(with: result)
            }
            queue.asyncAfter(deadline: .now() + 5) { finish(.failure(URLError(.timedOut))) }
            connection.stateUpdateHandler = { if case .failed(let error) = $0 { finish(.failure(error)) } }
            connection.start(queue: queue)
            var sent = started
            connection.send(content: request, completion: .contentProcessed { error in
                sent = counter()
                if let error { finish(.failure(error)) }
            })
            connection.receiveMessage { data, _, _, error in
                if let data, let time = NTP.time(in: data, request: request, roundTrip: counter() - sent) { finish(.success(time)) }
                else { finish(.failure(error ?? URLError(.cannotParseResponse))) }
            }
        }
    }

    /// Falls ein Netzwerk Zeitserver sperrt: Uhrzeit aus der Antwort eines Webservers, auf etwa eine Sekunde genau.
    private static func askWebServer() async throws -> Date {
        var request = URLRequest(url: URL(string: "https://www.apple.com/")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let text = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date"), let date = formatter.date(from: text)
        else { throw URLError(.cannotParseResponse) }
        return date.addingTimeInterval(0.5)
    }
}

/// Das Nötigste vom Zeitprotokoll SNTP (RFC 4330).
enum NTP {
    /// Statt der eigenen Uhrzeit steht eine Zufallszahl darin, die der Server zurückschicken muss.
    static func request() -> Data {
        var data = Data(count: 48)
        data[0] = 0x23
        for index in 40..<48 { data[index] = .random(in: 0...255) }
        return data
    }

    /// Uhrzeit beim Eintreffen der Antwort, nil bei einer ungültigen Antwort.
    static func time(in answer: Data, request: Data, roundTrip: Double) -> Date? {
        let bytes = [UInt8](answer), sent = [UInt8](request)
        guard bytes.count >= 48, bytes[0] & 7 == 4, bytes[0] >> 6 != 3, (1...15).contains(bytes[1]),
              Array(bytes[24..<32]) == Array(sent[40..<48]), (0...4).contains(roundTrip) else { return nil }
        func seconds(_ start: Int) -> Double {
            let value = bytes[start..<start + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            // Die Zählung beginnt 1900 und 2036 wieder bei 0.
            let whole = Double(value >> 32) + (value >> 63 == 0 ? 4_294_967_296 : 0)
            return whole + Double(value & 0xFFFF_FFFF) / 4_294_967_296 - 2_208_988_800
        }
        let received = seconds(32), replied = seconds(40)
        guard bytes[40..<48].contains(where: { $0 != 0 }) else { return nil }
        return Date(timeIntervalSince1970: replied + max(0, roundTrip - max(0, replied - received)) / 2)
    }
}
