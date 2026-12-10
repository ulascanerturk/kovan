import Testing

@testable import KovanTerminal

@Suite("KovanTerminal module")
struct KovanTerminalModuleTests {
    @Test("module name is the logging category")
    func moduleName() {
        #expect(KovanTerminalModule.name == "KovanTerminal")
    }
}
