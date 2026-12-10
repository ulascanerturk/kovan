import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Local text file store")
struct TextFileStoreTests {
    private let store = LocalTextFileStore()

    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-textfile-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test("UTF-8 text is read with its stamp; Turkish characters survive")
    func readsText() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("notlar.md")
        try Data("# Başlık\nığüşöç İ\n".utf8).write(to: file)
        let contents = try await store.read(file)
        #expect(contents.text == "# Başlık\nığüşöç İ\n")
        #expect(!contents.hasByteOrderMark)
        #expect(contents.stamp.size == Data("# Başlık\nığüşöç İ\n".utf8).count)
    }

    @Test("a byte order mark is stripped when read and written back")
    func byteOrderMark() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("bom.txt")
        try Data([0xEF, 0xBB, 0xBF] + Array("merhaba".utf8)).write(to: file)
        let contents = try await store.read(file)
        #expect(contents.text == "merhaba")
        #expect(contents.hasByteOrderMark)
        _ = try await store.write("selam", to: file, byteOrderMark: true, expecting: contents.stamp)
        #expect(try Data(contentsOf: file) == Data([0xEF, 0xBB, 0xBF] + Array("selam".utf8)))
    }

    @Test("NUL bytes or invalid UTF-8 are not text")
    func notText() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("image.bin")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: binary)
        let latin = root.appendingPathComponent("latin1.txt")
        try Data([0x63, 0x61, 0x66, 0xE9]).write(to: latin)
        await #expect(throws: TextFileError.notText) { try await store.read(binary) }
        await #expect(throws: TextFileError.notText) { try await store.read(latin) }
    }

    @Test("a file over the limit is too large, a directory or missing file is not found")
    func limits() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let big = root.appendingPathComponent("big.log")
        try Data(repeating: 0x61, count: TextFileLimits.maximumSize + 1).write(to: big)
        await #expect(throws: TextFileError.tooLarge(TextFileLimits.maximumSize + 1)) { try await store.read(big) }
        await #expect(throws: TextFileError.notFound) { try await store.read(root) }
        await #expect(throws: TextFileError.notFound) {
            try await store.read(root.appendingPathComponent("missing.txt"))
        }
    }

    @Test("writing keeps the file's permissions and returns the new stamp")
    func keepsPermissions() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\necho 1\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let contents = try await store.read(script)
        let stamp = try await store.write(
            "#!/bin/sh\necho 2\n", to: script, byteOrderMark: false, expecting: contents.stamp)
        let attributes = try FileManager.default.attributesOfItem(atPath: script.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        #expect(try String(contentsOf: script, encoding: .utf8) == "#!/bin/sh\necho 2\n")
        #expect(await store.stamp(of: script) == stamp)
    }

    @Test("a symbolic link is written through to its target and stays a link")
    func followsLinks() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("real.txt")
        try Data("a".utf8).write(to: target)
        let link = root.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let contents = try await store.read(link)
        _ = try await store.write("b", to: link, byteOrderMark: false, expecting: contents.stamp)
        #expect(try String(contentsOf: target, encoding: .utf8) == "b")
        let type = try FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
    }

    @Test("a file changed on disk is not overwritten unless the write expects nothing")
    func conflict() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.swift")
        try Data("let a = 1\n".utf8).write(to: file)
        let contents = try await store.read(file)
        try Data("let a = 22\n".utf8).write(to: file)
        await #expect(throws: TextFileError.changedOnDisk) {
            try await store.write("let a = 3\n", to: file, byteOrderMark: false, expecting: contents.stamp)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "let a = 22\n")
        _ = try await store.write("let a = 3\n", to: file, byteOrderMark: false, expecting: nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "let a = 3\n")
    }

    @Test("a file deleted since it was read is a conflict; without an expectation it is created")
    func deletedMeanwhile() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("gone.txt")
        try Data("x".utf8).write(to: file)
        let contents = try await store.read(file)
        try FileManager.default.removeItem(at: file)
        await #expect(throws: TextFileError.changedOnDisk) {
            try await store.write("y", to: file, byteOrderMark: false, expecting: contents.stamp)
        }
        _ = try await store.write("y", to: file, byteOrderMark: false, expecting: nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "y")
    }
}
