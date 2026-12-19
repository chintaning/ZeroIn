import XCTest
@testable import ZeroIn

@MainActor
final class UpdateServiceTests: XCTestCase {
    func testSemanticVersionComparison() throws {
        let v1 = try XCTUnwrap(SemanticVersion("1.0"))
        let v101 = try XCTUnwrap(SemanticVersion("v1.0.1"))
        let v110 = try XCTUnwrap(SemanticVersion("1.1.0"))
        let v2 = try XCTUnwrap(SemanticVersion("V2.0.0-beta.1"))

        XCTAssertTrue(v1 < v101)
        XCTAssertTrue(v101 < v110)
        XCTAssertTrue(v110 < v2)
        XCTAssertEqual(SemanticVersion("v1.2.0"), SemanticVersion("1.2"))
        XCTAssertNil(SemanticVersion("invalid"))
    }

    func testResolveEndpointURL() {
        XCTAssertEqual(
            UpdateService.resolveEndpointURL(from: "krunal/ZeroIn")?.absoluteString,
            "https://api.github.com/repos/krunal/ZeroIn/releases/latest"
        )
        XCTAssertEqual(
            UpdateService.resolveEndpointURL(from: "https://example.com/feed.json")?.absoluteString,
            "https://example.com/feed.json"
        )
        XCTAssertNil(UpdateService.resolveEndpointURL(from: "   "))
        XCTAssertNil(UpdateService.resolveEndpointURL(from: "not-a-repo"))
    }

    func testParseGitHubReleasePrefersZipOrDMGAsset() throws {
        let json = """
        {
          "tag_name": "v1.2.0",
          "body": "Added Kanban & Pomodoro",
          "html_url": "https://github.com/krunal/ZeroIn/releases/tag/v1.2.0",
          "published_at": "2026-12-19T10:00:00Z",
          "assets": [
            {
              "name": "ZeroIn-notes.txt",
              "browser_download_url": "https://github.com/krunal/ZeroIn/releases/download/v1.2.0/notes.txt"
            },
            {
              "name": "ZeroIn-1.2.0.zip",
              "browser_download_url": "https://github.com/krunal/ZeroIn/releases/download/v1.2.0/ZeroIn-1.2.0.zip"
            }
          ]
        }
        """

        let info = try UpdateService.parseUpdateResponse(data: Data(json.utf8))
        XCTAssertEqual(info.version, "1.2.0")
        XCTAssertEqual(info.releaseNotes, "Added Kanban & Pomodoro")
        XCTAssertEqual(
            info.downloadURL.absoluteString,
            "https://github.com/krunal/ZeroIn/releases/download/v1.2.0/ZeroIn-1.2.0.zip"
        )
        XCTAssertNotNil(info.publishedAt)
    }

    func testParseCustomJSONFeed() throws {
        let json = """
        {
          "version": "v1.3.0",
          "notes": "Bug fixes",
          "downloadURL": "https://example.com/ZeroIn.dmg"
        }
        """

        let info = try UpdateService.parseUpdateResponse(data: Data(json.utf8))
        XCTAssertEqual(info.version, "1.3.0")
        XCTAssertEqual(info.releaseNotes, "Bug fixes")
        XCTAssertEqual(info.downloadURL.absoluteString, "https://example.com/ZeroIn.dmg")
    }
}
