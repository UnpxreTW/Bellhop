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

struct FileToolsWriteTests {

	@Test("create：寫出新檔、回傳真實路徑與位元組數、先記允許紀錄、不留暫存檔")
	func createWritesNewFile() throws {
		let fixture: FileAccessFixture = try .init()
		try writeWritablePolicy(fixture, [.create])
		let recorder: AuditRecorder = .init()
		let target: String = fixture.root + "/note.txt"
		let output: [String: Any] = try expectAllowed(write(fixture, target, "create", "hello", recorder: recorder))
		#expect(try String(contentsOfFile: target, encoding: .utf8) == "hello")
		#expect((output["real_path"] as? String)?.hasSuffix("/home/Documents/note.txt") == true)
		#expect(output["operation"] as? String == "create")
		#expect(output["bytes_written"] as? Int == 5)
		#expect(recorder.records.map(\.outcome) == [.allow])
		#expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root) == ["note.txt"])
	}

	@Test("create：目標已存在（檔案或懸空的 symlink）一律拒（ioError），既有內容不變")
	func createRefusesExistingItem() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "old")
		let link: String = fixture.root + "/dangling"
		try fixture.link(link, to: fixture.outside + "/missing.txt")
		try writeWritablePolicy(fixture, [.create, .overwrite])
		expectDenied(write(fixture, file, "create", "new"), .ioError)
		expectDenied(write(fixture, link, "create", "new"), .ioError)
		#expect(try String(contentsOfFile: file, encoding: .utf8) == "old")
		#expect(!FileManager.default.fileExists(atPath: fixture.outside + "/missing.txt"))
	}

	@Test("create：缺的父目錄在准 create 的位置內自動建；被拒的位置不建任何目錄")
	func createMakesMissingDirectoriesOnlyWhereAllowed() throws {
		let fixture: FileAccessFixture = try .init()
		try writeWritablePolicy(fixture, [.create, .overwrite], denies: [fixture.root + "/private"])
		try expectAllowed(write(fixture, fixture.root + "/a/b/c.txt", "create", "x"))
		#expect(try String(contentsOfFile: fixture.root + "/a/b/c.txt", encoding: .utf8) == "x")
		expectDenied(write(fixture, fixture.root + "/private/new/c.txt", "create", "x"), .userDenied)
		expectDenied(write(fixture, fixture.root + "/.ssh/new/c.txt", "create", "x"), .credentialStore)
		expectDenied(write(fixture, fixture.root + "/missing/c.txt", "overwrite", "x"), .ioError)
		for path in ["/private", "/.ssh", "/missing"] {
			#expect(!FileManager.default.fileExists(atPath: fixture.root + path), "\(path)")
		}
	}

	@Test("路徑中途的 symlink 指到 root 之外：以真實路徑判定而拒，root 外不出現任何項目")
	func symlinkedParentOutsideRootIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.link(fixture.root + "/escape", to: fixture.outside)
		try writeWritablePolicy(fixture, FileAccessWriteOperation.allCases)
		expectDenied(write(fixture, fixture.root + "/escape/a.txt", "create", "x"), .outsideRoots)
		expectDenied(write(fixture, fixture.root + "/escape/new/a.txt", "create", "x"), .outsideRoots)
		#expect(try FileManager.default.contentsOfDirectory(atPath: fixture.outside).isEmpty)
	}

	@Test("overwrite：換上新內容並沿用 rwx 權限位元、不沿用 setuid；目標不存在時拒（ioError）、不新建")
	func overwriteReplacesExistingFile() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "old")
		let executable: String = try fixture.write(fixture.root + "/tool", "old")
		#expect(chmod(file, 0o600) == 0)
		#expect(chmod(executable, 0o4755) == 0)
		try writeWritablePolicy(fixture, [.overwrite])
		try expectAllowed(write(fixture, file, "overwrite", "new"))
		try expectAllowed(write(fixture, executable, "overwrite", "new"))
		#expect(try String(contentsOfFile: file, encoding: .utf8) == "new")
		#expect(try permissions(of: file) == 0o600)
		#expect(try permissions(of: executable) == 0o755)
		expectDenied(write(fixture, fixture.root + "/b.txt", "overwrite", "new"), .ioError)
		#expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root).sorted() == ["a.txt", "tool"])
	}

	@Test("append：接在檔尾；連結數大於 1 的檔拒（unsupportedFileType）、內容不變")
	func appendAddsToEndOfSingleLinkFile() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/log.txt", "a\n")
		let linked: String = try fixture.write(fixture.root + "/linked.txt", "kept\n")
		#expect(Darwin.link(linked, fixture.outside + "/other-name.txt") == 0)
		try writeWritablePolicy(fixture, [.append])
		let output: [String: Any] = try expectAllowed(write(fixture, file, "append", "b\n"))
		#expect(output["bytes_written"] as? Int == 2)
		#expect(try String(contentsOfFile: file, encoding: .utf8) == "a\nb\n")
		expectDenied(write(fixture, linked, "append", "x"), .unsupportedFileType)
		#expect(try String(contentsOfFile: linked, encoding: .utf8) == "kept\n")
	}

	@Test("overwrite／append 的目標是 symlink 或目錄：拒（unsupportedFileType），連結指向的檔不變")
	func nonRegularTargetsAreRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let outsideFile: String = try fixture.write(fixture.outside + "/target.txt", "outside")
		let link: String = fixture.root + "/link.txt"
		try fixture.link(link, to: outsideFile)
		try FileManager.default.createDirectory(atPath: fixture.root + "/folder", withIntermediateDirectories: true)
		try writeWritablePolicy(fixture, [.overwrite, .append])
		for operation in ["overwrite", "append"] {
			expectDenied(write(fixture, link, operation, "x"), .unsupportedFileType)
			expectDenied(write(fixture, fixture.root + "/folder", operation, "x"), .unsupportedFileType)
		}
		#expect(try String(contentsOfFile: outsideFile, encoding: .utf8) == "outside")
	}

	@Test("root 沒列該操作：拒（notWritable），既有內容不變")
	func unlistedOperationIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "old")
		try writeWritablePolicy(fixture, [.create])
		expectDenied(write(fixture, file, "overwrite", "new"), .notWritable)
		expectDenied(write(fixture, file, "append", "new"), .notWritable)
		#expect(try String(contentsOfFile: file, encoding: .utf8) == "old")
	}

	@Test("允許紀錄寫不進去：拒（ioError），不建檔、不建目錄、不改既有檔")
	func auditFailureLeavesFileSystemUntouched() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt", "old\n")
		try writeWritablePolicy(fixture, [.create, .overwrite, .append])
		let failing: AuditRecorder = .init(failing: true)
		expectDenied(write(fixture, fixture.root + "/new.txt", "create", "x", recorder: failing), .ioError)
		expectDenied(write(fixture, fixture.root + "/dir/new.txt", "create", "x", recorder: failing), .ioError)
		expectDenied(write(fixture, file, "overwrite", "x", recorder: failing), .ioError)
		expectDenied(write(fixture, file, "append", "x", recorder: failing), .ioError)
		#expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root) == ["a.txt"])
		#expect(try String(contentsOfFile: file, encoding: .utf8) == "old\n")
	}

	@Test("內容超過 10 MiB：拒（tooLarge）、不建檔；剛好 10 MiB 可寫")
	func oversizedContentIsRefused() throws {
		let fixture: FileAccessFixture = try .init()
		try writeWritablePolicy(fixture, [.create])
		let exact: String = .init(repeating: "a", count: 10 * 1024 * 1024)
		expectDenied(write(fixture, fixture.root + "/big.txt", "create", exact + "a"), .tooLarge)
		#expect(!FileManager.default.fileExists(atPath: fixture.root + "/big.txt"))
		try expectAllowed(write(fixture, fixture.root + "/exact.txt", "create", exact))
	}

	@Test("operation 不是三種之一、或缺 content：回錯、不寫紀錄")
	func invalidArgumentsAreErrors() throws {
		let fixture: FileAccessFixture = try .init()
		try writeWritablePolicy(fixture, FileAccessWriteOperation.allCases)
		let recorder: AuditRecorder = .init()
		let target: String = fixture.root + "/a.txt"
		for operation in ["delete", "move", "Create"] {
			let result: CallTool.Result = write(fixture, target, operation, "x", recorder: recorder)
			#expect(result.isError == true)
			#expect(resultText(result)?.hasPrefix("Invalid operation") == true, "\(operation)")
		}
		let missing: CallTool.Result = fixture.call(
			"file_write",
			target,
			extra: ["operation": .string("create")],
			recorder: recorder
		)
		#expect(missing.isError == true)
		#expect(resultText(missing)?.hasPrefix("Missing content") == true)
		#expect(recorder.records.isEmpty)
		#expect(!FileManager.default.fileExists(atPath: target))
	}
}

// MARK: - 測試輔助

/// 寫政策檔：預設 root 准列目錄與指定的寫入操作。
private func writeWritablePolicy(
	_ fixture: FileAccessFixture,
	_ writes: [FileAccessWriteOperation],
	denies: [String] = []
) throws {
	let root: FileAccessPolicyRoot = .init(path: fixture.root, listable: true, writes: writes)
	try fixture.writePolicy(.init(enabled: true, roots: [root], denies: denies))
}

/// 讀檔案的權限位元（含 setuid、setgid、sticky）。
private func permissions(of path: String) throws -> Int? {
	let attributes: [FileAttributeKey: Any] = try FileManager.default.attributesOfItem(atPath: path)
	return (attributes[.posixPermissions] as? NSNumber)?.intValue
}

/// 呼叫 `file_write`。
private func write(
	_ fixture: FileAccessFixture,
	_ path: String,
	_ operation: String,
	_ content: String,
	recorder: AuditRecorder = .init()
) -> CallTool.Result {
	fixture.call(
		"file_write",
		path,
		extra: ["operation": .string(operation), "content": .string(content)],
		recorder: recorder
	)
}
