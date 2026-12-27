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

/// 有硬連結的檔：讀取以請求路徑的實際名稱與 fd 的真實路徑各判一次，兩個都准才讀。
///
/// 這組測試彼此依序執行。
@Suite(.serialized)
private final class FileToolsHardLinkNameTests {

	/// 內層 root 沒開 `hardLinksReadable`：其下的檔拒讀（`unsupportedFileType`）。
	@Test(arguments: InnerRoot.allCases, RequestForm.allCases)
	private func `inner root decides for its own file`(innerRoot: InnerRoot, form: RequestForm) async throws {
		if form == .otherCase, !volumeIgnoresCase { return }
		let scene: LinkedScene = try .init(innerRoot: innerRoot, innerReadable: false)
		for access in AccessKind.allCases {
			let recorder: AuditRecorder = .init()
			try await access.run(on: scene.sibling) {
				let result: CallTool.Result = scene.fixture.call("file_read", scene.path(form), recorder: recorder)
				expectDenied(result, .unsupportedFileType)
			}
			#expect(Set(recorder.records.map(\.reason)) == [.unsupportedFileType])
		}
	}

	/// `denies` 列了請求的那個名稱：讀取與查屬性都拒（`userDenied`）。
	@Test(arguments: ["file_read", "file_stat"])
	private func `denied name is refused for reading and metadata`(tool: String) async throws {
		let scene: LinkedScene = try .init(innerRoot: .file, innerReadable: true, deniesOwnName: true)
		for access in AccessKind.allCases {
			let recorder: AuditRecorder = .init()
			try await access.run(on: scene.sibling) {
				let result: CallTool.Result = scene.fixture.call(tool, scene.path(.symlinkFolder), recorder: recorder)
				expectDenied(result, .userDenied)
			}
			#expect(Set(recorder.records.map(\.realPath)) == [scene.realPath])
		}
	}

	/// 兩個名稱都准：讀得到，回傳與稽核紀錄的真實路徑是請求的那一個。
	@Test
	private func `allowed read reports the requested name`() async throws {
		let scene: LinkedScene = try .init(innerRoot: .file, innerReadable: true)
		for access in AccessKind.allCases {
			let recorder: AuditRecorder = .init()
			try await access.run(on: scene.sibling) {
				let read: [String: Any] = try expectAllowed(
					scene.fixture.call("file_read", scene.path(.direct), recorder: recorder)
				)
				#expect(read["content"] as? String == "linked")
				let stat: [String: Any] = try expectAllowed(
					scene.fixture.call("file_stat", scene.path(.direct), recorder: recorder)
				)
				#expect(stat["real_path"] as? String == scene.realPath)
			}
			#expect(Set(recorder.records.map(\.realPath)) == [scene.realPath])
		}
	}

	/// 讀取內容的判定看兩個名稱：任一個所在的 root 沒開就不准，拒絕帶的是沒通過的那個名稱。
	@Test
	private func `both names must allow reading`() throws {
		let scene: LinkedScene = try .init(innerRoot: .file, innerReadable: false)
		let checker: FileAccessChecker = try scene.fixture.checker()
		func denial(requested: String, reported: String) throws -> FileAccessDenial? {
			let descriptor: Int32 = Darwin.open(scene.sibling, O_RDONLY)
			var status: stat = .init()
			#expect(fstat(descriptor, &status) == 0)
			let root: FileAccessResolvedRoot = try #require(checker.roots.first)
			let item: FileAccessOpenedItem = .init(
				descriptor: descriptor,
				realPath: requested,
				descriptorPath: reported,
				root: root,
				status: status
			)
			return checker.readingDenial(of: item)
		}
		let refused: FileAccessDenial = .init(.unsupportedFileType, realPath: scene.realPath)
		#expect(try denial(requested: scene.sibling, reported: scene.sibling) == nil)
		#expect(try denial(requested: scene.realPath, reported: scene.sibling) == refused)
		#expect(try denial(requested: scene.sibling, reported: scene.realPath) == refused)
	}

	/// 請求路徑上已不是開啟的那個檔：判不出名稱。
	@Test
	private func `entry must be the opened file`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let other: String = try fixture.write(fixture.root + "/b.txt")
		var status: stat = .init()
		#expect(lstat(file, &status) == 0)
		#expect(FileAccessChecker.entryPath(of: file, matching: status) == fixture.realBase + "/home/Documents/a.txt")
		#expect(FileAccessChecker.entryPath(of: other, matching: status) == nil)
		#expect(FileAccessChecker.entryPath(of: fixture.root + "/absent.txt", matching: status) == nil)
	}

	/// 父目錄列不出來：連結數為 1 的檔照常讀，連結數大於 1 的判不出名稱、拒（`ioError`）。
	@Test
	private func `unlistable folder only serves single linked files`() throws {
		let fixture: FileAccessFixture = try .init()
		let folder: String = fixture.root + "/closed"
		let single: String = try fixture.write(folder + "/single.txt", "single\n")
		let linked: String = try fixture.write(folder + "/linked.txt", "linked\n")
		#expect(Darwin.link(linked, fixture.root + "/other.txt") == 0)
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [.init(path: fixture.root, listable: true, hardLinksReadable: true)],
				denies: []
			)
		)
		#expect(chmod(folder, 0o300) == 0)
		defer { chmod(folder, 0o700) }
		let read: [String: Any] = try expectAllowed(fixture.call("file_read", single))
		#expect(read["content"] as? String == "single")
		expectDenied(fixture.call("file_read", linked), .ioError)
	}
}

