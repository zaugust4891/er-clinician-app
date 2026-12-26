import XCTest
@testable import ErNoteDesign

final class DocumentReaderTests: XCTestCase {
    /// The reader splits the text for VoiceOver. No character may be lost or added.
    func testParagraphsJoinBackToTheExactText() {
        for text in [
            "", "One line", "HPI:\nSynthetic\n\nMDM:\nSynthetic\n\n---\nClosing line.\n",
            "\n\nLeading\n\n\nThree breaks\n\n\n\nFour breaks  \n\n"
        ] {
            XCTAssertEqual(DocumentReader.paragraphs(text).joined(separator: "\n\n"), text)
        }
    }
}
