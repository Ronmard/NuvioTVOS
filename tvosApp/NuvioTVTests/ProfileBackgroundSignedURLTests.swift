import XCTest
@testable import NuvioTV

final class ProfileBackgroundSignedURLTests: XCTestCase {
    private typealias S = ProfileBackgroundSigning
    private let api = "https://api.example.test"
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Address building

    func testTheSignRequestNamesThePrivateBucketAndThePath() {
        XCTAssertEqual(
            S.signRequestURL(apiBase: api, path: "v3/gold.png")?.absoluteString,
            "https://api.example.test/storage/v1/object/sign/membership-profile-backgrounds/v3/gold.png"
        )
        XCTAssertEqual(
            S.signRequestURL(apiBase: api, path: "/v1/open-road.png ")?.absoluteString,
            "https://api.example.test/storage/v1/object/sign/membership-profile-backgrounds/v1/open-road.png"
        )
        XCTAssertNil(S.signRequestURL(apiBase: api, path: " / "))
    }

    func testTheRequestAsksForTheSignedLifetime() throws {
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: S.requestBody) as? [String: Int])
        XCTAssertEqual(body["expiresIn"], Int(S.lifetime))
    }

    func testTheItemsObjectPathIsTrimmedAndNeverEmpty() {
        XCTAssertEqual(item(path: "/v1/open-road.png").objectPath, "v1/open-road.png")
        XCTAssertNil(item(path: "  ").objectPath)
    }

    func testTheSignedAddressIsRelativeToStorage() {
        let data = Data(#"{"signedURL":"/object/sign/membership-profile-backgrounds/v3/gold.png?token=abc"}"#.utf8)
        XCTAssertEqual(
            S.signedImageURL(apiBase: api, responseData: data)?.absoluteString,
            "https://api.example.test/storage/v1/object/sign/membership-profile-backgrounds/v3/gold.png?token=abc"
        )
        let absolute = Data(#"{"signedUrl":"https://cdn.example.test/x.png?token=abc"}"#.utf8)
        XCTAssertEqual(S.signedImageURL(apiBase: api, responseData: absolute)?.absoluteString, "https://cdn.example.test/x.png?token=abc")
        XCTAssertNil(S.signedImageURL(apiBase: api, responseData: Data(#"{"error":"x"}"#.utf8)))
        XCTAssertNil(S.signedImageURL(apiBase: api, responseData: Data("not json".utf8)))
    }

    // MARK: Refusal

    func testAnAuthOrAccessAnswerIsARefusalAndOtherFailuresAreRetried() {
        let ok = Data(#"{"signedURL":"/object/sign/b/p.png?token=t"}"#.utf8)
        XCTAssertEqual(S.outcome(status: 200, apiBase: api, responseData: ok), .signed(URL(string: "\(api)/storage/v1/object/sign/b/p.png?token=t")!))
        for status in [400, 401, 403, 404] {
            XCTAssertEqual(S.outcome(status: status, apiBase: api, responseData: Data()), .refused(status: status))
        }
        for status in [429, 500, 503, -1] {
            XCTAssertEqual(S.outcome(status: status, apiBase: api, responseData: Data()), .unavailable)
        }
        // A 200 without an address is not a refusal.
        XCTAssertEqual(S.outcome(status: 200, apiBase: api, responseData: Data("{}".utf8)), .unavailable)
    }

    func testTheFirstRefusalStopsAllFurtherRequests() {
        var state = S.State()
        state.begin("gold")
        state.finish("gold", outcome: .signed(URL(string: "https://x.test/gold")!), requestedAt: t0)
        state.begin("jade")
        state.finish("jade", outcome: .refused(status: 403), requestedAt: t0)

        XCTAssertEqual(state.refusedStatus, 403)
        XCTAssertNil(state.url(for: "gold", now: t0), "addresses are dropped once the session is refused")
        XCTAssertFalse(state.shouldRequest("gold", now: t0))
        XCTAssertFalse(state.shouldRequest("rose-gold", now: t0))
    }

    func testAnUnavailableAnswerKeepsNothingAndAllowsAnotherTry() {
        var state = S.State()
        state.begin("gold")
        XCTAssertFalse(state.shouldRequest("gold", now: t0), "one request at a time per background")
        state.finish("gold", outcome: .unavailable, requestedAt: t0)
        XCTAssertNil(state.url(for: "gold", now: t0))
        XCTAssertTrue(state.shouldRequest("gold", now: t0))
        XCTAssertNil(state.refusedStatus)
    }

    // MARK: Expiry

    func testASignedAddressIsUsedOnlyUntilShortlyBeforeItExpires() {
        var state = S.State()
        let url = URL(string: "https://x.test/gold")!
        state.begin("gold")
        state.finish("gold", outcome: .signed(url), requestedAt: t0)

        XCTAssertEqual(state.url(for: "gold", now: t0), url)
        XCTAssertFalse(state.shouldRequest("gold", now: t0))

        let lastUse = t0.addingTimeInterval(S.lifetime - S.expiryMargin - 1)
        XCTAssertEqual(state.url(for: "gold", now: lastUse), url)

        let tooLate = t0.addingTimeInterval(S.lifetime - S.expiryMargin)
        XCTAssertNil(state.url(for: "gold", now: tooLate))
        XCTAssertTrue(state.shouldRequest("gold", now: tooLate), "an expiring address is signed again")
    }

    func testTheKeptLifetimeStartsWhenTheRequestWasSent() {
        var state = S.State()
        state.begin("gold")
        // The answer arrives 30 s later; the server's clock started at the request.
        state.finish("gold", outcome: .signed(URL(string: "https://x.test/gold")!), requestedAt: t0)
        XCTAssertNil(state.url(for: "gold", now: t0.addingTimeInterval(S.lifetime - S.expiryMargin + 1)))
    }

    // MARK: Retired presets

    func testARetiredPresetIdIsLookedUpUnderTheServersSpelling() {
        XCTAssertEqual(ProfileBackgroundCatalogStore.catalogIDCandidates(for: "open_road"), ["open_road", "open-road"])
        XCTAssertEqual(ProfileBackgroundCatalogStore.catalogIDCandidates(for: "rose-gold"), ["rose-gold"])
    }

    @MainActor
    func testTheStoreHasNoBuiltInPresets() {
        // Before the catalog loads, nothing is listed that the server might not have.
        let ids = ProfileBackgroundCatalogStore.shared.items.map(\.id)
        for retired in ["open_road", "sunlit_coast", "teal_horizon", "neon_pulse", "midnight_nebula"] {
            XCTAssertFalse(ids.contains(retired))
        }
    }

    @MainActor
    func testACatalogBackgroundHasNoAddressUntilItIsSigned() {
        // Nothing is signed in a test run (no session), so no public address is ever made up.
        let store = ProfileBackgroundCatalogStore.shared
        for item in store.items {
            XCTAssertNil(store.imageURL(for: item.id))
        }
    }

    // MARK: Stored images

    private typealias Files = ProfileBackgroundImageFiles

    func testAStoredImageIsNamedByIdAndVersion() {
        XCTAssertEqual(Files.fileName(for: item(id: "rose-gold", path: "v3/rose-gold.PNG", version: 3)), "rose-gold@v3.png")
        XCTAssertEqual(Files.fileName(for: item(id: "open_road", path: "v1/open-road", version: 1)), "open_road@v1.img")
        // Anything that could leave the folder or collide with the separator is dropped.
        XCTAssertEqual(Files.fileName(for: item(id: "../a@b", path: "x.png", version: 2)), "ab@v2.png")
        XCTAssertNil(Files.fileName(for: item(id: "../", path: "x.png", version: 1)))
        XCTAssertNil(Files.fileName(for: item(id: "gold", path: " ", version: 1)))
    }

    func testOnlyFilesNoProfileUsesAreRemoved() {
        XCTAssertEqual(
            Files.namesToRemove(present: ["gold@v3.png", "jade@v1.png", "gold@v2.png"], keeping: ["gold@v3.png"]),
            ["gold@v2.png", "jade@v1.png"]
        )
    }

    func testANewVersionReplacesTheStoredFile() throws {
        let files = try temporaryFiles()
        let v2 = item(id: "gold", path: "v2/gold.png", version: 2)
        let v3 = item(id: "gold", path: "v3/gold.png", version: 3)
        let other = item(id: "gold-dust", path: "v1/gold-dust.png", version: 1)
        XCTAssertTrue(files.write(Data("old".utf8), for: v2))
        XCTAssertTrue(files.write(Data("dust".utf8), for: other))
        XCTAssertTrue(files.write(Data("new".utf8), for: v3))

        XCTAssertEqual(Set(files.presentNames()), ["gold@v3.png", "gold-dust@v1.png"])
        XCTAssertNil(files.read(v2))
        XCTAssertEqual(files.read(v3), Data("new".utf8))
    }

    func testRetainingKeepsOnlyTheProfilesBackgrounds() throws {
        let files = try temporaryFiles()
        let gold = item(id: "gold", path: "v3/gold.png", version: 3)
        let jade = item(id: "jade", path: "v1/jade.png", version: 1)
        files.write(Data("g".utf8), for: gold)
        files.write(Data("j".utf8), for: jade)

        files.retainOnly([gold])
        XCTAssertEqual(files.presentNames(), ["gold@v3.png"])
    }

    func testARefusalLeavesNoStoredImages() throws {
        let files = try temporaryFiles()
        files.write(Data("g".utf8), for: item(id: "gold", path: "v3/gold.png", version: 3))
        files.removeAll()
        XCTAssertEqual(files.presentNames(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.directory.path))
    }

    private func temporaryFiles() throws -> Files {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProfileBackgroundImageFilesTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return Files(directory: directory)
    }

    private func item(path: String) -> ProfileBackgroundCatalogItem {
        item(id: "x", path: path, version: 1)
    }

    private func item(id: String, path: String, version: Int) -> ProfileBackgroundCatalogItem {
        ProfileBackgroundCatalogItem(id: id, displayName: id, storagePath: path, portraitStoragePath: nil, assetVersion: version)
    }
}
