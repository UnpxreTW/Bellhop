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

private final class FileToolsNotDownloadedTests {

	/// 唯讀工具執行期間不觸發下載（允許與拒絕都是），結束後還原成呼叫前的設定。
	@Test(arguments: [IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT, IOPOL_MATERIALIZE_DATALESS_FILES_ON])
	private func `read only tools never trigger a download`(before: Int32) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let original: Int32 = threadPolicy()
		defer { setThreadPolicy(original) }
		setThreadPolicy(before)
		let recorder: PolicyRecorder = .init()
		let environment: FileToolsEnvironment = fixture.environment(audit: { _ in recorder.record(threadPolicy()) })
		for (name, path) in [("file_stat", file), ("file_list", fixture.root), ("file_read", file)] {
			try expectAllowed(FileTools.handle(name: name, arguments: ["path": .string(path)], environment: environment))
			#expect(threadPolicy() == before)
		}
		let outside: [String: Value] = ["path": .string(fixture.outside)]
		expectDenied(FileTools.handle(name: "file_read", arguments: outside, environment: environment), .outsideRoots)
		#expect(threadPolicy() == before)
		#expect(recorder.policies == .init(repeating: IOPOL_MATERIALIZE_DATALESS_FILES_OFF, count: 4))
	}

	/// 內容不在本機的檔：拒讀（`notDownloaded`），拒絕帶真實路徑；同一個檔在本機時讀得到。
	@Test
	private func `file without local contents is refused`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let checker: FileAccessChecker = try fixture.checker()
		let missing: FileAccessOpenedItem = try openedItem(file, checker: checker, isDownloaded: false)
		let present: FileAccessOpenedItem = try openedItem(file, checker: checker, isDownloaded: true)
		let refused: FileAccessDenial? = denial(FileTools.readText(of: missing, arguments: nil, checker: checker))
		#expect(refused == .init(.notDownloaded, realPath: file))
		#expect(denial(FileTools.readText(of: present, arguments: nil, checker: checker)) == nil)
	}

	/// 超過讀取上限的檔，內容不在本機也先回 `tooLarge`：下載回來仍讀不了。
	@Test
	private func `size limit is reported before missing contents`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/big.txt", "")
		#expect(truncate(file, 10 * 1024 * 1024 + 1) == 0)
		try fixture.writeDefaultPolicy()
		let checker: FileAccessChecker = try fixture.checker()
		let item: FileAccessOpenedItem = try openedItem(file, checker: checker, isDownloaded: false)
		#expect(denial(FileTools.readText(of: item, arguments: nil, checker: checker)) == .init(.tooLarge, realPath: file))
	}

	/// 內容不在本機的目錄：拒列（`notDownloaded`），不回空清單；不可列的 root 仍先回 `notListable`。
	@Test
	private func `directory without local contents is refused`() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.write(fixture.root + "/a.txt")
		for (listable, reason) in [(true, FileAccessReason.notDownloaded), (false, .notListable)] {
			try fixture.writeDefaultPolicy(listable: listable)
			let checker: FileAccessChecker = try fixture.checker()
			let item: FileAccessOpenedItem = try openedItem(fixture.root, checker: checker, isDownloaded: false)
			#expect(denial(FileTools.listDirectory(of: item, checker: checker)) == .init(reason, realPath: fixture.root))
		}
	}

	/// 目錄清單開不起來：回 `ioError`，不當成空目錄。用只有搜尋權的 fd 造成失敗。
	@Test
	private func `unreadable listing is not an empty directory`() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let checker: FileAccessChecker = try fixture.checker()
		let item: FileAccessOpenedItem = try openedItem(fixture.root, checker: checker, isDownloaded: true, flags: O_SEARCH)
		#expect(denial(FileTools.listDirectory(of: item, checker: checker)) == .init(.ioError, realPath: fixture.root))
	}

	/// 列到一半失敗：照錯誤碼拒絕，不把已讀到的部分當成完整清單；同一個目錄讀得完時不拒絕。
	@Test(arguments: [(EIO, FileAccessReason.ioError), (EDEADLK, .notDownloaded)])
	private func `listing that fails midway is refused`(code: Int32, reason: FileAccessReason) throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.write(fixture.root + "/a.txt")
		try fixture.write(fixture.root + "/b.txt")
		try fixture.writeDefaultPolicy()
		let checker: FileAccessChecker = try fixture.checker()
		let item: FileAccessOpenedItem = try openedItem(fixture.root, checker: checker, isDownloaded: true)
		var remaining: Int = 3
		let interrupted: Result<FileTools.Grant, FileAccessDenial> = FileTools.listDirectory(
			of: item,
			checker: checker,
			readEntry: { stream in
				guard remaining > 0 else {
					errno = code
					return nil
				}
				remaining -= 1
				return readdir(stream)
			}
		)
		#expect(remaining == 0)
		#expect(denial(interrupted) == .init(reason, realPath: fixture.root))
		let complete: FileAccessOpenedItem = try openedItem(fixture.root, checker: checker, isDownloaded: true)
		#expect(denial(FileTools.listDirectory(of: complete, checker: checker)) == nil)
	}

	/// 政策的 `denies` 或 root 有一條因目錄未下載而解析不了：整份政策不採用（`policyUnavailable`），不是略過那一條。
	@Test(arguments: ["/cloud/denied", "/cloud/root"])
	private func `unresolvable policy path refuses every call`(blocked: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		let policy: FileAccessPolicy = .init(
			enabled: true,
			roots: [.init(path: fixture.root, listable: true), .init(path: "~/cloud/root", listable: false)],
			denies: ["~/cloud/denied"]
		)
		let resolvable: FileAccessChecker = .init(policy: policy, homeDirectory: fixture.home, isBlocked: { _ in false })
		#expect(resolvable.checkLiteral(file) == .success(file))
		let checker: FileAccessChecker = .init(
			policy: policy,
			homeDirectory: fixture.home,
			isBlocked: { $0 == fixture.home + blocked }
		)
		#expect(checker.checkLiteral(file) == .failure(.policyUnavailable))
	}

	/// 路徑不存在不算因目錄未下載而解析不了：政策裡不存在的路徑照舊略過。
	@Test
	private func `missing path does not block resolution`() throws {
		let fixture: FileAccessFixture = try .init()
		#expect(!FileAccessDownloading.blocksResolution(of: fixture.root + "/nothing/here"))
		#expect(!FileAccessDownloading.blocksResolution(of: fixture.root))
	}

	/// 只有因為不准下載而失敗的系統呼叫（`EDEADLK`）回 `notDownloaded`，其餘維持 `ioError`。
	@Test
	private func `only refused downloads map to not downloaded`() {
		#expect(FileAccessDownloading.reason(forErrorCode: EDEADLK) == .notDownloaded)
		for code in [ENOENT, EACCES, EIO, ETIMEDOUT, 0] {
			#expect(FileAccessDownloading.reason(forErrorCode: code) == .ioError)
		}
	}
}

