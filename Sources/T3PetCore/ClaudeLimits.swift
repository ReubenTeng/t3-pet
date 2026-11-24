import Foundation

public protocol CommandRunner: Sendable {
    func run(_ path: String, _ args: [String]) async -> (status: Int32, stdout: Data)
}

public struct ProcessRunner: CommandRunner {
    public init() {}

    public func run(_ path: String, _ args: [String]) async -> (status: Int32, stdout: Data) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: Self.runProcess(path, args))
            }
        }
    }

    private static func runProcess(_ path: String, _ args: [String]) -> (status: Int32, stdout: Data) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: path)
        process.arguments = args
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, Data()) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

public protocol HTTPClient: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> (Int, Data)
}

public struct URLSessionHTTPClient: HTTPClient {
    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    public func get(_ url: URL, headers: [String: String]) async throws -> (Int, Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode, data)
    }
}

public actor ClaudeLimits {
    private struct Credentials: Decodable {
        struct OAuth: Decodable {
            let accessToken: String
            let expiresAt: Double
        }
        let claudeAiOauth: OAuth
    }

    private struct Poll: Sendable {
        let status: LimitStatus
        var paused = false
    }

    private let runner: any CommandRunner
    private let http: any HTTPClient
    private var last: (date: Date, poll: Poll)?
    private var inFlight: Task<Poll, Never>?

    public init(runner: any CommandRunner = ProcessRunner(), http: any HTTPClient = URLSessionHTTPClient()) {
        self.runner = runner
        self.http = http
    }

    public func fetch(now: Date) async -> LimitStatus {
        if let task = inFlight { return await task.value.status }
        if let last, last.poll.paused || now.timeIntervalSince(last.date) < 300 { return last.poll.status }
        let task = Task { [runner, http] in await Self.request(now: now, runner: runner, http: http) }
        inFlight = task
        let result = await task.value
        last = (now, result)
        inFlight = nil
        return result.status
    }

    public func retry() {
        last = nil
    }

    private static func request(now: Date, runner: any CommandRunner, http: any HTTPClient) async -> Poll {
        let result = await runner.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
        guard result.status == 0 else { return Poll(status: .noData("Claude Keychain access unavailable"), paused: true) }
        guard let account = try? JSONDecoder().decode(Credentials.self, from: result.stdout).claudeAiOauth,
              !account.accessToken.isEmpty else { return Poll(status: .noData("Claude credentials unavailable")) }
        let refresh = Poll(status: .noData("open Claude Code to refresh"))
        guard account.expiresAt > now.timeIntervalSince1970 * 1000 else { return refresh }

        do {
            let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
            let (code, data) = try await http.get(endpoint, headers: [
                "Authorization": "Bearer " + account.accessToken,
                "anthropic-beta": "oauth-2025-04-20",
            ])
            if code == 401 { return refresh }
            guard code == 200, let response = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return Poll(status: .noData("Claude usage unavailable"))
            }
            let extras = response.keys.filter { $0.hasPrefix("seven_day_") }.sorted()
            let windows = (["five_hour", "seven_day"] + extras).compactMap { key -> LimitWindow? in
                guard let window = response[key] as? [String: Any],
                      let percent = window["utilization"] as? Double, percent.isFinite else { return nil }
                let name: String = switch key {
                case "five_hour": "5-hour"
                case "seven_day": "Weekly"
                default: "Weekly (\(key.dropFirst("seven_day_".count).replacingOccurrences(of: "_", with: " ").capitalized))"
                }
                return LimitWindow(name: name, usedPercent: percent, resetsAt: parseISO8601(window["resets_at"] as? String))
            }
            return Poll(status: windows.isEmpty ? .noData("No Claude usage windows") : .ok(windows, asOf: now))
        } catch {
            return Poll(status: .noData("Claude usage unavailable"))
        }
    }
}
