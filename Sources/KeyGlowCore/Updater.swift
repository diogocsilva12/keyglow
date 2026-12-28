import CryptoKit
import Foundation
import Observation

/// Checks GitHub for a newer version, and installs it when asked to.
@MainActor
@Observable
public final class Updater {
    public enum Status: Equatable {
        case idle, checking, checkFailed, upToDate
        case available(Release)
        case installing, installFailed
    }

    public private(set) var status = Status.idle
    public let currentVersion: String

    @ObservationIgnored private let app: URL
    @ObservationIgnored private let findLatest: () async throws -> Release

    public convenience init(app: Bundle = .main) {
        self.init(app: app) {
            // The shared session could answer from its cache and hide a new release.
            let request = URLRequest(url: Release.latest, cachePolicy: .reloadIgnoringLocalCacheData)
            return try JSONDecoder().decode(Release.self, from: await Self.data(for: request))
        }
    }

    init(app: Bundle, findLatest: @escaping () async throws -> Release) {
        self.app = app.bundleURL
        self.findLatest = findLatest
        currentVersion = app.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    public func check() async {
        status = .checking
        do {
            let release = try await findLatest()
            status = release.isNewer(than: currentVersion) ? .available(release) : .upToDate
        } catch {
            status = .checkFailed
        }
    }

    /// Checks now and then once a day, for as long as the app runs.
    public func checkDaily() async {
        while !Task.isCancelled {
            let didCheck = await checkQuietly()
            // At login, the network may not be up yet.
            try? await Task.sleep(for: .seconds(didCheck ? 24 * 3_600 : 3_600))
        }
    }

    /// Reports only a newer version, because nobody asked for this check. Returns false if it failed.
    func checkQuietly() async -> Bool {
        guard let release = try? await findLatest() else { return false }
        switch status {
        case .idle, .checkFailed, .upToDate, .available:
            if release.isNewer(than: currentVersion) { status = .available(release) }
        case .checking, .installing, .installFailed:
            break
        }
        return true
    }

    /// Replaces the app on disk. Returns true if it must now be reopened to run the new version.
    public func install(_ release: Release) async -> Bool {
        status = .installing
        do {
            #if !arch(arm64)
            // The published app runs only on Apple silicon. Others build it from source.
            throw CocoaError(.executableArchitectureMismatch)
            #endif
            let image = try await Self.data(for: URLRequest(url: release.diskImage))
            try await Self.install(image, sha256: release.sha256, over: app)
            return true
        } catch {
            status = .installFailed
            return false
        }
    }

    /// Opens the app again as soon as this process has quit.
    public func reopenAfterQuitting() {
        let script = #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; open "$2""#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? process.run()
    }

    private nonisolated static func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// The old app stays in place until the new one is complete and checked.
    nonisolated static func install(_ image: Data, sha256: String, over app: URL) async throws {
        guard SHA256.hash(data: image).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let files = FileManager.default
        // On the same volume as the app, so that the final swap is a single step.
        let workspace = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: workspace) }

        let imageFile = workspace.appending(path: "KeyGlow.dmg")
        let volume = workspace.appending(path: "volume")
        let newApp = workspace.appending(path: "KeyGlow.app")
        try image.write(to: imageFile)
        try files.createDirectory(at: volume, withIntermediateDirectories: false)
        try hdiutil("attach", imageFile.path, "-mountpoint", volume.path, "-nobrowse", "-readonly", "-quiet")
        defer { try? hdiutil("detach", volume.path, "-force", "-quiet") }

        try files.copyItem(at: volume.appending(path: "KeyGlow.app"), to: newApp)
        _ = try files.replaceItemAt(app, withItemAt: newApp)
    }

    private nonisolated static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    }
}
