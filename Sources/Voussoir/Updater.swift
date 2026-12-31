import AppKit
import Observation
import Security
import VoussoirCore

/// Builds the newest commit of main that has passed its checks, on this Mac, and puts it in this copy's place when the app
/// quits. docs/decisions/0004-updates.md has the reasons.
@Observable
final class Updater {
    enum Phase: Equatable {
        case idle, checking, building, current, ready
        /// Built from something that is not on main. Only the user takes it back there.
        case testBuild
        case failed(String)
    }

    struct Source {
        var api = "https://api.github.com/repos/marcusrbrown/voussoir"
        var repository = "https://github.com/marcusrbrown/voussoir.git"
        /// What a new copy's signature must meet: the same as this one's, or macOS would keep the saved logins from it.
        var requirement: String
        /// The name of the certificate to sign with. A renewed one has the same.
        var signer: String
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private(set) var phase = Phase.idle
    /// Checked, and waiting for the app to quit.
    private var staged: (app: URL, commit: String)?
    var isReady: Bool { staged != nil }
    var isBusy: Bool { [.checking, .building].contains(phase) }
    /// The user wants the app back once it has quit. That goes for one attempt, as a page or a download can stop it.
    @ObservationIgnored private var restarts = false
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let folder: URL
    /// The commit this copy was built from.
    @ObservationIgnored private let own: String
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isOn: () -> Bool = { false }

    /// Nil for a copy that this Mac can't make another one like.
    init?(source: Source?, paths: AppPaths) {
        guard let source, let own = Self.commit(of: Bundle.main.bundleURL) else { return nil }
        self.source = source
        self.own = own
        folder = paths.root.appending(path: "Updates", directoryHint: .isDirectory)
    }

    // MARK: Looking

    /// Looks now and then, for as long as `isOn` says so.
    func start(isOn: @escaping () -> Bool) {
        self.isOn = isOn
        timer = Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        Task {
            await resume()
            // Not while the app starts.
            try? await Task.sleep(for: .seconds(60))
            look()
        }
    }

    private func look() { if isOn(), !ProcessInfo.processInfo.isLowPowerModeEnabled { check(byUser: false) } }

