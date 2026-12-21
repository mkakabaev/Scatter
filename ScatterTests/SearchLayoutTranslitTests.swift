import XCTest
@testable import Scatter_Dev

@MainActor
final class SearchLayoutTranslitTests: XCTestCase {
    func testEnglishKeysTypedForRussianWord() {
        XCTAssertEqual(SearchLayoutTranslit.remap("ghbdtn"), "привет")
    }

    func testRussianKeysTypedForEnglishWord() {
        XCTAssertEqual(SearchLayoutTranslit.remap("руддщ цщкдв"), "hello world")
    }

    func testPunctuationFollowsThePhysicalKey() {
        XCTAssertEqual(SearchLayoutTranslit.remap("тщеуыю"), "notes.")
        XCTAssertEqual(SearchLayoutTranslit.remap("a,b."), "фбию")
    }

    func testUnmappedCharactersStay() {
        XCTAssertEqual(SearchLayoutTranslit.remap("v2 - 10"), "м2 - 10")
    }

    func testSingleCharacterQueryIsNeverRemapped() {
        XCTAssertEqual(SearchLayoutTranslit.matchQueries(for: "g"), ["g"])
    }

    func testQueryWithNoMappableKeysHasNoAlternate() {
        XCTAssertEqual(SearchLayoutTranslit.matchQueries(for: "42"), ["42"])
    }
}
