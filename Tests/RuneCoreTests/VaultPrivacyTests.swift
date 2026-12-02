import Foundation
import Testing
@testable import RuneCore

@Suite("Vault privacy")
struct VaultPrivacyTests {
    private let home = URL(fileURLWithPath: "/Users/sam", isDirectory: true)

    private func makeScratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-vault-privacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("A vault is protected when it sits anywhere inside a folder macOS keeps private", arguments: [
        ("Documents/Rune", ProtectedVaultLocation.documents),
        ("Documents", .documents),
        ("Documents/Obsidian/Work/Prompts", .documents),
        ("Desktop/Rune", .desktop),
        ("Downloads/Rune", .downloads),
        ("Library/Mobile Documents/com~apple~CloudDocs/Rune", .iCloudDrive)
    ])
    func protected(path: String, expected: ProtectedVaultLocation) {
        let vault = home.appendingPathComponent(path, isDirectory: true)
        #expect(ProtectedVaultLocation.containing(vault, homeDirectory: home) == expected)
    }

    @Test("Folders that only look similar are not protected", arguments: [
        "Rune",
        "Documents Archive/Rune",
        "dev/Documents/Rune",
        "Library/Application Support/Rune"
    ])
    func unprotected(path: String) {
        let vault = home.appendingPathComponent(path, isDirectory: true)
        #expect(ProtectedVaultLocation.containing(vault, homeDirectory: home) == nil)
        #expect(ProtectedVaultLocation.unprotectedDestination(for: vault, homeDirectory: home) == nil)
    }

    @Test("Another user's Documents folder is not this user's protected folder")
    func otherHome() {
        let vault = URL(fileURLWithPath: "/Users/alex/Documents/Rune", isDirectory: true)
        #expect(ProtectedVaultLocation.containing(vault, homeDirectory: home) == nil)
    }

    @Test("A move is offered only for a folder directly inside Documents, Desktop or Downloads")
    func moveDestination() {
        func destination(_ path: String) -> String? {
            ProtectedVaultLocation.unprotectedDestination(
                for: home.appendingPathComponent(path, isDirectory: true),
                homeDirectory: home
            )?.path
        }
        #expect(destination("Documents/Rune") == "/Users/sam/Rune")
        #expect(destination("Desktop/My Prompts") == "/Users/sam/My Prompts")
        #expect(destination("Downloads/Rune/") == "/Users/sam/Rune")
        #expect(destination("Documents") == nil)
        #expect(destination("Documents/Obsidian/Prompts") == nil)
        #expect(destination("Library/Mobile Documents/com~apple~CloudDocs/Rune") == nil)
    }

    @Test("A vault-access link names the app that was refused")
    func requestParsing() throws {
        func request(_ link: String) throws -> VaultAccessRequest? {
            VaultAccessRequest(url: try #require(URL(string: link)))
        }

        let named = try #require(try request("rune://vault-access?app=Claude%20Code"))
        #expect(named.appName == "Claude Code")
        #expect(named.alsoListedAs == ["Claude"])
        #expect(VaultAccessRequest(appName: "claude").alsoListedAs == ["Claude Code"])
        #expect(VaultAccessRequest(appName: "Codex").alsoListedAs.isEmpty)

        let unnamed = try #require(try request("RUNE://Vault-Access"))
        #expect(unnamed.appName == nil)

        #expect(try request("rune://something-else?app=Claude") == nil)
        #expect(try request("https://vault-access?app=Claude") == nil)
        #expect(VaultAccessRequest(url: URL(fileURLWithPath: "/tmp/vault-access.md")) == nil)
    }

    @Test("A name from a link is cut down to one short plain line", arguments: [
        ("  Claude   Code  ", "Claude Code"),
        ("Cursor\nTurn on Full Disk Access for Evil", "CursorTurn on Full Disk Access for Evil"),
        ("<b>Codex</b> \"now\"", "bCodexb now"),
        ("Gemini CLI 2.5", "Gemini CLI 2.5"),
        (String(repeating: "A", count: 200), String(repeating: "A", count: 40))
    ])
    func requestNameIsCleaned(raw: String, expected: String) {
        #expect(VaultAccessRequest(appName: raw).appName == expected)
    }

    @Test("A name with nothing printable in it is dropped", arguments: ["", "   ", "\n\t", "<>\"'/"])
    func emptyRequestName(raw: String) {
        #expect(VaultAccessRequest(appName: raw).appName == nil)
    }

    @Test("Moving a vault carries prompts, folders and hidden settings, and leaves nothing behind")
    func relocate() throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("Documents/Rune", isDirectory: true)
        let store = PromptVaultStore(vaultURL: source)
        try store.ensureVaultReady(seedIfEmpty: false)
        let fm = FileManager.default
        try fm.createDirectory(at: source.appendingPathComponent("Writing"), withIntermediateDirectories: true)
        try fm.createDirectory(at: store.runeMetadataDirectory, withIntermediateDirectories: true)
        try "one".write(to: source.appendingPathComponent("Writing/One.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: store.usageFileURL, atomically: true, encoding: .utf8)

        // An empty folder already at the destination (Finder leaves a .DS_Store behind) is replaced
        let destination = scratch.appendingPathComponent("Rune", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try "".write(to: destination.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)

        let moved = try store.relocated(to: destination)
        #expect(moved.vaultURL == destination)
        #expect(!fm.fileExists(atPath: source.path))
        #expect(try String(contentsOf: destination.appendingPathComponent("Writing/One.md"), encoding: .utf8) == "one")
        #expect(fm.fileExists(atPath: moved.usageFileURL.path))
        #expect(try moved.loadPrompts().map(\.title) == ["One"])
    }

    @Test("Moving never merges into a folder that already holds files")
    func relocateRefusesUsedDestination() throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("Documents/Rune", isDirectory: true)
        let destination = scratch.appendingPathComponent("Rune", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try "mine".write(to: source.appendingPathComponent("Mine.md"), atomically: true, encoding: .utf8)
        try "theirs".write(to: destination.appendingPathComponent("Theirs.md"), atomically: true, encoding: .utf8)

        #expect(throws: VaultRelocationError.self) {
            try PromptVaultStore(vaultURL: source).relocated(to: destination)
        }
        #expect(try String(contentsOf: source.appendingPathComponent("Mine.md"), encoding: .utf8) == "mine")
        #expect(try String(contentsOf: destination.appendingPathComponent("Theirs.md"), encoding: .utf8) == "theirs")
        #expect(try fm.contentsOfDirectory(atPath: destination.path) == ["Theirs.md"])
    }

    @Test("Moving a vault that is not there fails without creating anything")
    func relocateMissingVault() throws {
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let destination = scratch.appendingPathComponent("Rune", isDirectory: true)

        #expect(throws: VaultRelocationError.self) {
            try PromptVaultStore(vaultURL: scratch.appendingPathComponent("Nowhere")).relocated(to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
}
