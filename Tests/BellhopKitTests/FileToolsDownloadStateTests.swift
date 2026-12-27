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
@testable import BellhopKit
import Testing

private final class FileToolsDownloadStateTests {

	/// `file_stat` 回報三種狀態；系統記著錯誤時附上錯誤，沒有時不輸出該欄。
	@Test(
		arguments: [
			(FileDownloadService.Progress(isDownloading: true, failure: nil), "downloading"),
			(.init(isDownloading: true, failure: "TestDomain 7"), "downloading"),
			(.init(isDownloading: false, failure: nil), "notDownloaded"),
			(.init(isDownloading: false, failure: "TestDomain 7"), "notDownloaded")
		]
	)
	private func `stat reports the download state`(progress: FileDownloadService.Progress, expected: String) throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let queries: QueryRecorder = .init()
		let output: [String: Any] = try expectAllowed(
			callStat(file, in: fixture, isDownloaded: false, progress: progress, queries: queries)
		)
		#expect(output["download_state"] as? String == expected)
		#expect(output["download_error"] as? String == progress.failure)
		#expect(queries.paths == [fixture.realBase + "/home/Documents/a.txt"])
	}

	/// 內容在本機：回 `downloaded`，不向系統查詢，也不附系統記著的舊錯誤。
	@Test
	private func `local item is not queried`() throws {
		let fixture: FileAccessFixture = try .init()
		try fixture.writeDefaultPolicy()
		let stale: FileDownloadService.Progress = .init(isDownloading: true, failure: "TestDomain 7")
		let queries: QueryRecorder = .init()
		let output: [String: Any] = try expectAllowed(
			callStat(fixture.root, in: fixture, isDownloaded: true, progress: stale, queries: queries)
		)
		#expect(output["download_state"] as? String == "downloaded")
		#expect(output["download_error"] == nil)
		#expect(queries.paths.isEmpty)
	}

	/// 用系統的實作查一般的檔：內容在本機。
	@Test
	private func `ordinary file is downloaded`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let output: [String: Any] = try expectAllowed(fixture.call("file_stat", file))
		#expect(output["download_state"] as? String == "downloaded")
	}

	/// 查詢下載狀態期間不讓系統觸發下載。
	@Test
	private func `query never triggers a download`() throws {
		let fixture: FileAccessFixture = try .init()
		let file: String = try fixture.write(fixture.root + "/a.txt")
		try fixture.writeDefaultPolicy()
		let queries: QueryRecorder = .init()
		let idle: FileDownloadService.Progress = .init(isDownloading: false, failure: nil)
		try expectAllowed(callStat(file, in: fixture, isDownloaded: false, progress: idle, queries: queries))
		#expect(queries.policies == [IOPOL_MATERIALIZE_DATALESS_FILES_OFF])
	}

	/// 錯誤只留網域與代碼，不帶說明文字裡的路徑。
	@Test
	private func `error summary has no path`() {
		let error: NSError = .init(domain: "TestDomain", code: 7, userInfo: [NSLocalizedDescriptionKey: "/private/a.txt"])
		#expect(FileDownloadService.summary(of: error) == "TestDomain 7")
	}

	/// `notDownloaded` 的訊息寫明要先下載；其他原因碼不帶這句。
	@Test
	private func `missing contents explain the next step`() {
		let missing: CallTool.Result = FileTools.denialResult(name: "file_read", requested: "/a", reason: .notDownloaded)
		expectDenied(missing, .notDownloaded)
		#expect(resultText(missing)?.contains("in Finder first") == true)
		let other: CallTool.Result = FileTools.denialResult(name: "file_read", requested: "/a", reason: .ioError)
		#expect(resultText(other)?.contains("Finder") == false)
	}
}

// MARK: - 測試輔助

/// 記下每次查詢的路徑，與查詢當下執行緒的下載設定。
private final class QueryRecorder: @unchecked Sendable {

	// MARK: Internal

	/// 查詢過的路徑。
	internal var paths: [String] {
		lock.withLock { stored.map(\.path) }
	}

	/// 查詢當下的下載設定。
	internal var policies: [Int32] {
		lock.withLock { stored.map(\.policy) }
	}

	/// 記下一次查詢。
	internal func record(_ path: String) {
		let policy: Int32 = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
		lock.withLock { stored.append((path, policy)) }
	}

	// MARK: Private

	/// 保護 ``stored`` 的鎖（`@unchecked Sendable` 的依據）。
	private let lock: NSLock = .init()

	/// 已記下的查詢。
	private var stored: [(path: String, policy: Int32)] = []
}

/// 以指定的下載情況呼叫 `file_stat`；測試造不出未下載的檔，所以替換判斷與查詢。
private func callStat(
	_ path: String,
	in fixture: FileAccessFixture,
	isDownloaded: Bool,
	progress: FileDownloadService.Progress,
	queries: QueryRecorder
) -> CallTool.Result {
	let environment: FileToolsEnvironment = .init(
		policyURL: fixture.policyURL,
		homeDirectory: fixture.home,
		audit: { _ in },
		trash: { _ in },
		downloads: .init(
			isDownloaded: { _ in isDownloaded },
			progress: { itemURL in
				queries.record(itemURL.path)
				return progress
			}
		),
		now: { Date(timeIntervalSince1970: 1_800_000_000) }
	)
	return FileTools.handle(name: "file_stat", arguments: ["path": .string(path)], environment: environment)
}
