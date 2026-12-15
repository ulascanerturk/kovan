import Foundation
import Testing

@testable import KovanCore

@Suite("Local model server")
struct LocalModelServerTests {
    @Test(
        "only a plain root address on this Mac's loopback interface passes",
        arguments: [
            ("http://localhost:11434", true),
            ("http://localhost:1234/", true),
            ("http://LOCALHOST:1234", true),
            ("http://127.0.0.1:11434", true),
            ("http://127.8.9.10", true),
            ("https://localhost:8443", true),
            ("http://[::1]:11434", true),
            ("http://192.168.1.20:11434", false),
            ("http://10.0.0.5:1234", false),
            ("http://0.0.0.0:11434", false),
            ("http://example.com", false),
            ("http://localhost.example.com:11434", false),
            ("http://127.0.0.1.example.com", false),
            ("http://localhost@example.com", false),
            ("http://user:pass@localhost:11434", false),
            ("http://2130706433:11434", false),
            ("http://0x7f.0.0.1:11434", false),
            ("http://0127.0.0.1:11434", false),
            ("http://localhost.:11434", false),
            ("http://localhost:11434/v1", false),
            ("http://localhost:11434?x=1", false),
            ("http://localhost:11434#x", false),
            ("ftp://localhost", false),
            ("file:///tmp", false),
        ])
    func loopback(text: String, expected: Bool) throws {
        let url = try #require(URL(string: text))
        #expect(LocalModelServer.isLoopback(url) == expected, "\(text)")
    }

    @Test(
        "what the user typed becomes an address: scheme added, trailing slash dropped, anything else refused",
        arguments: [
            ("localhost:11434", "http://localhost:11434"),
            ("  http://localhost:1234/  ", "http://localhost:1234"),
            ("127.0.0.1:8080", "http://127.0.0.1:8080"),
            ("https://localhost:8443", "https://localhost:8443"),
            ("", nil),
            ("192.168.1.20:11434", nil),
            ("http://example.com", nil),
            ("localhost:11434/v1", nil),
            ("not a url", nil),
        ] as [(String, String?)])
    func address(text: String, expected: String?) {
        #expect(LocalModelServer.address(from: text)?.absoluteString == expected)
    }

    @Test("each product has its default address, its placeholder token and its name for Codex")
    func kinds() {
        let ollama = LocalModelServer(kind: .ollama)
        #expect(ollama.baseURL.absoluteString == "http://localhost:11434")
        #expect(ollama.usesDefaultAddress && ollama.isLoopback)
        #expect(ollama.kind.placeholderToken == "ollama")
        #expect(ollama.kind.codexProviderName == "ollama")

        let studio = LocalModelServer(kind: .lmStudio)
        #expect(studio.baseURL.absoluteString == "http://localhost:1234")
        #expect(studio.kind.placeholderToken == "lmstudio")
        #expect(studio.kind.codexProviderName == "lmstudio")
        #expect(studio.kind.productName == "LM Studio")
        #expect(!LocalModelServer(kind: .ollama, baseURL: URL(string: "http://127.0.0.1:9999")).usesDefaultAddress)
    }

    @Test("the stored form names the product by its raw value and the address as text")
    func stored() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(LocalModelServer(kind: .lmStudio))
        #expect(String(bytes: data, encoding: .utf8) == #"{"baseURL":"http://localhost:1234","kind":"lm-studio"}"#)
        #expect(try JSONDecoder().decode(LocalModelServer.self, from: data) == LocalModelServer(kind: .lmStudio))
    }

    private func profile(server: LocalModelServer?, model: String?) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Yerel", badgeLetter: "Y", colorToken: "account.teal",
            provider: server == nil ? .anthropic : .local, agent: .claudeCode, defaultModelID: model,
            localServer: server)
    }

    @Test("a local profile needs a loopback server and a model; a cloud profile needs neither")
    func validation() throws {
        let server = LocalModelServer(kind: .ollama)
        #expect(profile(server: server, model: "qwen-test").validationIssues(among: []).isEmpty)
        #expect(profile(server: server, model: nil).validationIssues(among: []) == [.localModelMissing])
        #expect(profile(server: server, model: "  ").validationIssues(among: []) == [.localModelMissing])

        let remote = LocalModelServer(kind: .ollama, baseURL: try #require(URL(string: "http://192.168.1.20:11434")))
        #expect(profile(server: remote, model: "qwen-test").validationIssues(among: []) == [.localServerNotLoopback])
        #expect(profile(server: nil, model: nil).validationIssues(among: []).isEmpty)
        #expect(profile(server: server, model: "m").isLocal)
        #expect(!profile(server: nil, model: nil).isLocal)
    }

    @Test("a profile stored before local servers existed decodes as a cloud profile")
    func decodesOlderProfile() throws {
        var object =
            try #require(
                try JSONSerialization.jsonObject(
                    with: try JSONEncoder().encode(profile(server: LocalModelServer(kind: .ollama), model: "m")))
                    as? [String: Any])
        object["localServer"] = nil
        #expect(object["offersKovanTools"] as? Bool == true)
        object["offersKovanTools"] = nil
        let decoded = try JSONDecoder().decode(
            AccountProfile.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(decoded.localServer == nil)
        #expect(decoded.offersKovanTools, "a profile from before the tools switch offers them")
    }
}
