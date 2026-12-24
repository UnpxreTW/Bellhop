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

/// 檔案工具以目錄裡的實際檔名比對政策：請求用了檔案系統視為同名的另一種寫法時，套用同一組 root 與拒絕清單。
///
/// 改大小寫的案例只在暫存目錄所在的磁碟卷不分大小寫時執行；分大小寫的磁碟卷上那是另一個檔名，
/// 由 ``distinctNamesStaySeparate()`` 驗證。
struct FileToolsEntryNameTests {

	@Test("overwrite：檔案 root 沒列該操作就拒（notWritable），內容不變", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func overwriteUsesFileRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		let recorder: AuditRecorder = .init()
		expectDenied(write(fixture, fixture.root + "/" + name, "overwrite", recorder: recorder), .notWritable)
		#expect(try text(file) == "old")
		#expect(recorder.records.map(\.realPath) == [fixture.realBase + "/home/Documents/NOTES.md"])
	}

	@Test("append：檔案 root 沒列該操作就在判定階段拒（notWritable），不留允許紀錄", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func appendUsesFileRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [])
		let recorder: AuditRecorder = .init()
		expectDenied(write(fixture, fixture.root + "/" + name, "append", recorder: recorder), .notWritable)
		#expect(try text(file) == "old")
		#expect(recorder.records.map(\.outcome) == [.deny])
	}

	@Test("create：檔案 root 沒列該操作就拒（notWritable），既有內容不變", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func createUsesFileRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		expectDenied(write(fixture, fixture.root + "/" + name, "create"), .notWritable)
		#expect(try text(file) == "old")
	}

	@Test("刪除：檔案 root 沒列該操作就拒（notWritable）", .enabled(if: volumeIgnoresCase), arguments: alternateNames, [false, true])
	func deleteUsesFileRoot(name: String, permanent: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		let result: CallTool.Result = fixture.call(
			"file_delete",
			fixture.root + "/" + name,
			extra: ["permanent": .bool(permanent)]
		)
		expectDenied(result, .notWritable)
		#expect(try text(file) == "old")
	}

	@Test("搬移的來源端：檔案 root 沒列該操作就拒（notWritable），檔案留在原處", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func moveSourceUsesFileRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		expectDenied(move(fixture, fixture.root + "/" + name, fixture.root + "/moved.md"), .notWritable)
		#expect(try text(file) == "old")
		#expect(try names(in: fixture.root) == ["NOTES.md"])
	}

	@Test("搬移的目的端：檔案 root 沒列該操作就拒（notWritable），兩端內容不變", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func moveDestinationUsesFileRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		let source: String = try fixture.write(fixture.root + "/source.md", "new")
		expectDenied(move(fixture, source, fixture.root + "/" + name), .notWritable)
		#expect(try text(file) == "old")
		#expect(try text(source) == "new")
	}

	@Test("目錄 root：以另一種寫法的目錄名寫入，照該 root 判（notWritable）", .enabled(if: volumeIgnoresCase), arguments: ["inner", "INNER"])
	func parentDirectoryUsesDirectoryRoot(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/Inner/a.txt", "old")
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases),
					.init(path: fixture.root + "/Inner", listable: false)
				],
				denies: []
			)
		)
		let folder: String = fixture.root + "/" + name
		expectDenied(write(fixture, folder + "/a.txt", "overwrite"), .notWritable)
		expectDenied(write(fixture, folder + "/new.txt", "create"), .notWritable)
		expectDenied(write(fixture, folder + "/sub/new.txt", "create"), .notWritable)
		expectDenied(fixture.call("file_list", folder), .notListable)
		#expect(try text(file) == "old")
		#expect(try names(in: fixture.root + "/Inner") == ["a.txt"])
	}

	@Test("唯讀工具：回傳與紀錄的真實路徑是實際檔名", .enabled(if: volumeIgnoresCase), arguments: alternateNames)
	func readingReportsActualName(name: String) throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.write(fixture.root + "/NOTES.md", "old")
		try fixture.writeDefaultPolicy()
		let recorder: AuditRecorder = .init()
		try expectAllowed(fixture.call("file_read", fixture.root + "/" + name, recorder: recorder))
		try expectAllowed(fixture.call("file_stat", fixture.root + "/" + name, recorder: recorder))
		let realPath: String = fixture.realBase + "/home/Documents/NOTES.md"
		#expect(recorder.records.map(\.realPath) == [realPath, realPath])
	}

	@Test("Unicode 分解形的檔名：照檔案 root 判（notWritable），不受磁碟卷分不分大小寫影響")
	func decomposedNameUsesFileRoot() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append], name: "caf\u{E9}.md")
		expectDenied(write(fixture, fixture.root + "/cafe\u{301}.md", "overwrite"), .notWritable)
		expectDenied(move(fixture, fixture.root + "/cafe\u{301}.md", fixture.root + "/moved.md"), .notWritable)
		#expect(try text(file) == "old")
	}

	@Test("拒絕清單：以大小寫折疊比對既有檔，內建硬拒與 denies 都照各自的原因碼拒", .enabled(if: volumeIgnoresCase))
	func denyListsFoldCase() throws {
		let fixture: FileAccessFixture = try .init()
		let key: String = try fixture.write(fixture.root + "/id_rsa", "old")
		let listed: String = try fixture.write(fixture.root + "/secret.txt", "old")
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases)],
				denies: [listed]
			)
		)
		expectDenied(move(fixture, fixture.root + "/id_r\u{17F}a", fixture.root + "/moved.txt"), .credentialStore)
		expectDenied(write(fixture, fixture.root + "/\u{17F}ecret.txt", "overwrite"), .userDenied)
		#expect(try text(key) == "old")
		#expect(try text(listed) == "old")
	}

	@Test("拒絕清單：目標還不存在時同樣套用，不建立任何項目")
	func denyListsCoverAbsentTargets() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases)],
				denies: [fixture.root + "/stra\u{DF}e"]
			)
		)
		expectDenied(write(fixture, fixture.root + "/id_r\u{17F}a", "create"), .credentialStore)
		expectDenied(write(fixture, fixture.root + "/.\u{17F}\u{17F}h/config", "create"), .credentialStore)
		expectDenied(write(fixture, fixture.root + "/STRASSE/a.txt", "create"), .userDenied)
		#expect(try names(in: fixture.root).isEmpty)
	}

	@Test(
		"同一目錄有同一個檔的兩個名字：取寫法相符的那一個；兩個都相符時判不出，拒（ioError）",
		.enabled(if: volumeIgnoresCase),
		arguments: [("other.md", false), ("\u{131}.md", true)]
	)
	func linkedNamesAreToldApart(link: String, ambiguous: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/i.md", "old")
		try FileManager.default.linkItem(atPath: file, toPath: fixture.root + "/" + link)
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases)],
				denies: []
			)
		)
		let result: CallTool.Result = write(fixture, fixture.root + "/I.md", "overwrite")
		if ambiguous {
			expectDenied(result, .ioError)
		} else {
			try expectAllowed(result)
		}
		#expect(try text(file) == (ambiguous ? "old" : "new"))
		#expect(try text(fixture.root + "/" + link) == "old")
	}

	@Test("同一目錄有折疊後相同的另一個檔：不混淆，各照自己的 root 判", .enabled(if: volumeIgnoresCase))
	func similarNamesAreToldApart() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append], name: "i.md")
		let similar: String = try fixture.write(fixture.root + "/\u{131}.md", "old")
		expectDenied(write(fixture, fixture.root + "/I.md", "overwrite"), .notWritable)
		try expectAllowed(write(fixture, similar, "overwrite"))
		#expect(try text(file) == "old")
		#expect(try text(similar) == "new")
	}

	@Test(
		"判定之後目標或 root 改名：動手之前以當下的名稱重判而拒（notWritable），兩個檔都不變",
		.enabled(if: volumeIgnoresCase),
		arguments: MutatingCall.allCases,
		StrictRoot.allCases
	)
	func renamedAfterJudgementIsRefused(call: MutatingCall, strictRoot: StrictRoot) throws {
		let fixture: FileAccessFixture = try .init()
		let root: String = fixture.root
		try fixture.write(root + "/strict/NOTES.md", "strict")
		try FileManager.default.createSymbolicLink(atPath: root + "/alias", withDestinationPath: root + "/strict")
		let file: String = try fixture.write(root + "/loose/notes.md", "old")
		let other: String = try fixture.write(root + "/other.md", "other")
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: root, listable: true, writes: FileAccessWriteOperation.allCases),
					.init(path: root + strictRoot.rawValue, listable: false, writes: [])
				],
				denies: [],
				permanentDelete: true
			)
		)
		let folder: String = strictRoot == .directory ? "/STRICT" : "/strict"
		let audit: @Sendable (FileAccessAuditRecord) throws -> Void = { record in
			guard record.outcome == .allow else { return }
			try FileManager.default.moveItem(atPath: root + "/strict", toPath: root + "/former")
			if strictRoot == .symlink { try FileManager.default.removeItem(atPath: root + "/alias") }
			if strictRoot == .file {
				try FileManager.default.moveItem(atPath: file, toPath: root + "/loose/interim.md")
				try FileManager.default.moveItem(atPath: root + "/loose/interim.md", toPath: root + "/loose/NOTES.md")
			}
			try FileManager.default.moveItem(atPath: root + "/loose", toPath: root + folder)
		}
		let result: CallTool.Result = FileTools.handle(
			name: call.tool,
			arguments: call.arguments(target: file, other: other),
			environment: fixture.environment(audit: audit)
		)
		expectDenied(result, .notWritable)
		#expect(try text(root + folder + "/notes.md") == "old")
		#expect(try text(other) == "other")
	}

	@Test("分大小寫的磁碟卷：只差大小寫的兩個檔各照自己的 root 判", .enabled(if: !volumeIgnoresCase))
	func distinctNamesStaySeparate() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try writeNestedPolicy(fixture, inner: [.append])
		let other: String = try fixture.write(fixture.root + "/notes.md", "old")
		try expectAllowed(write(fixture, other, "overwrite"))
		expectDenied(write(fixture, file, "overwrite"), .notWritable)
		#expect(try text(other) == "new")
		#expect(try text(file) == "old")
	}
}

