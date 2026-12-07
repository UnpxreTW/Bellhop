//
//  BellhopKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import BellhopKit

struct FileAccessWritePolicyTests {

	@Test("writes 缺省為空、permanentDelete 缺省為 false")
	func writeFieldsDefaultToStrictSide() throws {
		let fixture: FileAccessFixture = try .init()
		try Data(#"{"enabled": true, "roots": [{"path": "~/Documents"}]}"#.utf8).write(to: fixture.policyURL)
		let policy: FileAccessPolicy = try #require(FileAccessPolicy.load(from: fixture.policyURL))
		#expect(policy.roots == [.init(path: "~/Documents", listable: false, writes: [])])
		#expect(policy.permanentDelete == false)
	}

	@Test("writes 與 permanentDelete 自 JSON 解出")
	func writeFieldsAreDecoded() throws {
		let fixture: FileAccessFixture = try .init()
		let body: String = #"""
			{"enabled": true, "permanentDelete": true,
			 "roots": [{"path": "~/Documents", "writes": ["create", "overwrite", "append", "delete", "move"]}]}
			"""#
		try Data(body.utf8).write(to: fixture.policyURL)
		let policy: FileAccessPolicy = try #require(FileAccessPolicy.load(from: fixture.policyURL))
		#expect(policy.roots.first?.writes == [.create, .overwrite, .append, .delete, .move])
		#expect(policy.permanentDelete == true)
	}

	@Test("未知的寫入操作名、型別不對、拼錯的鍵：整份政策不合法、原因碼 policyUnavailable")
	func malformedWriteFieldsAreUnavailable() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let bodies: [String] = [
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "writes": ["rename"]}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "writes": ["Create"]}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "writes": "create"}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "write": ["create"]}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)"}], "permanentDelete": "yes"}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)"}], "permanent_delete": true}"#
		]
		for body in bodies {
			try Data(body.utf8).write(to: fixture.policyURL)
			#expect(FileAccessPolicy.load(from: fixture.policyURL) == nil, "\(body)")
			expectDenied(fixture.call("file_read", file), .policyUnavailable)
		}
	}

	@Test("root 列出的操作才准，沒列的回 notWritable；尚不存在的目標也判得出")
	func onlyListedOperationsArePermitted() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.writePolicy(
			.init(enabled: true, roots: [.init(path: fixture.root, listable: true, writes: [.create, .append])], denies: [])
		)
		let checker: FileAccessChecker = try fixture.checker()
		let target: String = fixture.root + "/new/note.txt"
		#expect(try checker.checkLiteral("~/Documents/new/note.txt", permitting: .create).get() == target)
		#expect(try checker.checkLiteral(target, permitting: .append).get() == target)
		for operation in [FileAccessWriteOperation.overwrite, .delete, .move] {
			#expect(checker.checkLiteral(target, permitting: operation) == .failure(.notWritable), "\(operation)")
		}
	}

	@Test("writes 為空的 root 照常可讀、任何寫入都拒")
	func emptyWritesIsReadOnly() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let checker: FileAccessChecker = try fixture.checker()
		try expectAllowed(fixture.call("file_read", file))
		for operation in FileAccessWriteOperation.allCases {
			#expect(checker.checkLiteral(file, permitting: operation) == .failure(.notWritable), "\(operation)")
		}
	}

	@Test("重疊的 root：任一個沒列該操作，該處即不准（即使較深的 root 有列）")
	func overlappingRootsRequireEveryRoot() throws {
		let fixture: FileAccessFixture = try .init()
		try FileManager.default.createDirectory(atPath: fixture.root + "/inner", withIntermediateDirectories: true)
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: fixture.root, listable: true, writes: [.create]),
					.init(path: fixture.root + "/inner", listable: true, writes: [.create, .delete])
				],
				denies: []
			)
		)
		let checker: FileAccessChecker = try fixture.checker()
		let target: String = fixture.root + "/inner/a.txt"
		#expect(checker.checkLiteral(target, permitting: .delete) == .failure(.notWritable))
		#expect(try checker.checkLiteral(target, permitting: .create).get() == target)
	}

	@Test("寫入照樣受內建硬拒、denies、root 範圍、總開關與政策合法性限制")
	func readSideChecksApplyToWrites() throws {
		let fixture: FileAccessFixture = try .init()
		let everything: [FileAccessWriteOperation] = FileAccessWriteOperation.allCases
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [.init(path: fixture.root, listable: true, writes: everything)],
				denies: [fixture.root + "/private"]
			)
		)
		let checker: FileAccessChecker = try fixture.checker()
		for operation in everything {
			#expect(checker.checkLiteral(fixture.root + "/.env", permitting: operation) == .failure(.credentialStore))
			#expect(checker.checkLiteral(fixture.root + "/.ssh/config", permitting: operation) == .failure(.credentialStore))
			#expect(checker.checkLiteral(fixture.root + "/key.pem", permitting: operation) == .failure(.credentialStore))
			#expect(checker.checkLiteral(fixture.root + "/private/a.txt", permitting: operation) == .failure(.userDenied))
			#expect(checker.checkLiteral(fixture.outside + "/a.txt", permitting: operation) == .failure(.outsideRoots))
			#expect(checker.checkLiteral("Documents/a.txt", permitting: operation) == .failure(.invalidPath))
		}
		let policyDirectory: String = fixture.home + "/Library/Application Support/Bellhop/file-access-policy.json"
		#expect(checker.permits(.overwrite, at: policyDirectory) == .failure(.credentialStore))
		let disabled: FileAccessChecker = .init(
			policy: .init(enabled: false, roots: [.init(path: fixture.root, listable: true, writes: everything)], denies: []),
			homeDirectory: fixture.home
		)
		#expect(disabled.permits(.create, at: fixture.root + "/a.txt") == .failure(.disabled))
		let malformed: FileAccessChecker = .init(
			policy: .init(enabled: true, roots: [.init(path: "relative", listable: true, writes: everything)], denies: []),
			homeDirectory: fixture.home
		)
		#expect(malformed.permits(.create, at: fixture.root + "/a.txt") == .failure(.policyUnavailable))
	}

	@Test("permanentDelete 原樣交給判定器，不改變 delete 是否被准")
	func permanentDeleteDoesNotGrantDelete() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.writePolicy(
			.init(enabled: true, roots: [.init(path: fixture.root, listable: true)], denies: [], permanentDelete: true)
		)
		let checker: FileAccessChecker = try fixture.checker()
		#expect(checker.permanentDelete == true)
		#expect(checker.checkLiteral(fixture.root + "/a.txt", permitting: .delete) == .failure(.notWritable))
	}
}
