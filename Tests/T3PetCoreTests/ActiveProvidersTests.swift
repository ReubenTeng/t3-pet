import Foundation
import Testing
@testable import T3PetCore

struct ActiveProvidersTests {
    private func rows(_ json: String) -> [ProviderRow]? { ActiveProviders.parse(Data(json.utf8)) }

    @Test func defaultsToClaudeAndCodex() throws {
        let result = try #require(rows("{}"))
        #expect(result.map(\.provider) == [.claude, .codex])
        #expect(result.map(\.name) == ["Claude", "Codex"])
        #expect(result.allSatisfy { !$0.readsT3Database && $0.hasLimits })
    }

    @Test func followsEnabledFlagsAndOrder() throws {
        let result = try #require(rows("""
            {"providerInstances": {
              "codex": {"driver": "codex", "enabled": true},
              "antigravity": {"driver": "antigravity", "displayName": "Antigravity", "enabled": true,
                              "config": {"apiKey": "secret"}},
              "acpRegistry_gemini_cli": {"driver": "acpRegistry", "displayName": "Gemini CLI", "enabled": false},
              "opencode": {"driver": "opencode", "enabled": true},
              "cursor": {"driver": "cursor", "enabled": true, "displayName": ""}
            }}
            """))
        #expect(result.map(\.instanceId) == ["claudeAgent", "codex", "antigravity", "cursor", "opencode"])
        #expect(result.map(\.name) == ["Claude", "Codex", "Antigravity", "Cursor", "OpenCode"])
        #expect(result.map(\.readsT3Database) == [false, false, true, true, true])
        #expect(result[2].provider == .antigravity)
        #expect(result[3].provider == Provider(rawValue: "cursor"))
        #expect(!result[2].hasLimits)
    }

    @Test func disabledDefaultProviderIsHidden() throws {
        let result = try #require(rows(#"{"providerInstances": {"claudeAgent": {"driver": "claudeAgent", "enabled": false}}}"#))
        #expect(result.map(\.provider) == [.codex])
    }

    @Test func enabledGeminiCLIUsesItsLog() throws {
        let result = try #require(rows(#"{"providerInstances": {"acpRegistry_gemini_cli": {"driver": "acpRegistry", "enabled": true}}}"#))
        let gemini = try #require(result.last)
        #expect(gemini.provider == .geminiCLI && gemini.name == "Gemini CLI" && !gemini.readsT3Database)
    }

    @Test func invalidFileIsNil() {
        #expect(rows("not json") == nil)
        #expect(ActiveProviders.read(settingsFile: URL(filePath: "/nonexistent/settings.json")) == nil)
    }
}