// MARK: - 測試輔助

/// 依序記下稽核寫入當下的下載設定。
private final class PolicyRecorder: @unchecked Sendable {

	/// 目前收到的設定值。
	fileprivate var policies: [Int32] {
		lock.withLock { stored }
	}

	/// 收下一個設定值。
	fileprivate func record(_ policy: Int32) {
		lock.withLock { stored.append(policy) }
	}

	/// 保護 ``stored`` 的鎖（`@unchecked Sendable` 的依據）。
	private let lock: NSLock = .init()

	/// 已收到的設定值。
	private var stored: [Int32] = []
}

/// 目前執行緒的下載設定。
private func threadPolicy() -> Int32 {
	getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
}

/// 改目前執行緒的下載設定。
private func setThreadPolicy(_ policy: Int32) {
	#expect(setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy) == 0)
}

/// 開啟一個真的項目，但以指定的「內容是否在本機」建立；一般程式無法把檔案設成未下載，所以改 `stat` 的旗標。
private func openedItem(
	_ path: String,
	checker: FileAccessChecker,
	isDownloaded: Bool,
	flags: Int32 = O_RDONLY
) throws -> FileAccessOpenedItem {
	let descriptor: Int32 = Darwin.open(path, flags)
	var status: stat = .init()
	#expect(fstat(descriptor, &status) == 0)
	if !isDownloaded { status.st_flags |= UInt32(SF_DATALESS) }
	let root: FileAccessResolvedRoot = try #require(checker.roots.first)
	return .init(descriptor: descriptor, realPath: path, descriptorPath: path, root: root, status: status)
}

/// 取出拒絕；允許時為 nil。
private func denial(_ result: Result<FileTools.Grant, FileAccessDenial>) -> FileAccessDenial? {
	guard case let .failure(denial) = result else { return nil }
	return denial
}
