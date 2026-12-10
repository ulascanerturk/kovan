import Testing

@testable import KovanPersistence

@Suite("KovanPersistence module")
struct KovanPersistenceModuleTests {
    @Test("module name is the logging category")
    func moduleName() {
        #expect(KovanPersistenceModule.name == "KovanPersistence")
    }
}
