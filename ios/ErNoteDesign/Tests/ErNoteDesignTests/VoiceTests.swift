import Foundation
import XCTest
@testable import ErNoteDesign

/// Task 5.1.10: the strings table follows the voice rules in PRODUCT.md, and the Swift keys
/// and the catalog never drift apart.
///
/// The test reads the catalog's source file, so every plural form is checked. It runs in the
/// Simulator, which can read the Mac's files.
final class VoiceTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            let localizations: [String: Localization]
        }
        struct Localization: Decodable {
            let stringUnit: Unit?
            let variations: Variations?
        }
        struct Variations: Decodable {
            let plural: [String: Variant]
        }
        struct Variant: Decodable {
            let stringUnit: Unit
        }
        struct Unit: Decodable {
            let value: String
        }
        let sourceLanguage: String
        let strings: [String: Entry]
    }

    private func catalog() throws -> Catalog {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ErNoteDesignTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ErNoteDesign
            .appendingPathComponent("Sources/ErNoteDesign/Resources/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    /// Every English string in the catalog, with its key.
    private func englishStrings() throws -> [(key: String, value: String)] {
        var result: [(String, String)] = []
        for (key, entry) in try catalog().strings {
            let english = try XCTUnwrap(entry.localizations["en"], "\(key) has no English value")
            if let unit = english.stringUnit { result.append((key, unit.value)) }
            for variant in english.variations?.plural.values.map({ $0 }) ?? [] {
                result.append((key, variant.stringUnit.value))
            }
        }
        return result
    }

    func testCatalogAndSwiftKeysMatch() throws {
        let catalogKeys = Set(try catalog().strings.keys)
        let swiftKeys = Set(Copy.Key.allCases.map(\.rawValue))
        XCTAssertEqual(catalogKeys.subtracting(swiftKeys), [], "In the catalog but not in Copy.Key")
        XCTAssertEqual(swiftKeys.subtracting(catalogKeys), [], "In Copy.Key but not in the catalog")
    }

    func testEveryKeyResolvesFromTheBuiltBundle() {
        for key in Copy.Key.allCases {
            let text = Copy.text(key)
            XCTAssertNotEqual(text, key.rawValue, "\(key.rawValue) did not resolve")
            XCTAssertFalse(text.isEmpty)
        }
    }

    func testNoExclamationMarks() throws {
        for (key, value) in try englishStrings() {
            XCTAssertFalse(value.contains("!"), "\(key): \(value)")
        }
    }

    func testNoEmoji() throws {
        for (key, value) in try englishStrings() {
            let hasEmoji = value.unicodeScalars.contains {
                $0.properties.isEmojiPresentation || $0.value == 0xFE0F
            }
            XCTAssertFalse(hasEmoji, "\(key): \(value)")
        }
    }

    func testNoApologies() throws {
        let banned = ["oops", "sorry", "apolog", "unfortunately", "whoops", "uh-oh", "uh oh"]
        for (key, value) in try englishStrings() {
            let lowered = value.lowercased()
            for word in banned {
                XCTAssertFalse(lowered.contains(word), "\(key) contains \"\(word)\": \(value)")
            }
        }
    }

    /// The product never says "I", "I'm", "I'll", "me" or "my".
    func testNoFirstPerson() throws {
        let pattern = try NSRegularExpression(pattern: #"\b(I|I'm|I'll|I've|I'd|me|my|mine|myself)\b"#)
        for (key, value) in try englishStrings() {
            let range = NSRange(value.startIndex..., in: value)
            XCTAssertNil(pattern.firstMatch(in: value, range: range), "\(key): \(value)")
        }
    }

    /// "No ellipses in progress states — say what is running."
    func testNoEllipses() throws {
        for (key, value) in try englishStrings() {
            XCTAssertFalse(value.contains("…") || value.contains("..."), "\(key): \(value)")
        }
    }

    func testCountedStringsHaveSingularAndPluralForms() {
        XCTAssertEqual(
            Copy.audioSummary(awaitingUpload: 1, awaitingTranscript: 0, needsAttention: 0),
            "1 audio chunk waiting to upload"
        )
        XCTAssertEqual(
            Copy.audioSummary(awaitingUpload: 3, awaitingTranscript: 2, needsAttention: 1),
            "3 audio chunks waiting to upload · 2 waiting for a transcript · 1 audio item needs attention"
        )
        XCTAssertNil(Copy.audioSummary(awaitingUpload: 0, awaitingTranscript: 0, needsAttention: 0))
    }

    func testSyncStatusCodes() {
        XCTAssertEqual(Copy.syncStatus("up_to_date"), "Clinical records are up to date")
        XCTAssertEqual(Copy.syncStatus("budget_wait"), Copy.syncStatus("rate_limited"))
        XCTAssertEqual(Copy.syncStatus("a_code_added_later"), "Changes are waiting for confirmation")
    }

    /// 5.7.8: every kind and reason code in `er-device` `sync_core.rs` (`describe`,
    /// `pending_refusal`) has its own words, and none of them says who changed the visit.
    func testHeldChangeCodes() {
        let kinds = [
            "recording_started", "recording_stopped", "lab", "imaging", "vital", "medication", "diagnosis",
            "data_reviewed", "disposition", "review_ready", "sign"
        ]
        XCTAssertEqual(Set(kinds.map(Copy.Held.kind)).count, kinds.count)
        let other = Copy.Held.kind("other")
        XCTAssertFalse(kinds.map(Copy.Held.kind).contains(other))
        XCTAssertEqual(Copy.Held.kind("a_kind_added_later"), other)

        let reasons = [
            "note_signed", "encounter_open", "awaiting_sign_off", "encounter_not_open", "not_awaiting_review",
            "not_awaiting_sign_off", "remote_state_changed"
        ]
        XCTAssertEqual(Set(reasons.map(Copy.Held.reason)).count, reasons.count)
        XCTAssertEqual(Copy.Held.reason("a_reason_added_later"), Copy.Held.reason("remote_state_changed"))
        for text in reasons.map(Copy.Held.reason) + [Copy.Held.explanation, Copy.Held.discardMessage("Lab")] {
            for word in ["another device", "someone", "deleted", "lost"] {
                XCTAssertFalse(text.lowercased().contains(word), text)
            }
        }
    }

    /// 5.5.8: every code the core emits (`er-ffi` `PauseReason::code`, `er-device` `core.rs` and
    /// `sync_core.rs`) has its own words. Add a code here and in `Copy.Recorder` together.
    func testPauseReasons() {
        let expected = [
            "clinician_pause": "Paused",
            "patient_switch": "Stopped when you switched patients",
            "consent_changed": "Stopped because consent changed",
            "shift_ended": "Stopped when the shift ended",
            "closed": "Stopped when the app closed",
            "audio_interrupted": "Stopped by a call or another app using the microphone",
            "audio_route_changed": "Stopped because the microphone input changed",
            "media_services_reset": "Stopped because the phone's audio system restarted",
            "recorder_failed": "Stopped: a recording file couldn't be saved",
            "reconciled_interruption": "Recovered after the app closed",
            "confirmed_server_boundary": "Stopped: the server already shows this encounter ended",
            "unfinished_segment": "Recording interrupted when the app closed"
        ]
        XCTAssertEqual(Set(Copy.Recorder.pauseReasons.keys), Set(expected.keys))
        for (code, words) in expected {
            XCTAssertEqual(Copy.Recorder.paused(reason: code), words, code)
        }
        XCTAssertEqual(Copy.Recorder.paused(reason: nil), "Paused")
        XCTAssertEqual(Copy.Recorder.paused(reason: "a_reason_added_later"), "Paused")
    }

    func testEveryFailureHasAMessage() {
        for failure in Copy.Failure.allCases {
            XCTAssertFalse(failure.message.isEmpty)
        }
    }

    #if os(iOS)
    func testSubmitCaptionNamesWhatIsMissing() {
        var check = FormCheck()
        check.require("test name", "Troponin I")
        XCTAssertTrue(check.isComplete)
        XCTAssertNil(check.caption)

        check.require("value", "  ")
        check.require("unit", "")
        XCTAssertFalse(check.isComplete)
        XCTAssertEqual(check.caption, "Missing: value and unit.")
    }
    #endif
}
