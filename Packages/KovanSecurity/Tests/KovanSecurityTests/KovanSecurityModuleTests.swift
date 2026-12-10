import Testing

@testable import KovanSecurity

@Suite("KovanSecurity module")
struct KovanSecurityModuleTests {
    @Test("module name is the logging category")
    func moduleName() {
        #expect(KovanSecurityModule.name == "KovanSecurity")
    }
}
