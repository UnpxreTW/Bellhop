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

/// 政策裡的 root 解析成真實路徑：何時有效、用哪個名稱比對。
struct FileAccessRootResolutionTests {

	@Test("還不存在的 root 不參與判定：新建與搬移建出它的位置時照樣完成，不留空目錄")
	func absentRootStaysInactiveWithinCall() throws {
		let fixture: FileAccessFixture = try .init()
		let root: String = fixture.root
		let source: String = try fixture.write(root + "/source.txt", "moved")
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: root, listable: true, writes: FileAccessWriteOperation.allCases),
					.init(path: root + "/first", listable: false),
					.init(path: root + "/second", listable: false)
				],
				denies: []
			)
		)
		try expectAllowed(fixture.call("file_write", root + "/first/a.txt", extra: ["operation": "create", "content": "new"]))
		try expectAllowed(move(fixture, source, root + "/second/a.txt"))
		#expect(try text(root + "/first/a.txt") == "new")
		#expect(try text(root + "/second/a.txt") == "moved")
	}

	@Test("檔案 root 開不了：仍以它的實際名稱比對（notWritable）", .enabled(if: volumeIgnoresCase))
	func unreadableRootWrittenDifferentlyStillApplies() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/NOTES.md", "old")
		let written: String = "/System/Volumes/Data" + fixture.realBase + "/home/Documents/notes.md"
		try #require(FileManager.default.fileExists(atPath: written))
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: fixture.root, listable: true, writes: FileAccessWriteOperation.allCases),
					.init(path: written, listable: false)
				],
				denies: []
			)
		)
		try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
		expectDenied(fixture.call("file_write", file, extra: ["operation": "overwrite", "content": "new"]), .notWritable)
		try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
		#expect(try text(file) == "old")
	}

	@Test("檔案 root 有硬連結：以政策寫的那個名稱解析")
	func linkedFileRootKeepsItsOwnName() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/NOTES.md", "old")
		let link: String = fixture.root + "/other.md"
		try FileManager.default.linkItem(atPath: file, toPath: link)
		let worker: Thread = .init {
			while !Thread.current.isCancelled { _ = access(link, F_OK) }
		}
		worker.start()
		defer { worker.cancel() }
		let expected: String = fixture.realBase + "/home/Documents/NOTES.md"
		let written: String = "/System/Volumes/Data" + expected
		let path: String = FileManager.default.fileExists(atPath: written) ? written : file
		for _ in 0 ..< 2000 {
			let forms: [String] = FileAccessPath.forms(of: path)
			try #require(forms.contains(expected))
			try #require(!forms.contains { $0.hasSuffix("/other.md") })
		}
	}
}