    func check(byUser: Bool) {
        guard !isBusy else { return }
        phase = .checking
        Task {
            do { phase = try await update(byUser: byUser) } catch {
                NSLog("Voussoir: could not update: %@", error.localizedDescription)
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func update(byUser: Bool) async throws -> Phase {
        guard let runs = try await ask("actions/workflows/ci.yaml/runs?branch=main&event=push&status=success&per_page=1"),
              let newest = try Updates.newest(in: runs) else { throw Problem("GitHub has no version that has passed its checks.") }
        if newest == staged?.commit { return .ready }
        switch try await relation(to: newest) {
        case .current: return .current
        case .elsewhere where !byUser: return .testBuild
        case .behind, .elsewhere:
            guard canBeReplaced else { throw Problem("Voussoir can't replace itself where it is now. Move it to the Applications folder.") }
            phase = .building
            try await build(newest)
            return .ready
        }
    }

    private func relation(to newest: String) async throws -> Updates.Relation {
        if own == newest { return .current }
        // GitHub does not know a commit that was never pushed.
        guard Updates.isCommit(own), let toMain = try await ask("compare/\(own)...main"), let toNewest = try await ask("compare/\(own)...\(newest)") else { return .elsewhere }
        return try Updates.relation(toMain: toMain, toNewest: toNewest)
    }

    /// Nil when there is no such thing.
    private func ask(_ path: String) async throws -> Data? {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: URL(string: "\(source.api)/\(path)")!)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 404: return nil
        case let code: throw Problem("GitHub did not answer (\(code ?? 0)).")
        }
    }

    // MARK: Building

    private func build(_ commit: String) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var place = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        let log = folder.appending(path: "build.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log), environment = ProcessInfo.processInfo.environment
        let process = Process()
        // The lock lasts as long as the build, which goes on when the app quits. In the background, off the fast cores.
        process.executableURL = URL(filePath: "/usr/bin/lockf")
        process.arguments = ["-k", "-s", "-t", "0", folder.appending(path: "lock").path, "/usr/sbin/taskpolicy", "-b",
                             "/bin/bash", Bundle.main.path(forResource: "update", ofType: "sh") ?? "", source.repository, folder.path, commit]
        // Nothing of the user's own settings for git and the shell.
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "USER": environment["USER"] ?? NSUserName(),
                               "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "VOUSSOIR_SIGNER": source.signer]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { @Sendable in continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        // EX_TEMPFAIL, from lockf.
        if status == 75 { throw Problem("The last build is still running.") }
        guard status == 0 else { throw Problem("The build failed. \(log.path) says why.") }

        let built = folder.appending(path: "built/Voussoir.app"), requirement = source.requirement
        guard Self.commit(of: built) == commit else { throw Problem("The build is not the version it should be.") }
        guard await Self.isValid(built, requirement) else { throw Problem("The new version is not signed like this one.") }
        staged = nil
        try? FileManager.default.removeItem(at: ready.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: ready.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Errand(place: Bundle.main.bundlePath, from: own, to: commit)).write(to: errand)
        try FileManager.default.moveItem(at: built, to: ready)
        staged = (ready, commit)
        announce("A Voussoir update is ready")
    }

    private var ready: URL { folder.appending(path: "ready/Voussoir.app") }

    /// Which copy the update is for. Others can share the data folder.
    private struct Errand: Codable { let place, from, to: String }
    private var errand: URL { folder.appending(path: "ready/errand.json") }

    /// An update that the last quit did not install is still good. What it has replaced is not needed any more.
    private func resume() async {
        guard let errand = try? JSONDecoder().decode(Errand.self, from: Data(contentsOf: errand)), errand.place == Bundle.main.bundlePath else { return }
        if errand.from == own, Self.commit(of: ready) == errand.to, await Self.isValid(ready, source.requirement) {
            staged = (ready, errand.to)
            if !isBusy { phase = .ready }
        } else {
            try? FileManager.default.removeItem(at: ready.deletingLastPathComponent())
        }
    }

    /// Changing places takes one volume, and a folder that is the user's to write in.
    private var canBeReplaced: Bool {
        let app = Bundle.main.bundleURL
        func volume(_ url: URL) -> NSObjectProtocol? { try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier }
        guard let here = volume(app), let there = volume(folder.deletingLastPathComponent()) else { return false }
        return here.isEqual(there) && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    // MARK: Installing

    func restart() {
        isRestarting = true
        NSApp.terminate(nil)
    }

    /// At each attempt to quit.
    func willQuit() { (restarts, isRestarting) = (isRestarting, false) }

    /// The last thing the app does. The two copies change places in one step, so there is a whole app at any time.
    func finish() {
        if let staged, renamex_np(staged.app.path, Bundle.main.bundlePath, UInt32(RENAME_SWAP)) != 0 {
            NSLog("Voussoir: could not install the update: %@", String(cString: strerror(errno)))
        }
        if restarts { Engine.openWhenGone() }
    }

    // MARK: Copies

    /// The one that scripts/build-app.sh gave a copy.
    private static func commit(of app: URL) -> String? {
        let commit = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["VoussoirCommit"] as? String
        return commit?.isEmpty == false ? commit : nil
    }

    @concurrent private nonisolated static func isValid(_ app: URL, _ requirement: String) async -> Bool {
        var code: SecStaticCode?, wanted: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        return SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess && SecRequirementCreateWithString(requirement as CFString, [], &wanted) == errSecSuccess
            && code.map { SecStaticCodeCheckValidity($0, flags, wanted) } == errSecSuccess
    }
}

extension Updater.Source {
    /// For a release whose certificate this Mac has the key for, so it can make another one that macOS takes for the same app.
    static var own: Self? {
        #if DEBUG
        return nil
        #else
        return signature
        #endif
    }

    static var signature: Self? {
        var code: SecCode?, file: SecStaticCode?, requirement: SecRequirement?, text: CFString?, info: CFDictionary?, name: CFString?, found: CFTypeRef?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificate = ((info as? [CFString: Any])?[kSecCodeInfoCertificates] as? [SecCertificate])?.first,
              SecCertificateCopyCommonName(certificate, &name) == errSecSuccess, let name = name as String?,
              SecItemCopyMatching([kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true] as CFDictionary, &found) == errSecSuccess,
              let identities = found as? [SecIdentity] else { return nil }
        let names = identities.compactMap { identity in
            var certificate: SecCertificate?, name: CFString?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate, SecCertificateCopyCommonName(certificate, &name) == errSecSuccess else { return String?.none }
            return name as String?
        }
        return names.contains(name) ? Self(requirement: text as String, signer: name) : nil
    }
}
