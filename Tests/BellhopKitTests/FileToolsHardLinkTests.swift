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

private final class FileToolsHardLinkTests {

	/// 缺省：連結數大於 1 的檔拒讀（`unsupportedFileType`），另一條路徑在 root 內或外都一樣；單一連結的檔照常。
	@Test
	private func `hard linked files are refused by default`() throws {
		let fixture: FileAccessFixture = try .init()
		let single: String = try fixture.write(fixture.root + "/single.txt", "single\n")
		let outsideLinked: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		let insideLinked: String = try makeLinkedFile(fixture, "b.txt", other: fixture.root + "/b2.txt")
		try Data(#"{"enabled": true, "roots": [{"path": "\#(fixture.root)"}]}"#.utf8).write(to: fixture.policyURL)
		let recorder: AuditRecorder = .init()
		expectDenied(fixture.call("file_read", outsideLinked, recorder: recorder), .unsupportedFileType)
		expectDenied(fixture.call("file_read", insideLinked, recorder: recorder), .unsupportedFileType)
		#expect(recorder.records.map(\.reason) == [.unsupportedFileType, .unsupportedFileType])
		let read: [String: Any] = try expectAllowed(fixture.call("file_read", single))
		#expect(read["content"] as? String == "single")
	}

	/// `hardLinksReadable` 為 `true`：連結數大於 1 的檔讀得到；單一連結的檔照常。
	@Test
	private func `hard linked files are readable when allowed`() throws {
		let fixture: FileAccessFixture = try .init()
		let single: String = try fixture.write(fixture.root + "/single.txt", "single\n")
		let linked: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		try Data(#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "hardLinksReadable": true}]}"#.utf8)
			.write(to: fixture.policyURL)
		let read: [String: Any] = try expectAllowed(fixture.call("file_read", linked))
		#expect(read["content"] as? String == "linked")
		try expectAllowed(fixture.call("file_read", single))
	}

	/// 另一條連結移除後恢復為單一連結：缺省政策下讀得到。
	@Test
	private func `file is readable again once the other link is gone`() throws {
		let fixture: FileAccessFixture = try .init()
		let linked: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		try fixture.writeDefaultPolicy()
		expectDenied(fixture.call("file_read", linked), .unsupportedFileType)
		#expect(unlink(fixture.outside + "/a.txt") == 0)
		try expectAllowed(fixture.call("file_read", linked))
	}

	/// 各 root 各自決定；重疊時任一個沒開即拒讀。
	@Test
	private func `each root decides and overlap is strict`() throws {
		let fixture: FileAccessFixture = try .init()
		let shared: String = fixture.base + "/shared"
		let inRoot: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		let inShared: String = try fixture.write(shared + "/b.txt", "linked\n")
		#expect(Darwin.link(inShared, fixture.outside + "/b.txt") == 0)
		let inInner: String = try fixture.write(fixture.root + "/inner/c.txt", "linked\n")
		#expect(Darwin.link(inInner, fixture.outside + "/c.txt") == 0)
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: fixture.root, listable: true),
					.init(path: fixture.root + "/inner", listable: true, hardLinksReadable: true),
					.init(path: shared, listable: true, hardLinksReadable: true)
				],
				denies: []
			)
		)
		expectDenied(fixture.call("file_read", inRoot), .unsupportedFileType)
		expectDenied(fixture.call("file_read", inInner), .unsupportedFileType)
		try expectAllowed(fixture.call("file_read", inShared))
	}

	/// `file_stat` 與 `file_list` 不回傳內容：連結數大於 1 的檔照常查得到、列得出。
	@Test
	private func `metadata tools are unaffected`() throws {
		let fixture: FileAccessFixture = try .init()
		let linked: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		try fixture.writeDefaultPolicy()
		let stat: [String: Any] = try expectAllowed(fixture.call("file_stat", linked))
		#expect(stat["type"] as? String == "file")
		let list: [String: Any] = try expectAllowed(fixture.call("file_list", fixture.root))
		let entries: [[String: Any]] = try #require(list["entries"] as? [[String: Any]])
		#expect(entries.compactMap { $0["name"] as? String } == ["a.txt"])
	}

	/// `hardLinksReadable` 不放寬附加：連結數大於 1 的檔仍拒（`unsupportedFileType`）、內容不變。
	@Test
	private func `append still refuses hard linked files`() throws {
		let fixture: FileAccessFixture = try .init()
		let linked: String = try makeLinkedFile(fixture, "a.txt", other: fixture.outside + "/a.txt")
		let root: FileAccessPolicyRoot = .init(
			path: fixture.root,
			listable: true,
			writes: [.append],
			hardLinksReadable: true
		)
		try fixture.writePolicy(.init(enabled: true, roots: [root], denies: []))
		let arguments: [String: Value] = ["operation": .string("append"), "content": .string("x")]
		expectDenied(fixture.call("file_write", linked, extra: arguments), .unsupportedFileType)
		#expect(try String(contentsOfFile: linked, encoding: .utf8) == "linked\n")
	}

	/// `hardLinksReadable` 型別不對、鍵名拼錯或寫在頂層：整份政策不合法、原因碼 `policyUnavailable`。
	@Test
	private func `malformed option makes the policy unavailable`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let bodies: [String] = [
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "hardLinksReadable": "yes"}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "hardLinksReadable": 1}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)", "hardlinksReadable": true}]}"#,
			#"{"enabled": true, "roots": [{"path": "\#(fixture.root)"}], "hardLinksReadable": true}"#
		]
		for body in bodies {
			try Data(body.utf8).write(to: fixture.policyURL)
			#expect(FileAccessPolicy.load(from: fixture.policyURL) == nil, "\(body)")
			expectDenied(fixture.call("file_read", file), .policyUnavailable)
		}
	}
}

// MARK: - 測試輔助

/// 在預設 root 下建一個檔（內容 `linked`），並在 `other` 建一條指向同一個檔的硬連結；回傳 root 下的路徑。
private func makeLinkedFile(_ fixture: FileAccessFixture, _ name: String, other: String) throws -> String {
	let file: String = try fixture.write(fixture.root + "/" + name, "linked\n")
	#expect(Darwin.link(file, other) == 0)
	return file
}
