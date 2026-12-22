//
//  PrivateNoteDraftTests.swift
//  FXETennisTests
//
//  The rule: a note that did not load cannot be saved over. The server deletes
//  a note saved empty, so an unread note shown as empty would be wiped.
//

import XCTest
@testable import FXETennis

final class PrivateNoteDraftTests: XCTestCase {
    func testANoteThatNeverLoadedCannotBeSaved() {
        var draft = PrivateNoteDraft()
        XCTAssertFalse(draft.isLoaded)
        XCTAssertFalse(draft.canSave)
        draft.text = "typed over nothing"
        XCTAssertFalse(draft.canSave)
    }

    func testALoadedNoteSavesOnlyOnceChangedAndCanBeEmptiedOnPurpose() {
        var draft = PrivateNoteDraft()
        draft.loaded("Bad knee")
        XCTAssertEqual(draft.text, "Bad knee")
        XCTAssertFalse(draft.canSave)
        draft.text = ""
        XCTAssertTrue(draft.canSave)
        draft.didSave("")
        XCTAssertFalse(draft.canSave)
    }

    func testAPlayerWithNoNoteCanBeGivenOne() {
        var draft = PrivateNoteDraft()
        draft.loaded("")
        XCTAssertTrue(draft.isLoaded)
        draft.text = "Lefty"
        XCTAssertTrue(draft.canSave)
    }

    func testASecondReadKeepsWhatSheTyped() {
        var draft = PrivateNoteDraft()
        draft.loaded("Bad knee")
        draft.text = "Bad knee, better now"
        draft.loaded("Bad knee")
        XCTAssertEqual(draft.text, "Bad knee, better now")
        XCTAssertTrue(draft.canSave)
    }

    func testWordsTypedDuringASaveStayUnsaved() {
        var draft = PrivateNoteDraft()
        draft.loaded("")
        draft.text = "Lefty"
        let sent = draft.text
        draft.text = "Lefty, 3.5"
        draft.didSave(sent)
        XCTAssertTrue(draft.canSave)
    }
}
