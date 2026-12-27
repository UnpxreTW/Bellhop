//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - FileAccessDownloading

/// 內容不在本機的檔（iCloud 雲碟只留下檔名與屬性的檔）的處理：不觸發下載、判斷是否在本機、對應原因碼。
///
/// 讀這種檔時系統會先下載內容，`read(2)` 要等下載結束才返回，可能停很久；目錄的內容不在本機時，
/// 開啟其下的項目也一樣。唯讀工具因此先關掉下載；要用到這些內容時以
/// ``FileAccessReason/notDownloaded`` 拒絕，不代為下載。
internal enum FileAccessDownloading {

	// MARK: Internal

	/// 在目前執行緒不觸發下載的情況下執行 `body`，結束後還原原本的設定。
	///
	/// 關掉之後，需要下載才能完成的系統呼叫立刻以 `EDEADLK` 失敗。
	///
	/// - Important: 設定只及目前執行緒，`body` 因此必須是同步的。不設在整個程序：子程序會繼承，影響其他工具
	///   執行的外部程式。
	/// - Returns: `body` 的結果；設定讀不到或改不了時不執行 `body`、回 nil。
	internal static func disabled<Output>(_ body: () -> Output) -> Output? {
		let previous: Int32 = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
		guard
			previous >= 0,
			apply(IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
		else { return nil }
		defer { _ = apply(previous) }
		return body()
	}

	/// `stat` 結果所指的項目，內容是否在本機。
	internal static func isDownloaded(_ status: stat) -> Bool {
		status.st_flags & UInt32(SF_DATALESS) == 0
	}

	/// 一條路徑是否因為途中有未下載的目錄而解析不了；路徑不存在或沒有權限都不算。
	///
	/// - Important: 目前執行緒不准觸發下載時才可能是 `true`；准許時系統會去下載，不會回報失敗。
	internal static func blocksResolution(of path: String) -> Bool {
		var status: stat = .init()
		return stat(path, &status) != 0 && errno == EDEADLK
	}

	/// 系統呼叫失敗時的原因碼：因為不准下載而失敗的是 ``FileAccessReason/notDownloaded``，其餘是
	/// ``FileAccessReason/ioError``。
	///
	/// - Parameter code: 失敗當下的 `errno`。
	internal static func reason(forErrorCode code: Int32) -> FileAccessReason {
		code == EDEADLK ? .notDownloaded : .ioError
	}

	// MARK: Private

	/// 改目前執行緒的下載設定；回傳是否成功。
	private static func apply(_ policy: Int32) -> Bool {
		setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy) == 0
	}
}
