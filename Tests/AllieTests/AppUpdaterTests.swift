import XCTest
@testable import Allie

@MainActor
final class AppUpdaterTests: XCTestCase {
    private func asset(_ name: String) -> AppUpdater.ReleaseAsset {
        AppUpdater.ReleaseAsset(
            name: name,
            browserDownloadURL: URL(string: "https://example.com/\(name)")!,
            size: 1024
        )
    }

    func testSelectsMatchingArchDMG() {
        let assets = [
            asset("Allie-1.11-Intel.dmg"),
            asset("Allie-1.11-AppleSilicon.dmg"),
            asset("Allie-1.11.dmg"),
        ]
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "arm64")?.name, "Allie-1.11-AppleSilicon.dmg")
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "x86_64")?.name, "Allie-1.11-Intel.dmg")
    }

    func testFallsBackToUniversalDMGWhenArchMissing() {
        let assets = [
            asset("Allie-1.11-Intel.dmg"),
            asset("Allie-1.11.dmg"),
        ]
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "arm64")?.name, "Allie-1.11.dmg")
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "x86_64")?.name, "Allie-1.11-Intel.dmg")
    }

    func testIgnoresWrongArchOnlyDMG() {
        let assets = [asset("Allie-1.11-Intel.dmg")]
        XCTAssertNil(AppUpdater.selectBestAsset(from: assets, for: "arm64"))

        let armOnly = [asset("Allie-1.11-arm64.dmg")]
        XCTAssertNil(AppUpdater.selectBestAsset(from: armOnly, for: "x86_64"))
    }

    func testFallsBackToMatchingZIP() {
        let assets = [
            asset("Allie-Intel.zip"),
            asset("Allie-AppleSilicon.zip"),
        ]
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "arm64")?.name, "Allie-AppleSilicon.zip")
        XCTAssertEqual(AppUpdater.selectBestAsset(from: assets, for: "x86_64")?.name, "Allie-Intel.zip")
    }
}
