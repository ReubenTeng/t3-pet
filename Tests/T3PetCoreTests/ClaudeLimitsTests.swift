import Foundation
import os
import Testing
@testable import T3PetCore

struct ClaudeLimitsTests {
    private let now = Date(timeIntervalSince1970: 1_795_514_400)
    private let fixtureValue = "fixture-placeholder-not-a-credential"

    private struct Runner: CommandRunner {
        let status: Int32
        let payload: Data
        let calls = OSAllocatedUnfairLock(initialState: 0)

        func run(_ path: String, _ args: [String]) async -> (status: Int32, stdout: Data) {
            calls.withLock { $0 += 1 }
            return (status, payload)
        }
    }

    private actor Client: HTTPClient {
        let status: Int
        let fixtureValue: String
        let shouldThrow: Bool
        private(set) var callCount = 0
        private(set) var validRequest = false

        init(status: Int = 200, fixtureValue: String, shouldThrow: Bool = false) {
            self.status = status
            self.fixtureValue = fixtureValue
            self.shouldThrow = shouldThrow
        }

        func get(_ url: URL, headers: [String: String]) async throws -> (Int, Data) {
            callCount += 1
            validRequest = url.absoluteString == "https://api.anthropic.com/api/oauth/usage"
                && headers["Authorization"] == "Bearer " + fixtureValue
                && headers["anthropic-beta"] == "oauth-2025-04-20"
            if shouldThrow { throw NSError(domain: fixtureValue, code: 1) }
            let json = #"{"five_hour":{"utilization":68,"resets_at":"2026-11-24T12:30:00.123Z"},"seven_day":{"utilization":31,"resets_at":null},"seven_day_opus":{"utilization":12},"seven_day_sonnet":null}"#
            return (status, Data(json.utf8))
        }
    }

    private func runner(status: Int32 = 0, expires: Date? = nil) -> Runner {
        let ms = Int64((expires ?? now + 3600).timeIntervalSince1970 * 1000)
        let json = #"{"claudeAiOauth":{"accessToken":"\#(fixtureValue)","expiresAt":\#(ms)}}"#
        return Runner(status: status, payload: Data(json.utf8))
    }

    @Test func returnsWindowsAndSendsExpectedHeaders() async throws {
        let http = Client(fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: runner(), http: http)
        guard case let .ok(windows, asOf) = await source.fetch(now: now) else { Issue.record("Expected windows"); return }
        #expect(windows.map(\.name) == ["5-hour", "Weekly", "Weekly (Opus)"])
        #expect(windows.map(\.usedPercent) == [68, 31, 12])
        #expect(windows.first?.resetsAt != nil)
        #expect(asOf == now)
        #expect(await http.validRequest)
    }

    @Test func expiredCredentialRequiresRefreshWithoutNetwork() async {
        let http = Client(fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: runner(expires: now - 1), http: http)
        #expect(await source.fetch(now: now) == .noData("open Claude Code to refresh"))
        #expect(await http.callCount == 0)
    }

    @Test func unauthorizedRequiresRefresh() async {
        let http = Client(status: 401, fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: runner(), http: http)
        #expect(await source.fetch(now: now) == .noData("open Claude Code to refresh"))
        #expect(await http.callCount == 1)
        await source.retry()
        #expect(await source.fetch(now: now + 1) == .noData("open Claude Code to refresh"))
        #expect(await http.callCount == 2)
    }

    @Test func deniedReadStopsUntilRetry() async {
        let denied = runner(status: 1)
        let http = Client(fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: denied, http: http)
        let initial = await source.fetch(now: now)
        guard case .noData = initial else { Issue.record("Expected no data"); return }
        #expect(await source.fetch(now: now + 3600) == initial)
        #expect(denied.calls.withLock { $0 } == 1)
        await source.retry()
        _ = await source.fetch(now: now + 3601)
        #expect(denied.calls.withLock { $0 } == 2)
        #expect(await http.callCount == 0)
    }

    @Test func cachesForFiveMinutes() async {
        let command = runner()
        let http = Client(fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: command, http: http)
        let first = await source.fetch(now: now)
        #expect(await source.fetch(now: now + 60) == first)
        #expect(await http.callCount == 1)
        #expect(command.calls.withLock { $0 } == 1)
        _ = await source.fetch(now: now + 300)
        #expect(await http.callCount == 2)
    }

    @Test func concurrentFetchesShareOnePoll() async {
        let http = Client(fixtureValue: fixtureValue)
        let source = ClaudeLimits(runner: runner(), http: http)
        async let first = source.fetch(now: now)
        async let second = source.fetch(now: now)
        let (firstResult, secondResult) = await (first, second)
        #expect(firstResult == secondResult)
        #expect(await http.callCount == 1)
    }

    @Test func networkErrorsDoNotExposeCredentials() async {
        let http = Client(fixtureValue: fixtureValue, shouldThrow: true)
        let source = ClaudeLimits(runner: runner(), http: http)
        let status = await source.fetch(now: now)
        #expect(!String(describing: status).contains(fixtureValue))
    }

    @Test func processRunnerCapturesOutputAndExitStatus() async {
        let result = await ProcessRunner().run("/bin/sh", ["-c", "printf fixture; exit 7"])
        #expect(result.status == 7)
        #expect(String(decoding: result.stdout, as: UTF8.self) == "fixture")
    }
}
