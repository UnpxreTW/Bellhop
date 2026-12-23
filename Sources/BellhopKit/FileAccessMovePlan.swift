//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - FileAccessMovePlan

/// 通過判定、尚未執行的一次搬移：兩端各一份 ``FileAccessWritePlan``，加上判定當下來源檔的 `stat`。
internal struct FileAccessMovePlan {

	/// 來源端；操作為 `delete`。
	internal let source: FileAccessWritePlan

	/// 目的端；操作為 `create`（目的地沒有同名項目）或 `overwrite`（取代既有的一般檔）。
	internal let destination: FileAccessWritePlan

	/// 判定當下來源檔的 `stat`，執行時用來確認搬到的是同一個檔。
	internal let original: stat

	/// 某個項目是不是判定時的那個來源檔：同一個 inode、仍是一般檔、連結數仍為 1。
	internal func isOriginal(_ status: stat) -> Bool {
		status.st_dev == original.st_dev
			&& status.st_ino == original.st_ino
			&& FileAccessItemKind(mode: status.st_mode) == .file
			&& status.st_nlink == 1
	}
}
