//
//  BellhopKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
import MCP
import Testing

@testable import BellhopKit

struct FileToolsMoveTests {

	@Test("搬到另一個 root：來源消失、內容在目的地、輸出與稽核各帶兩個路徑")
	func moveCarriesFileToAnotherRoot() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		let target: String = inbox(fixture) + "/b.txt"
		try writeMovePolicy(fixture)
		let recorder: AuditRecorder = .init()
		let output: [String: Any] = try expectAllowed(move(fixture, file, target, recorder: recorder))
		#expect(output["real_path"] as? String == fixture.realBase + "/home/Documents/a.txt")
		#expect(output["real_destination"] as? String == fixture.realBase + "/home/Inbox/b.txt")
		#expect(output["replaced"] as? Bool == false)
		#expect(!FileManager.default.fileExists(atPath: file))
		#expect(try text(target) == "kept")
		let expected: FileAccessAuditRecord = .init(
			time: Date(timeIntervalSince1970: 1_800_000_000),
			tool: "file_move",
			requestedPath: file,
			realPath: fixture.realBase + "/home/Documents/a.txt",
			outcome: .allow,
			reason: nil,
			requestedDestination: target,
			realDestination: fixture.realBase + "/home/Inbox/b.txt"
		)
		#expect(recorder.records == [expected])
		let line: String = try #require(String(data: expected.jsonLine(), encoding: .utf8))
		#expect(line.contains(#""requested_destination":"\#(target)""#))
		#expect(line.contains(#""real_destination":"\#(fixture.realBase)/home/Inbox/b.txt""#))
	}

	@Test("超過 10 MiB 的檔照搬，大小不變")
	func moveHasNoSizeLimit() throws {
		let fixture: FileAccessFixture = try .init()
		let size: Int = 10 * 1024 * 1024 + 1
		let file: String = try fixture.writeData(fixture.root + "/big.bin", Data(count: size))
		try writeMovePolicy(fixture)
		try expectAllowed(move(fixture, file, inbox(fixture) + "/big.bin"))
		let attributes: [FileAttributeKey: Any] = try FileManager.default.attributesOfItem(
			atPath: inbox(fixture) + "/big.bin"
		)
		#expect((attributes[.size] as? NSNumber)?.intValue == size)
	}

	@Test(
		"來源端缺 delete 或 move：拒（notWritable）、訊息指來源、兩端不動",
		arguments: [FileAccessWriteOperation.delete, .move]
	)
	func sourceNeedsDeleteAndMove(missing: FileAccessWriteOperation) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let target: String = inbox(fixture) + "/a.txt"
		try writeMovePolicy(fixture, source: FileAccessWriteOperation.allCases.filter { $0 != missing })
		let result: CallTool.Result = move(fixture, file, target)
		expectDenied(result, .notWritable)
		#expect(resultText(result)?.contains("\"\(file)\"") == true)
		#expect(FileManager.default.fileExists(atPath: file))
		#expect(!FileManager.default.fileExists(atPath: target))
	}

	@Test(
		"目的端缺 create 或 move：拒（notWritable）、訊息指目的地、兩端不動",
		arguments: [FileAccessWriteOperation.create, .move]
	)
	func destinationNeedsCreateAndMove(missing: FileAccessWriteOperation) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let existing: String = try fixture.write(inbox(fixture) + "/existing.txt", "old")
		let target: String = inbox(fixture) + "/a.txt"
		try writeMovePolicy(fixture, destination: FileAccessWriteOperation.allCases.filter { $0 != missing })
		let result: CallTool.Result = move(fixture, file, target)
		expectDenied(result, .notWritable)
		#expect(resultText(result)?.contains("\"\(target)\"") == true)
		expectDenied(move(fixture, file, existing), .notWritable)
		#expect(FileManager.default.fileExists(atPath: file))
		#expect(!FileManager.default.fileExists(atPath: target))
		#expect(try text(existing) == "old")
	}

	@Test("目的地已有同名檔：沒列 overwrite 時拒（notWritable）且兩檔不變；有列時取代")
	func replacingNeedsOverwrite() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "new")
		let existing: String = try fixture.write(inbox(fixture) + "/a.txt", "old")
		try writeMovePolicy(fixture, destination: [.create, .append, .delete, .move])
		expectDenied(move(fixture, file, existing), .notWritable)
		#expect(try text(file) == "new")
		#expect(try text(existing) == "old")
		try writeMovePolicy(fixture, destination: [.create, .overwrite, .move])
		let output: [String: Any] = try expectAllowed(move(fixture, file, existing))
		#expect(output["replaced"] as? Bool == true)
		#expect(try text(existing) == "new")
		#expect(try names(in: fixture.root).isEmpty)
		#expect(try names(in: inbox(fixture)) == ["a.txt"])
	}

	@Test("denies、內建硬拒、root 之外（含經 symlink 目錄繞出去）：任一端都照各自的原因碼拒，不建立目錄")
	func deniedLocationsAreRefusedOnBothEnds() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.link(fixture.root + "/escape", to: fixture.outside)
		try writeMovePolicy(fixture, denies: [fixture.root + "/private"])
		let cases: [(String, FileAccessReason)] = [
			(fixture.root + "/private/b.txt", .userDenied),
			(fixture.root + "/.ssh/b.txt", .credentialStore),
			(fixture.outside + "/b.txt", .outsideRoots),
			(fixture.root + "/escape/b.txt", .outsideRoots)
		]
		for (path, reason) in cases {
			expectDenied(move(fixture, file, path), reason)
		}
		#expect(try names(in: fixture.root) == ["a.txt", "escape"])
		#expect(try names(in: fixture.outside).isEmpty)
		for (path, reason) in cases {
			try fixture.write(path)
			expectDenied(move(fixture, path, inbox(fixture) + "/b.txt"), reason)
			#expect(FileManager.default.fileExists(atPath: path), "\(path)")
		}
		#expect(try names(in: inbox(fixture)).isEmpty)
	}

	@Test("來源是 symlink、目錄或連結數大於 1 的檔：拒（unsupportedFileType）；不存在：拒（ioError）")
	func nonRegularSourcesAreRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let folderFile: String = try fixture.write(fixture.root + "/folder/a.txt")
		let link: String = fixture.root + "/link.txt"
		try fixture.link(link, to: folderFile)
		let linked: String = try fixture.write(fixture.root + "/linked.txt")
		#expect(Darwin.link(linked, fixture.outside + "/other-name.txt") == 0)
		try writeMovePolicy(fixture)
		for path in [link, fixture.root + "/folder", linked] {
			expectDenied(move(fixture, path, inbox(fixture) + "/moved"), .unsupportedFileType)
		}
		expectDenied(move(fixture, fixture.root + "/missing.txt", inbox(fixture) + "/moved"), .ioError)
		#expect(try names(in: fixture.root) == ["folder", "link.txt", "linked.txt"])
		#expect(try names(in: inbox(fixture)).isEmpty)
	}

	@Test("目的地是 symlink 或目錄：拒（unsupportedFileType）、不搬進資料夾、連結指向的檔不變")
	func nonRegularDestinationsAreRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "new")
		let pointed: String = try fixture.write(fixture.outside + "/pointed.txt", "outside")
		let link: String = inbox(fixture) + "/link.txt"
		let folder: String = inbox(fixture) + "/folder"
		try writeMovePolicy(fixture)
		try fixture.link(link, to: pointed)
		try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
		expectDenied(move(fixture, file, link), .unsupportedFileType)
		expectDenied(move(fixture, file, folder), .unsupportedFileType)
		#expect(try text(file) == "new")
		#expect(try text(pointed) == "outside")
		#expect(try names(in: folder).isEmpty)
	}

	@Test("目的地就是來源檔本身（同一路徑、或經 symlink 目錄繞回原處）：拒（ioError），檔案還在")
	func movingOntoItselfKeepsFile() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/folder/a.txt", "kept")
		try fixture.link(fixture.root + "/alias", to: fixture.root + "/folder")
		try writeMovePolicy(fixture)
		let recorder: AuditRecorder = .init()
		expectDenied(move(fixture, file, file, recorder: recorder), .ioError)
		expectDenied(move(fixture, file, fixture.root + "/alias/a.txt", recorder: recorder), .ioError)
		#expect(recorder.records.map(\.outcome) == [.deny, .deny])
		try writeMovePolicy(fixture, source: [.create, .delete, .move])
		expectDenied(move(fixture, file, file), .notWritable)
		#expect(try text(file) == "kept")
	}

	@Test("只改檔名大小寫：不分大小寫的磁碟卷上是同一個檔，拒（ioError），檔名不變", .enabled(if: volumeIgnoresCase))
	func caseOnlyRenameIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		try writeMovePolicy(fixture)
		let recorder: AuditRecorder = .init()
		expectDenied(move(fixture, file, fixture.root + "/A.TXT", recorder: recorder), .ioError)
		#expect(recorder.records.map(\.outcome) == [.deny])
		#expect(try names(in: fixture.root) == ["a.txt"])
		#expect(try text(file) == "kept")
	}

	@Test("經 symlink 目錄繞到准 move 的 root：字面路徑所在的 root 沒列 move 照樣拒（notWritable）")
	func literalRootNeedsMoveOnBothEnds() throws {
		let fixture: FileAccessFixture = try .init()
		let outer: String = try fixture.write(fixture.root + "/a.txt", "kept")
		let inner: String = try fixture.write(inbox(fixture) + "/b.txt", "kept")
		try fixture.link(fixture.root + "/link", to: inbox(fixture))
		let all: [FileAccessWriteOperation] = FileAccessWriteOperation.allCases
		try writeMovePolicy(fixture, source: all.filter { $0 != .move }, destination: all)
		expectDenied(move(fixture, fixture.root + "/link/b.txt", inbox(fixture) + "/moved.txt"), .notWritable)
		expectDenied(move(fixture, inner, fixture.root + "/link/moved.txt"), .notWritable)
		#expect(try names(in: inbox(fixture)) == ["b.txt"])
		// 對照：同樣繞路、字面的 root 也列 move 時就准。
		try writeMovePolicy(fixture, source: all, destination: all)
		try expectAllowed(move(fixture, outer, fixture.root + "/link/moved.txt"))
		#expect(try names(in: inbox(fixture)) == ["b.txt", "moved.txt"])
	}

	@Test("目的地缺的父目錄在准 create 的位置內自動建立")
	func missingDestinationDirectoriesAreCreated() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		try writeMovePolicy(fixture)
		let target: String = inbox(fixture) + "/new/deep/a.txt"
		try expectAllowed(move(fixture, file, target))
		#expect(try text(target) == "kept")
		#expect(!FileManager.default.fileExists(atPath: file))
	}

	@Test("兩端在不同磁碟卷：判定時就拒（ioError）、來源還在，不改成複製")
	func crossVolumeMoveIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		// `/dev` 是另一個檔案系統，不必掛載磁碟卷就能測；判定階段就會拒絕，不會真的去寫它。
		try writeMovePolicy(fixture, extraRoot: "/dev")
		let recorder: AuditRecorder = .init()
		expectDenied(move(fixture, file, "/dev/bellhop-move-test", recorder: recorder), .ioError)
		#expect(recorder.records.map(\.outcome) == [.deny])
		#expect(FileManager.default.fileExists(atPath: file))
	}

	@Test("允許紀錄寫不進去：拒（ioError），不搬、不取代、不建立目錄")
	func auditFailureLeavesBothEndsUntouched() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "new")
		let existing: String = try fixture.write(inbox(fixture) + "/a.txt", "old")
		try writeMovePolicy(fixture)
		let failing: AuditRecorder = .init(failing: true)
		expectDenied(move(fixture, file, inbox(fixture) + "/b.txt", recorder: failing), .ioError)
		expectDenied(move(fixture, file, inbox(fixture) + "/new/b.txt", recorder: failing), .ioError)
		expectDenied(move(fixture, file, existing, recorder: failing), .ioError)
		#expect(try text(file) == "new")
		#expect(try text(existing) == "old")
		#expect(try names(in: inbox(fixture)) == ["a.txt"])
	}
}

// MARK: - 測試輔助

/// 暫存目錄所在的磁碟卷是否不分大小寫。
private let volumeIgnoresCase: Bool = FileManager.default.fileExists(atPath: NSTemporaryDirectory().uppercased())
