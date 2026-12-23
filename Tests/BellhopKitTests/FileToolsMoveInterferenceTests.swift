//
//  BellhopKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import MCP
import Testing

@testable import BellhopKit

/// `file_move` 在判定通過之後、動手之前遇到檔案系統變動：重判、搬回去，不蓋掉別的項目。
struct FileToolsMoveInterferenceTests {

	@Test("判定之後任一端的目錄被搬到 root 之外：動手之前重判而拒（outsideRoots），來源檔還在", arguments: [false, true])
	func directoryMovedOutAfterJudgementIsRefused(movesSource: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/from/a.txt")
		try fixture.write(inbox(fixture) + "/to/placeholder")
		try writeMovePolicy(fixture)
		let folder: String = movesSource ? fixture.root + "/from" : inbox(fixture) + "/to"
		let movedFolder: String = fixture.outside + "/moved"
		let result: CallTool.Result = move(fixture, file, inbox(fixture) + "/to/a.txt") {
			try FileManager.default.moveItem(atPath: folder, toPath: movedFolder)
		}
		expectDenied(result, .outsideRoots)
		#expect(FileManager.default.fileExists(atPath: movesSource ? movedFolder + "/a.txt" : file))
	}

	@Test("判定之後來源被換成別的項目：搬回去並拒（unsupportedFileType），換上的項目留在原處", arguments: [false, true])
	func swappedSourceIsPutBack(replacing: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let target: String = inbox(fixture) + "/a.txt"
		if replacing { try fixture.write(target, "old") }
		try writeMovePolicy(fixture)
		let outside: String = fixture.outside
		let result: CallTool.Result = move(fixture, file, target) {
			try FileManager.default.moveItem(atPath: file, toPath: outside + "/original.txt")
			try FileManager.default.createDirectory(atPath: file + "/child", withIntermediateDirectories: true)
		}
		expectDenied(result, .unsupportedFileType)
		#expect(FileManager.default.fileExists(atPath: file + "/child"))
		#expect(try names(in: inbox(fixture)) == (replacing ? ["a.txt"] : []))
		if replacing { #expect(try text(target) == "old") }
	}

	@Test("判定之後來源多了一個硬連結：搬回去並拒（unsupportedFileType）")
	func sourceLinkedAfterJudgementIsPutBack() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		try writeMovePolicy(fixture)
		let other: String = fixture.outside + "/other-name.txt"
		let result: CallTool.Result = move(fixture, file, inbox(fixture) + "/a.txt") {
			try FileManager.default.linkItem(atPath: file, toPath: other)
		}
		expectDenied(result, .unsupportedFileType)
		#expect(try text(file) == "kept")
		#expect(try names(in: inbox(fixture)).isEmpty)
	}

	@Test("判定之後目的地才出現同名檔：不蓋掉（ioError），兩檔都在；紀錄為允許接拒絕，兩行都帶兩端路徑")
	func destinationAppearingLaterIsNotReplaced() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "new")
		let target: String = inbox(fixture) + "/a.txt"
		try writeMovePolicy(fixture)
		let recorder: AuditRecorder = .init()
		let result: CallTool.Result = move(fixture, file, target, recorder: recorder) {
			try Data("late".utf8).write(to: URL(fileURLWithPath: target))
		}
		expectDenied(result, .ioError)
		#expect(recorder.records.map(\.outcome) == [.allow, .deny])
		#expect(recorder.records.map(\.requestedPath) == [file, file])
		#expect(recorder.records.map(\.requestedDestination) == [target, target])
		let realTarget: String = fixture.realBase + "/home/Inbox/a.txt"
		#expect(recorder.records.map(\.realDestination) == [realTarget, realTarget])
		#expect(try text(file) == "new")
		#expect(try text(target) == "late")
	}

	@Test("判定之後要取代的檔被換成目錄：對調回去並拒（unsupportedFileType），兩邊維持原樣")
	func destinationTurnedDirectoryIsPutBack() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "new")
		let target: String = try fixture.write(inbox(fixture) + "/a.txt", "old")
		try writeMovePolicy(fixture)
		let result: CallTool.Result = move(fixture, file, target) {
			try FileManager.default.removeItem(atPath: target)
			try FileManager.default.createDirectory(atPath: target + "/child", withIntermediateDirectories: true)
		}
		expectDenied(result, .unsupportedFileType)
		#expect(try text(file) == "new")
		#expect(FileManager.default.fileExists(atPath: target + "/child"))
	}
}
