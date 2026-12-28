import CryptoKit
import Foundation
import Testing
@testable import KeyGlowCore

@Suite struct UpdaterTests {
    private func release(_ version: String) -> Release {
        Release(version: version, diskImage: URL(filePath: "/"), sha256: "")
    }

    private func decode(assets: String) throws -> Release {
        try JSONDecoder().decode(Release.self, from: Data(#"{"tag_name": "v1.4.0", "assets": [\#(assets)]}"#.utf8))
    }

    @Test func readsAReleaseFromGitHub() throws {
        let found = try decode(assets: """
            {"name": "notes.txt", "digest": "sha256:00", "browser_download_url": "https://example.com/notes.txt"},
            {"name": "KeyGlow.dmg", "digest": "sha256:ab12", "browser_download_url": "https://example.com/KeyGlow.dmg"}
            """)
        #expect(found == Release(version: "1.4.0", diskImage: URL(string: "https://example.com/KeyGlow.dmg")!, sha256: "ab12"))
    }

    @Test func rejectsAReleaseWithoutADiskImage() {
        #expect(throws: DecodingError.self) { try decode(assets: "") }
    }

    @Test func comparesVersionsAsNumbers() {
        #expect(release("1.10.0").isNewer(than: "1.9.0"))
        #expect(release("2.0.0").isNewer(than: "1.10.3"))
        #expect(!release("1.2.1").isNewer(than: "1.2.1"))
        #expect(!release("1.2.0").isNewer(than: "1.10.0"))
    }

    @Test func replacesTheAppOnlyWithTheExactDownload() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let installed = folder.appending(path: "Installed.app")
        let source = folder.appending(path: "source/KeyGlow.app")
        for (app, text) in [(installed, "old"), (source, "new")] {
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: app.appending(path: "version"))
        }
        let imageFile = folder.appending(path: "KeyGlow.dmg")
        let hdiutil = try Process.run(URL(filePath: "/usr/bin/hdiutil"), arguments: [
            "create", "-quiet", "-srcfolder", folder.appending(path: "source").path, imageFile.path,
        ])
        hdiutil.waitUntilExit()
        let image = try Data(contentsOf: imageFile)
        let sha256 = SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined()
        let version = { try String(contentsOf: installed.appending(path: "version"), encoding: .utf8) }

        await #expect(throws: CocoaError.self) {
            try await Updater.install(image.dropLast(), sha256: sha256, over: installed)
        }
        #expect(try version() == "old")

        try await Updater.install(image, sha256: sha256, over: installed)
        #expect(try version() == "new")
        #expect(try files.contentsOfDirectory(atPath: folder.path).sorted() == ["Installed.app", "KeyGlow.dmg", "source"])
    }

    @MainActor @Test func dailyCheckReportsOnlyANewerVersion() async {
        // A bundle without a version counts as version 0.
        let folder = Bundle(path: "/System")!
        var found: Release?
        let updater = Updater(app: folder) {
            guard let found else { throw URLError(.notConnectedToInternet) }
            return found
        }
        #expect(await !updater.checkQuietly())
        #expect(updater.status == .idle)

        found = release("0")
        #expect(await updater.checkQuietly())
        #expect(updater.status == .idle)

        found = release("1.4.0")
        #expect(await updater.checkQuietly())
        #expect(updater.status == .available(release("1.4.0")))

        found = nil
        await updater.check()
        #expect(updater.status == .checkFailed)
    }
}
