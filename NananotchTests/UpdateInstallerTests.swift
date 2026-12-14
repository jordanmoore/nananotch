import CryptoKit
import XCTest
@testable import Nananotch

final class UpdateInstallerTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        unsetenv("NANANOTCH_UPDATE_SOURCE")
        try? FileManager.default.removeItem(at: scratch)
    }

    /// The app the tests run inside, copied to a folder of its own: a whole,
    /// signed bundle to stand for one that's installed or one just unpacked.
    private func copyOfTheApp(in folder: String) throws -> URL {
        let parent = scratch.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let copy = parent.appendingPathComponent("Nananotch.app", isDirectory: true)
        try FileManager.default.copyItem(at: Bundle.main.bundleURL, to: copy)
        return copy
    }

    private var identifier: String { Bundle.main.bundleIdentifier ?? "" }
    private var version: String { UpdateChecker.installed }

    // MARK: Where the zip comes from

    func testTheZipIsOnlyEverFetchedFromTheAppsOwnReleases() {
        XCTAssertEqual(UpdateInstaller.archiveURL(tag: "v0.3.1")?.absoluteString,
                       "https://github.com/jordanmoore/nananotch/releases/download/v0.3.1/Nananotch.zip")
        XCTAssertEqual(UpdateInstaller.archiveURL(tag: "1.0")?.absoluteString,
                       "https://github.com/jordanmoore/nananotch/releases/download/1.0/Nananotch.zip")
        for tag in ["", "latest", "v0.3.1-beta", "v0.3.1/../../../other/repo", "v0.3.1?x=1", "v0.3.1#", "v 0.3.1", "v0.3.1\n"] {
            XCTAssertNil(UpdateInstaller.archiveURL(tag: tag), tag)
        }
    }

    func testTheSignatureSitsBesideTheZip() {
        XCTAssertEqual(UpdateInstaller.signatureURL(tag: "v0.3.1")?.absoluteString,
                       "https://github.com/jordanmoore/nananotch/releases/download/v0.3.1/Nananotch.zip.sig")
        XCTAssertNil(UpdateInstaller.signatureURL(tag: "v0.3.1/../x"))
    }

    func testADownloadIsOnlyHandedOnToGitHubsOwnServers() {
        let allowed = ["https://github.com/a/b", "https://release-assets.githubusercontent.com/x", "https://objects.GitHubUserContent.com/x"]
        let refused = ["http://github.com/a/b", "https://github.com.example.org/a", "https://examplegithubusercontent.com/x",
                       "https://githubusercontent.com.example.org/x", "https://example.org/github.com", "file:///tmp/x", "ftp://github.com/x"]
        for url in allowed { XCTAssertTrue(UpdateInstaller.mayFollow(URL(string: url)), url) }
        for url in refused { XCTAssertFalse(UpdateInstaller.mayFollow(URL(string: url)), url) }
        XCTAssertFalse(UpdateInstaller.mayFollow(nil))
    }

    func testTheChecksumIsReadFromGitHubsAnswer() {
        let hex = String(repeating: "0123456789abcdef", count: 4)
        func answer(_ assets: String) -> Data { Data(#"{"tag_name":"v0.3.1","assets":[\#(assets)]}"#.utf8) }

        let whole = answer(#"{"name":"Other.zip","digest":"sha256:\#(String(repeating: "f", count: 64))"},{"name":"Nananotch.zip","digest":"sha256:\#(hex.uppercased())"}"#)
        XCTAssertEqual(UpdateChecker.latestRelease(in: whole), Release(tag: "v0.3.1", digest: hex))

        // A release with no checksum, or one that can't be read, is still a release.
        for assets in ["", #"{"name":"Nananotch.zip"}"#, #"{"name":"Nananotch.zip","digest":"md5:\#(hex)"}"#,
                       #"{"name":"Nananotch.zip","digest":"sha256:abc"}"#, #"{"name":"Nananotch.zip","digest":7}"#] {
            XCTAssertEqual(UpdateChecker.latestRelease(in: answer(assets)), Release(tag: "v0.3.1", digest: nil), assets)
        }
    }

    func testAChecksumIsWorkedOutTheUsualWay() {
        XCTAssertEqual(UpdateInstaller.sha256(of: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: Who signed it

    func testAZipIsHeldToTheKeyItWasSignedWith() throws {
        let key = Curve25519.Signing.PrivateKey()
        let published = key.publicKey.rawRepresentation.base64EncodedString()
        let zip = Data("what a release weighs".utf8)
        let signature = try key.signature(for: zip).base64EncodedString()

        XCTAssertTrue(UpdateInstaller.isSigned(zip, by: Data(signature.utf8), key: published))
        XCTAssertTrue(UpdateInstaller.isSigned(zip, by: Data((signature + "\n").utf8), key: published), "as a file ends")

        XCTAssertFalse(UpdateInstaller.isSigned(zip + Data([0]), by: Data(signature.utf8), key: published), "a zip that's been added to")
        XCTAssertFalse(UpdateInstaller.isSigned(Data(), by: Data(signature.utf8), key: published), "no zip at all")

        let another = Curve25519.Signing.PrivateKey()
        XCTAssertFalse(UpdateInstaller.isSigned(zip, by: Data(signature.utf8), key: another.publicKey.rawRepresentation.base64EncodedString()),
                       "held to a different key")
        let forged = try another.signature(for: zip).base64EncodedString()
        XCTAssertFalse(UpdateInstaller.isSigned(zip, by: Data(forged.utf8), key: published), "signed by someone else")

        for nonsense in ["", "not a signature", String(signature.dropLast(4)), Data(count: 64).base64EncodedString(), signature + signature] {
            XCTAssertFalse(UpdateInstaller.isSigned(zip, by: Data(nonsense.utf8), key: published), nonsense)
        }
        for nonsense in ["", "not a key", String(published.dropLast(4))] {
            XCTAssertFalse(UpdateInstaller.isSigned(zip, by: Data(signature.utf8), key: nonsense), nonsense)
        }
    }

    func testTheAppCarriesAKeyAndHoldsUpdatesToIt() throws {
        let half = try XCTUnwrap(Data(base64Encoded: UpdateInstaller.signingKey))
        XCTAssertNoThrow(try Curve25519.Signing.PublicKey(rawRepresentation: half))
        XCTAssertEqual(UpdateInstaller.trustedKey, UpdateInstaller.signingKey)
        // Only a trial that takes its releases from a folder may bring its own.
        setenv("NANANOTCH_UPDATE_KEY", "another", 1)
        defer { unsetenv("NANANOTCH_UPDATE_KEY") }
        XCTAssertEqual(UpdateInstaller.trustedKey, UpdateInstaller.signingKey)
    }

    // MARK: Where the app sits

    func testAnAppRunFromADownloadCannotReplaceItself() throws {
        let moved = scratch.appendingPathComponent("Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        XCTAssertEqual(UpdateInstaller.placement(of: moved), .replaceable)

        let unmoved = URL(fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/0A1B2C3D/d/Nananotch.app")
        XCTAssertEqual(UpdateInstaller.placement(of: unmoved, isWritable: { _ in true }), .temporary)
    }

    func testAnAppInSomeoneElsesFolderIsLeftToADownload() {
        let app = URL(fileURLWithPath: "/Applications/Nananotch.app")
        XCTAssertEqual(UpdateInstaller.placement(of: app, isWritable: { _ in false }), .locked)
        XCTAssertEqual(UpdateInstaller.placement(of: app, isWritable: { $0 == "/Applications" }), .locked)
        XCTAssertEqual(UpdateInstaller.placement(of: app, isWritable: { _ in true }), .replaceable)
    }

    // MARK: Checking what arrived

    func testAReleaseIsHeldToWhatWasAskedFor() throws {
        let app = try copyOfTheApp(in: "new")
        XCTAssertNoThrow(try UpdateInstaller.check(app, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))

        func refused(tag: String? = nil, identifier other: String? = nil, installed: String = "0.0.1", team: String? = nil,
                     _ message: String) {
            XCTAssertThrowsError(try UpdateInstaller.check(app, is: tag ?? "v" + version, identifier: other ?? identifier,
                                                           newerThan: installed, team: team), message) {
                XCTAssertEqual($0 as? UpdateFailure, .rejected)
            }
        }
        refused(tag: "v99.0.0", "a different version from the one asked for")
        refused(identifier: "com.example.other", "a different app")
        refused(installed: version, "no newer than what's running")
        refused(installed: "99.0.0", "older than what's running")
        refused(team: "ABCDE12345", "not signed by the team the running copy is signed by")
        refused(identifier: "x\" or anchor apple or identifier \"y", "an identifier that isn't one")
    }

    func testAnAppThatHasBeenAlteredIsRefused() throws {
        let app = try copyOfTheApp(in: "altered")
        let licence = app.appendingPathComponent("Contents/Resources/Inter-LICENSE.txt")
        let handle = try FileHandle(forWritingTo: licence)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("x".utf8))
        try handle.close()
        XCTAssertThrowsError(try UpdateInstaller.check(app, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))
    }

    func testSomethingThatIsNotAnAppIsRefused() throws {
        let empty = scratch.appendingPathComponent("Nananotch.app", isDirectory: true)
        XCTAssertThrowsError(try UpdateInstaller.check(empty, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try UpdateInstaller.check(empty, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))

        // A link to a real app isn't the app.
        let real = try copyOfTheApp(in: "real")
        let link = scratch.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsError(try UpdateInstaller.check(link, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))
    }

    // MARK: The whole way, short of the network and the restart

    /// A folder holding a release as the app looks for one when it's told to
    /// look somewhere other than GitHub: the zip and its signature. With it,
    /// the zip's checksum and the public half of a key made to sign it.
    private func release() throws -> (digest: String, folder: URL, key: String) {
        // A folder of its own each time, for a test that makes more than one.
        let name = UUID().uuidString
        let folder = scratch.appendingPathComponent("source-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", try copyOfTheApp(in: "built-\(name)").path, folder.appendingPathComponent("Nananotch.zip").path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let archive = try Data(contentsOf: folder.appendingPathComponent("Nananotch.zip"))
        let key = Curve25519.Signing.PrivateKey()
        try Data((try key.signature(for: archive).base64EncodedString() + "\n").utf8)
            .write(to: folder.appendingPathComponent("Nananotch.zip.sig"))
        return (UpdateInstaller.sha256(of: archive), folder, key.publicKey.rawRepresentation.base64EncodedString())
    }

    func testAReleaseIsFetchedCheckedAndSwappedIn() async throws {
        let source = try release()
        setenv("NANANOTCH_UPDATE_SOURCE", source.folder.path, 1)

        let installed = scratch.appendingPathComponent("Applications/Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: installed.appendingPathComponent("marker"))

        let staged = try await UpdateInstaller.stage(Release(tag: "v" + version, digest: source.digest), for: installed,
                                                     identifier: identifier, installed: "0.0.1", team: nil, key: source.key)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.app.appendingPathComponent("Contents/Info.plist").path))
        XCTAssertFalse(staged.folder.path.hasPrefix(installed.path))

        try UpdateInstaller.exchange(installed, staged.app)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.appendingPathComponent("Contents/MacOS/Nananotch").path))
        XCTAssertEqual(try String(contentsOf: staged.app.appendingPathComponent("marker"), encoding: .utf8), "old")
        // What was swapped in still passes every check where it now sits.
        XCTAssertNoThrow(try UpdateInstaller.check(installed, is: "v" + version, identifier: identifier, newerThan: "0.0.1", team: nil))

        // The same again puts the old one back.
        try UpdateInstaller.exchange(installed, staged.app)
        XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent("marker"), encoding: .utf8), "old")

        staged.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.folder.path))
    }

    func testADownloadThatDoesNotMatchItsChecksumIsDropped() async throws {
        let source = try release()
        setenv("NANANOTCH_UPDATE_SOURCE", source.folder.path, 1)
        let installed = scratch.appendingPathComponent("Applications/Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)

        let wrong = String(repeating: "0", count: 64)
        do {
            _ = try await UpdateInstaller.stage(Release(tag: "v" + version, digest: wrong), for: installed,
                                                identifier: identifier, installed: "0.0.1", team: nil, key: source.key)
            XCTFail("a download with the wrong checksum was accepted")
        } catch {
            XCTAssertEqual(error as? UpdateFailure, .rejected)
        }
    }

    func testAReleaseThatIsNotTheVersionItSaysIsDropped() async throws {
        let source = try release()
        setenv("NANANOTCH_UPDATE_SOURCE", source.folder.path, 1)
        let installed = scratch.appendingPathComponent("Applications/Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)

        do {
            _ = try await UpdateInstaller.stage(Release(tag: "v99.0.0", digest: source.digest), for: installed,
                                                identifier: identifier, installed: "0.0.1", team: nil, key: source.key)
            XCTFail("a release carrying another version was accepted")
        } catch {
            XCTAssertEqual(error as? UpdateFailure, .rejected)
        }
    }

    /// What staging a good release ends in when something about its
    /// signature is put wrong first.
    private func failure(afterChanging change: (URL) throws -> Void = { _ in }, heldTo key: String? = nil) async throws -> UpdateFailure? {
        let source = try release()
        try change(source.folder.appendingPathComponent("Nananotch.zip.sig"))
        setenv("NANANOTCH_UPDATE_SOURCE", source.folder.path, 1)
        let installed = scratch.appendingPathComponent("Applications/Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        do {
            let staged = try await UpdateInstaller.stage(Release(tag: "v" + version, digest: source.digest), for: installed,
                                                         identifier: identifier, installed: "0.0.1", team: nil, key: key ?? source.key)
            staged.discard()
            return nil
        } catch {
            return error as? UpdateFailure
        }
    }

    func testAReleaseWithoutASignatureIsDropped() async throws {
        let dropped = try await failure(afterChanging: { try FileManager.default.removeItem(at: $0) })
        XCTAssertEqual(dropped, .rejected)
    }

    func testAReleaseSignedWithAnotherKeyIsDropped() async throws {
        let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        let dropped = try await failure(heldTo: stranger)
        XCTAssertEqual(dropped, .rejected)
        // Left to the key the app carries, a zip signed for a trial is no better.
        let heldToTheRealKey = try await failure(heldTo: UpdateInstaller.signingKey)
        XCTAssertEqual(heldToTheRealKey, .rejected)
    }

    func testASignatureThatIsNotOneIsDropped() async throws {
        let dropped = try await failure(afterChanging: { try Data("signed, honest\n".utf8).write(to: $0) })
        XCTAssertEqual(dropped, .rejected)
        let padded = try await failure(afterChanging: { try Data(count: 4096).write(to: $0) })
        XCTAssertEqual(padded, .download, "far too big to be a signature")
    }

    func testWithNothingToDownloadNothingIsTouched() async throws {
        setenv("NANANOTCH_UPDATE_SOURCE", scratch.appendingPathComponent("nowhere").path, 1)
        let installed = scratch.appendingPathComponent("Applications/Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        do {
            _ = try await UpdateInstaller.stage(Release(tag: "v99.0.0", digest: nil), for: installed,
                                                identifier: identifier, installed: "0.0.1", team: nil)
            XCTFail("a release with no zip was accepted")
        } catch {
            XCTAssertEqual(error as? UpdateFailure, .download)
        }
    }

    // MARK: Changing places

    func testTwoFoldersChangePlacesAndChangeBack() throws {
        let first = scratch.appendingPathComponent("first", isDirectory: true)
        let second = scratch.appendingPathComponent("elsewhere/second", isDirectory: true)
        for (folder, word) in [(first, "one"), (second, "two")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(word.utf8).write(to: folder.appendingPathComponent("marker"))
        }
        func marker(_ folder: URL) throws -> String { try String(contentsOf: folder.appendingPathComponent("marker"), encoding: .utf8) }

        try UpdateInstaller.exchange(first, second)
        XCTAssertEqual(try marker(first), "two")
        XCTAssertEqual(try marker(second), "one")

        try UpdateInstaller.exchange(first, second)
        XCTAssertEqual(try marker(first), "one")
        XCTAssertEqual(try marker(second), "two")
    }

    func testWithNothingToSwapInTheAppStaysPut() throws {
        let app = scratch.appendingPathComponent("Nananotch.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try Data("here".utf8).write(to: app.appendingPathComponent("marker"))
        XCTAssertThrowsError(try UpdateInstaller.exchange(app, scratch.appendingPathComponent("missing/Nananotch.app")))
        XCTAssertEqual(try String(contentsOf: app.appendingPathComponent("marker"), encoding: .utf8), "here")
    }

    // MARK: Starting the new copy

    func testTheNewCopyIsToldWhichProcessToWaitFor() {
        XCTAssertEqual(UpdateInstaller.predecessor(in: ["/Applications/Nananotch.app/Contents/MacOS/Nananotch", "--after-update", "4242"]), 4242)
        XCTAssertNil(UpdateInstaller.predecessor(in: ["Nananotch"]))
        XCTAssertNil(UpdateInstaller.predecessor(in: ["Nananotch", "--after-update"]))
        XCTAssertNil(UpdateInstaller.predecessor(in: ["Nananotch", "--after-update", "soon"]))
        // Never the system's own first process, nor nothing at all.
        XCTAssertNil(UpdateInstaller.predecessor(in: ["Nananotch", "--after-update", "1"]))
        XCTAssertNil(UpdateInstaller.predecessor(in: ["Nananotch", "--after-update", "-7"]))
    }
}
