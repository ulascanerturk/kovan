import Testing

@testable import KovanCore

@Suite("ssh configuration host names")
struct SSHConfigHostsTests {
    @Test("Host lines give their names in order; patterns, comments and other keywords are skipped")
    func parse() {
        let text = """
            # my machines
            Host prod
              HostName api.example.com
              User deploy
              IdentityFile ~/.ssh/id_ed25519

            host   staging  db-1 "quoted name"
            Host=eq
            \tHost tabbed
            Host *
              ServerAliveInterval 60
            Host *.internal !bastion web?
            Match host prod
            HostName not-a-host-line
            Hostess x
            Include other
            Host prod
            """
        #expect(SSHConfigHosts.parse(text) == ["prod", "staging", "db-1", "quoted", "name", "eq", "tabbed"])
    }

    @Test("names ssh could read as an option or that hold a user are left out")
    func unsafeNames() {
        #expect(SSHConfigHosts.parse("Host -oProxyCommand=x ok user@host") == ["ok"])
    }

    @Test("an empty text has no names; the number of names is bounded")
    func bounds() {
        #expect(SSHConfigHosts.parse("").isEmpty)
        let many = (0..<500).map { "Host h\($0)" }.joined(separator: "\n")
        #expect(SSHConfigHosts.parse(many).count == SSHConfigHosts.maxHosts)
        // Windows line ends are line ends.
        #expect(SSHConfigHosts.parse("Host a\r\nHost b\r\n") == ["a", "b"])
    }
}
