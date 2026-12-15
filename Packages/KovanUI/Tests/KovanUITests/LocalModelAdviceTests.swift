import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// What the account form and the launcher say about a local model's context (ADR-0022, 2026-12-15).
@Suite("Local model advice")
struct LocalModelAdviceTests {
    private func model(_ id: String, max: Int? = 131_072, loaded: Bool? = nil, context: Int? = nil) -> CatalogModel {
        CatalogModel(
            id: id, display: id, short: id, contextWindow: max, isLoaded: loaded, loadedContextWindow: context)
    }

    @Test("a model loaded with too little context is named with what it has and the command that fixes it")
    func tooSmall() {
        let models = [model("acme/coder-20b", loaded: true, context: 8192)]
        let advice = LocalModelAdvice.advice(for: "acme/coder-20b", in: models, kind: .lmStudio)
        #expect(advice == .tooSmall(loaded: 8192, command: "lms load acme/coder-20b -c 65536"))
        #expect(advice?.isWarning == true)
        #expect(advice?.command == "lms load acme/coder-20b -c 65536")
        #expect(advice?.text.isEmpty == false)
    }

    @Test("enough context needs no word; the threshold is 32,000 tokens")
    func enough() {
        let fine = [model("a", loaded: true, context: 32_768), model("b", loaded: true, context: 31_999)]
        #expect(LocalModelAdvice.advice(for: "a", in: fine, kind: .lmStudio) == nil)
        #expect(LocalModelAdvice.advice(for: "b", in: fine, kind: .lmStudio)?.isWarning == true)
        #expect(LocalModelAdvice.advice(for: nil, in: fine, kind: .lmStudio) == nil)
        #expect(LocalModelAdvice.advice(for: "", in: fine, kind: .lmStudio) == nil)
    }

    @Test("a model that is not loaded would be loaded with the server's default: say so before the session")
    func notLoaded() {
        let models = [model("acme/idle", loaded: false)]
        #expect(
            LocalModelAdvice.advice(for: "acme/idle", in: models, kind: .lmStudio)
                == .notLoaded(command: "lms load acme/idle -c 65536"))
    }

    @Test("the command asks for no more than the model holds, and for nothing when that is too little")
    func commandBounds() {
        #expect(
            LocalModelAdvice.loadCommand(for: model("mid", max: 40_000), kind: .lmStudio) == "lms load mid -c 40000")
        #expect(LocalModelAdvice.loadCommand(for: model("tiny", max: 8192), kind: .lmStudio) == nil)
        #expect(LocalModelAdvice.loadCommand(for: model("any"), kind: .ollama) == nil)
        #expect(LocalModelAdvice.shellQuoted("google/gemma-4-12b-qat") == "google/gemma-4-12b-qat")
        #expect(LocalModelAdvice.shellQuoted("my model; rm") == "'my model; rm'")
        #expect(LocalModelAdvice.shellQuoted("it's") == #"'it'\''s'"#)
    }

    @Test("where the server does not say how a model is loaded, the general requirement is shown as a hint")
    func general() {
        // Ollama's list has no state; a name typed by hand is in no list.
        let ollama = LocalModelAdvice.advice(for: "qwen3.5", in: [model("qwen3.5")], kind: .ollama)
        #expect(ollama == .general(.ollama))
        #expect(ollama?.isWarning == false)
        #expect(ollama?.command == "OLLAMA_CONTEXT_LENGTH=64000 ollama serve")
        let typed = LocalModelAdvice.advice(for: "typed-by-hand", in: [], kind: .lmStudio)
        #expect(typed == .general(.lmStudio))
        #expect(typed?.command == nil)
    }

    @Test("every advice has its text in both languages")
    func texts() {
        for key in [
            "accounts.local.context.small", "accounts.local.context.notLoaded",
            "accounts.local.context.general.lmStudio", "accounts.local.context.general.ollama",
            "accounts.local.context.copy", "accounts.local.context.copied",
        ] {
            for language in ["en", "tr"] {
                #expect(Strings.text(key, language: language) != key, "\(key) in \(language)")
            }
        }
    }
}
