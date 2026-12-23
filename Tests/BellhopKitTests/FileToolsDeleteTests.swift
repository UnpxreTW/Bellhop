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

struct FileToolsDeleteTests {

	@Test("預設移到垃圾桶：原處消失、內容留在垃圾桶、記一行允許；政策准真刪時預設仍是垃圾桶", arguments: [false, true])
	func deleteMovesFileToTrashByDefault(permanentDelete: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		try writeDeletablePolicy(fixture, permanentDelete: permanentDelete)
		let recorder: AuditRecorder = .init()
		let output: [String: Any] = try expectAllowed(fixture.call("file_delete", file, recorder: recorder))
		#expect((output["real_path"] as? String)?.hasSuffix("/home/Documents/a.txt") == true)
		#expect(output["permanent"] as? Bool == false)
		#expect(!FileManager.default.fileExists(atPath: file))
		#expect(try String(contentsOfFile: fixture.trash + "/a.txt", encoding: .utf8) == "kept")
		#expect(recorder.records.map(\.outcome) == [.allow])
		#expect(recorder.records.map(\.tool) == ["file_delete"])
	}

	@Test("要求真刪但政策沒開：拒（permanentDeleteDisabled），檔案不動、也不改丟垃圾桶")
	func permanentDeleteRequiresPolicySwitch() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try writeDeletablePolicy(fixture)
		let recorder: AuditRecorder = .init()
		expectDenied(deletePermanently(fixture, file, recorder: recorder), .permanentDeleteDisabled)
		#expect(FileManager.default.fileExists(atPath: file))
		#expect(try trashedNames(fixture).isEmpty)
		#expect(recorder.records.map(\.reason) == [.permanentDeleteDisabled])
	}

	@Test("政策開了真刪：檔案移除、不進垃圾桶；另一條硬連結的內容不受影響")
	func permanentDeleteRemovesOnlyThisName() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "kept")
		let otherName: String = fixture.outside + "/other-name.txt"
		#expect(Darwin.link(file, otherName) == 0)
		try writeDeletablePolicy(fixture, permanentDelete: true)
		let output: [String: Any] = try expectAllowed(deletePermanently(fixture, file))
		#expect(output["permanent"] as? Bool == true)
		#expect(!FileManager.default.fileExists(atPath: file))
		#expect(try trashedNames(fixture).isEmpty)
		#expect(try String(contentsOfFile: otherName, encoding: .utf8) == "kept")
	}

	@Test("root 沒列 delete：兩種刪法都拒（notWritable），真刪開關不等於授權")
	func unlistedDeleteIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let others: [FileAccessWriteOperation] = [.create, .overwrite, .append, .move]
		try writeDeletablePolicy(fixture, writes: others, permanentDelete: true)
		expectDenied(fixture.call("file_delete", file), .notWritable)
		expectDenied(deletePermanently(fixture, file), .notWritable)
		#expect(FileManager.default.fileExists(atPath: file))
	}

	@Test("denies、內建硬拒、root 之外（含經 symlink 目錄繞出去）：照各自的原因碼拒，檔案都在")
	func deniedLocationsAreRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let denied: String = try fixture.write(fixture.root + "/private/a.txt")
		let credential: String = try fixture.write(fixture.root + "/.env")
		let outside: String = try fixture.write(fixture.outside + "/a.txt")
		try fixture.link(fixture.root + "/escape", to: fixture.outside)
		try writeDeletablePolicy(fixture, denies: [fixture.root + "/private"], permanentDelete: true)
		let cases: [(String, FileAccessReason)] = [
			(denied, .userDenied),
			(credential, .credentialStore),
			(outside, .outsideRoots),
			(fixture.root + "/escape/a.txt", .outsideRoots)
		]
		for (path, reason) in cases {
			expectDenied(fixture.call("file_delete", path), reason)
			expectDenied(deletePermanently(fixture, path), reason)
		}
		for path in [denied, credential, outside] {
			#expect(FileManager.default.fileExists(atPath: path), "\(path)")
		}
	}

	@Test("目標是 symlink 或目錄：拒（unsupportedFileType）；不存在：拒（ioError）。連結、連結指向的檔與目錄都在")
	func nonRegularTargetsAreRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/folder/a.txt")
		let link: String = fixture.root + "/link.txt"
		try fixture.link(link, to: file)
		try writeDeletablePolicy(fixture, permanentDelete: true)
		for path in [link, fixture.root + "/folder"] {
			expectDenied(fixture.call("file_delete", path), .unsupportedFileType)
			expectDenied(deletePermanently(fixture, path), .unsupportedFileType)
		}
		expectDenied(fixture.call("file_delete", fixture.root + "/missing.txt"), .ioError)
		#expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == file)
		#expect(FileManager.default.fileExists(atPath: file))
		#expect(try trashedNames(fixture).isEmpty)
	}

	@Test("允許紀錄寫不進去：拒（ioError），兩種刪法都不動檔案")
	func auditFailureLeavesFileInPlace() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try writeDeletablePolicy(fixture, permanentDelete: true)
		let failing: AuditRecorder = .init(failing: true)
		expectDenied(fixture.call("file_delete", file, recorder: failing), .ioError)
		expectDenied(deletePermanently(fixture, file, recorder: failing), .ioError)
		#expect(FileManager.default.fileExists(atPath: file))
	}

	@Test("垃圾桶失敗、或回報成功但檔案還在：拒（ioError）、不改成真刪，紀錄為允許接拒絕", arguments: [false, true])
	func trashFailureNeverFallsBackToPermanentDelete(throwing: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try writeDeletablePolicy(fixture, permanentDelete: true)
		let recorder: AuditRecorder = .init()
		let environment: FileToolsEnvironment = fixture.environment(
			audit: { try recorder.record($0) },
			trash: { _ in if throwing { throw CocoaError(.featureUnsupported) } }
		)
		let result: CallTool.Result = FileTools.handle(
			name: "file_delete",
			arguments: ["path": .string(file)],
			environment: environment
		)
		expectDenied(result, .ioError)
		#expect(FileManager.default.fileExists(atPath: file))
		#expect(recorder.records.map(\.outcome) == [.allow, .deny])
	}

	@Test("判定之後目錄被搬到 root 之外：動手之前重判而拒（outsideRoots），檔案還在", arguments: [false, true])
	func directoryMovedOutAfterJudgementIsRefused(permanent: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let folder: String = fixture.root + "/folder"
		let movedFolder: String = fixture.outside + "/folder"
		let file: String = try fixture.write(folder + "/a.txt")
		try writeDeletablePolicy(fixture, permanentDelete: true)
		// 稽核紀錄寫在判定與執行之間：借它在這個時點把目錄搬走。
		let environment: FileToolsEnvironment = fixture.environment(
			audit: { if $0.outcome == .allow { try FileManager.default.moveItem(atPath: folder, toPath: movedFolder) } },
			trash: { try FileManager.default.removeItem(at: $0) }
		)
		let result: CallTool.Result = FileTools.handle(
			name: "file_delete",
			arguments: ["path": .string(file), "permanent": .bool(permanent)],
			environment: environment
		)
		expectDenied(result, .outsideRoots)
		#expect(FileManager.default.fileExists(atPath: movedFolder + "/a.txt"))
	}

	@Test("判定之後目標被換成目錄：拒（unsupportedFileType），目錄與其下內容都在", arguments: [false, true])
	func targetTurnedDirectoryIsRefused(permanent: Bool) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try writeDeletablePolicy(fixture, permanentDelete: true)
		let environment: FileToolsEnvironment = fixture.environment(
			audit: { record in
				guard record.outcome == .allow else { return }
				try FileManager.default.removeItem(atPath: file)
				try FileManager.default.createDirectory(atPath: file + "/child", withIntermediateDirectories: true)
			},
			trash: { try FileManager.default.removeItem(at: $0) }
		)
		let result: CallTool.Result = FileTools.handle(
			name: "file_delete",
			arguments: ["path": .string(file), "permanent": .bool(permanent)],
			environment: environment
		)
		expectDenied(result, .unsupportedFileType)
		#expect(FileManager.default.fileExists(atPath: file + "/child"))
	}
}

// MARK: - 測試輔助

/// 寫政策檔：預設 root 准列目錄與指定的寫入操作（預設只有 `delete`）。
private func writeDeletablePolicy(
	_ fixture: FileAccessFixture,
	writes: [FileAccessWriteOperation] = [.delete],
	denies: [String] = [],
	permanentDelete: Bool = false
) throws {
	let root: FileAccessPolicyRoot = .init(path: fixture.root, listable: true, writes: writes)
	try fixture.writePolicy(
		.init(enabled: true, roots: [root], denies: denies, permanentDelete: permanentDelete)
	)
}

/// 呼叫 `file_delete` 並要求真刪。
private func deletePermanently(
	_ fixture: FileAccessFixture,
	_ path: String,
	recorder: AuditRecorder = .init()
) -> CallTool.Result {
	fixture.call("file_delete", path, extra: ["permanent": .bool(true)], recorder: recorder)
}

/// 假垃圾桶裡的檔名。
private func trashedNames(_ fixture: FileAccessFixture) throws -> [String] {
	try FileManager.default.contentsOfDirectory(atPath: fixture.trash)
}
