import XCTest
@testable import Scatter_Dev

final class WebDisplayNameTests: XCTestCase {
    func testGitHubUserTitleKeepsLogin() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev"))
        XCTAssertEqual(
            WebDisplayName.of(title: "mkakabaev (Murad Kakabaev) · GitHub", url: url),
            "mkakabaev"
        )
    }

    func testGitHubUserTitleWithoutDisplayNameKeepsLogin() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/apple/"))
        XCTAssertEqual(WebDisplayName.of(title: "Apple · GitHub", url: url), "Apple")
    }

    func testGitHubUserTitleMatchesWWWHost() throws {
        let url = try XCTUnwrap(URL(string: "https://www.github.com/mkakabaev"))
        XCTAssertEqual(
            WebDisplayName.of(title: "mkakabaev (Murad Kakabaev) · GitHub", url: url),
            "mkakabaev"
        )
    }

    func testGitHubRepoTitleDropsSiteChrome() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/Scatter"))
        XCTAssertEqual(
            WebDisplayName.of(
                title: "GitHub - mkakabaev/Scatter: Yet another launch pad for macOS · GitHub",
                url: url
            ),
            "mkakabaev/Scatter: Yet another launch pad for macOS"
        )
    }

    func testGitHubRepoTitleWithoutDescriptionKeepsOwnerRepo() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/Scatter/"))
        XCTAssertEqual(
            WebDisplayName.of(title: "GitHub - mkakabaev/Scatter · GitHub", url: url),
            "mkakabaev/Scatter"
        )
    }

    func testGitHubProfileTabTitleCutsDisplayName() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev?tab=repositories"))
        XCTAssertEqual(
            WebDisplayName.of(title: "mkakabaev (Murad Kakabaev) / Repositories · GitHub", url: url),
            "mkakabaev / Repositories"
        )
    }

    func testGitHubRepoPathTitleDropsSiteSuffix() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/Scatter/issues"))
        XCTAssertEqual(
            WebDisplayName.of(title: "Issues · mkakabaev/Scatter · GitHub", url: url),
            "Issues · mkakabaev/Scatter"
        )
    }

    func testGitHubMarketingPathDropsSiteSuffix() throws {
        let features = try XCTUnwrap(URL(string: "https://github.com/features"))
        XCTAssertEqual(
            WebDisplayName.of(title: "GitHub Features · GitHub", url: features),
            "GitHub Features"
        )

        let copilot = try XCTUnwrap(URL(string: "https://github.com/features/copilot"))
        XCTAssertEqual(
            WebDisplayName.of(
                title: "GitHub Copilot · Your AI coding agent · GitHub · GitHub",
                url: copilot
            ),
            "GitHub Copilot · Your AI coding agent"
        )
    }

    func testNonGitHubTitleIsUnchanged() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/mkakabaev"))
        let title = "mkakabaev (Murad Kakabaev) · GitHub"
        XCTAssertEqual(WebDisplayName.of(title: title, url: url), title)
    }

    func testAlreadyShortGitHubTitleStays() throws {
        let user = try XCTUnwrap(URL(string: "https://github.com/mkakabaev"))
        XCTAssertEqual(WebDisplayName.of(title: "mkakabaev", url: user), "mkakabaev")

        let repo = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/Scatter"))
        XCTAssertEqual(
            WebDisplayName.of(title: "mkakabaev/Scatter: Yet another launch pad for macOS", url: repo),
            "mkakabaev/Scatter: Yet another launch pad for macOS"
        )
    }

    func testGitHubUserFallbackUsesLogin() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev"))
        XCTAssertEqual(WebDisplayName.of(title: nil, url: url), "mkakabaev")
    }

    func testGitHubRepoFallbackStripsHost() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/mk-scripts"))
        XCTAssertEqual(WebDisplayName.of(title: nil, url: url), "mkakabaev/mk-scripts")
        XCTAssertEqual(
            WebDisplayName.of(title: "https://github.com/mkakabaev/mk-scripts", url: url),
            "mkakabaev/mk-scripts"
        )
        XCTAssertEqual(
            WebDisplayName.of(title: "github.com/mkakabaev/mk-scripts", url: url),
            "mkakabaev/mk-scripts"
        )
    }

    func testGitHubMarketingFallbackStaysHost() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/features"))
        XCTAssertEqual(WebDisplayName.of(title: nil, url: url), "github.com")
    }

    func testNonGitHubFallbackStaysHost() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/docs"))
        XCTAssertEqual(WebDisplayName.of(title: nil, url: url), "example.com")
    }

    func testFactoryAppliesGitHubRewrite() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/mkakabaev/Scatter"))
        let item = try XCTUnwrap(
            LauncherItemFactory.makeItem(
                from: url,
                at: .zero,
                title: "GitHub - mkakabaev/Scatter: Yet another launch pad for macOS · GitHub"
            )
        )
        XCTAssertEqual(item.displayName, "mkakabaev/Scatter: Yet another launch pad for macOS")
    }
}