// MARK: - 測試輔助

/// `NOTES.md` 在不分大小寫的磁碟卷上的其他寫法；第二個含 `ſ`（U+017F），大小寫折疊後等於 `s`。
private let alternateNames: [String] = ["notes.md", "NOTE\u{17F}.md"]

/// 較嚴的 root 在政策裡的寫法（相對於外層 root）。
internal enum StrictRoot: String, CaseIterable {

	case file = "/strict/NOTES.md"

	case directory = "/strict"

	case symlink = "/alias"
}

/// 會改動檔案系統的呼叫，目標都是既有檔。
internal enum MutatingCall: CaseIterable {

	case overwrite

	case append

	case trash

	case permanentDelete

	case moveSource

	case moveDestination

	/// 工具名。
	internal var tool: String {
		switch self {
		case .overwrite, .append: "file_write"
		case .trash, .permanentDelete: "file_delete"
		case .moveSource, .moveDestination: "file_move"
		}
	}

	/// 以 `target` 為目標的參數；搬移的另一端是 `other`（來源端）或 `other` 旁的新檔名（目的端）。
	internal func arguments(target: String, other: String) -> [String: Value] {
		switch self {
		case .overwrite: ["path": .string(target), "operation": "overwrite", "content": "new"]
		case .append: ["path": .string(target), "operation": "append", "content": "new"]
		case .trash: ["path": .string(target)]
		case .permanentDelete: ["path": .string(target), "permanent": true]
		case .moveSource: ["path": .string(target), "destination": .string(other + ".moved")]
		case .moveDestination: ["path": .string(other), "destination": .string(target)]
		}
	}
}

/// 寫一個檔案與政策：外層目錄 root 准所有操作，該檔自己的 root 只准 `inner`；回傳該檔路徑。
private func writeNestedPolicy(
	_ fixture: FileAccessFixture,
	inner: [FileAccessWriteOperation],
	name: String = "NOTES.md"
) throws -> String {
	let file: String = try fixture.write(fixture.root + "/" + name, "old")
	try fixture.writePolicy(
		.init(
			enabled: true,
			roots: [
				.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases),
				.init(path: file, listable: false, writes: inner)
			],
			denies: []
		)
	)
	return file
}

/// 呼叫 `file_write`，內容固定為 `new`。
private func write(
	_ fixture: FileAccessFixture,
	_ path: String,
	_ operation: String,
	recorder: AuditRecorder = .init()
) -> CallTool.Result {
	fixture.call(
		"file_write",
		path,
		extra: ["operation": .string(operation), "content": .string("new")],
		recorder: recorder
	)
}