// MARK: - 測試輔助

/// 重複執行的次數。
private let repeats: Int = 20

/// 內層 root 在政策裡的寫法。
private enum InnerRoot: CaseIterable {

	case file

	case directory
}

/// 請求路徑的寫法，指的都是同一個名稱。
private enum RequestForm: CaseIterable {

	case direct

	case otherCase

	case symlinkFolder

	case symlinkFile
}

/// 測試執行時的背景存取種類。
private enum AccessKind: CaseIterable {

	case none

	case stat

	case open

	/// 帶著這一種背景存取重複執行 `body`。
	fileprivate func run(on path: String, _ body: () throws -> Void) async throws {
		guard self != .none else { return try body() }
		let worker: BackgroundAccess = .init(path: path, opens: self == .open)
		defer { worker.stop() }
		for _ in 0 ..< repeats {
			try body()
			await Task.yield()
		}
	}
}

/// 外層 root 開 `hardLinksReadable`，其下有一個檔（`own.txt`），它另有內層 root；`sibling` 是同一個檔的另一個名稱。
///
/// 內層 root 是檔案時兩個名稱在同一個目錄，是目錄時 `sibling` 在它之外。
private final class LinkedScene {

	// MARK: Lifecycle

	/// 建立檔案、連結與政策。
	fileprivate init(innerRoot: InnerRoot, innerReadable: Bool, deniesOwnName: Bool = false) throws {
		fixture = try .init()
		folder = fixture.root + "/inner"
		realPath = fixture.realBase + "/home/Documents/inner/own.txt"
		sibling = fixture.realBase + "/home/Documents" + (innerRoot == .file ? "/inner" : "") + "/sibling.txt"
		let file: String = try fixture.write(folder + "/own.txt", "linked\n")
		#expect(Darwin.link(file, sibling) == 0)
		try fixture.link(fixture.root + "/alias", to: folder)
		try fixture.link(fixture.root + "/alias.txt", to: file)
		try fixture.writePolicy(
			.init(
				enabled: true,
				roots: [
					.init(path: fixture.root, listable: true, hardLinksReadable: true),
					.init(path: innerRoot == .file ? file : folder, listable: true, hardLinksReadable: innerReadable)
				],
				denies: deniesOwnName ? [file] : []
			)
		)
	}

	// MARK: Fileprivate

	fileprivate let fixture: FileAccessFixture

	/// 內層目錄。
	fileprivate let folder: String

	/// `own.txt` 的真實路徑。
	fileprivate let realPath: String

	/// 同一個檔的另一個名稱，只在外層 root 之下。
	fileprivate let sibling: String

	/// 以指定的寫法請求 `own.txt`。
	fileprivate func path(_ form: RequestForm) -> String {
		switch form {
		case .direct: folder + "/own.txt"
		case .otherCase: folder + "/OWN.txt"
		case .symlinkFolder: fixture.root + "/alias/own.txt"
		case .symlinkFile: fixture.root + "/alias.txt"
		}
	}
}

/// 一種背景存取的執行與結束。
private final class BackgroundAccess: @unchecked Sendable {

	// MARK: Lifecycle

	/// 開始存取，等到第一次完成才返回。
	fileprivate init(path: String, opens: Bool) {
		let started: DispatchSemaphore = .init(value: 0)
		Thread.detachNewThread { [self] in
			var isFirst: Bool = true
			while !lock.withLock({ stopping }) {
				if opens {
					let descriptor: Int32 = Darwin.open(path, O_RDONLY)
					if descriptor >= 0 { close(descriptor) }
				} else {
					var status: stat = .init()
					_ = lstat(path, &status)
				}
				if isFirst { started.signal() }
				isFirst = false
			}
			finished.signal()
		}
		started.wait()
	}

	// MARK: Fileprivate

	/// 結束存取。
	fileprivate func stop() {
		lock.withLock { stopping = true }
		finished.wait()
	}

	// MARK: Private

	/// 保護 ``stopping`` 的鎖（`@unchecked Sendable` 的依據）。
	private let lock: NSLock = .init()

	private let finished: DispatchSemaphore = .init(value: 0)

	private var stopping: Bool = false
}
