import Testing

@testable import KovanCore

@Suite("KovanCore module")
struct KovanCoreModuleTests {
    @Test("module name is the logging category")
    func moduleName() {
        #expect(KovanCoreModule.name == "KovanCore")
    }
}
