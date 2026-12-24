//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - FileAccessWritePlan

/// 通過判定、尚未執行的一次寫入：持有目標路徑上已存在的最深一層目錄的 fd，釋放時關閉。
///
/// 判定與執行分成兩步，中間先寫稽核紀錄——紀錄寫不進去時丟掉這個物件即可，檔案系統一點都沒動。
/// 執行時只以這個 fd 為起點用 `mkdirat`／`openat`／`renameatx_np`／`unlinkat`，不再以路徑重新解析；
/// 移到垃圾桶是例外（系統只提供以路徑操作的介面），見 ``FileTools/executeDelete(_:permanent:checker:trash:)``。
internal final class FileAccessWritePlan {

	// MARK: Lifecycle

	/// 接手判定階段開啟的目錄 fd 與判定結果；之後由本物件負責關閉。
	///
	/// - Parameters:
	///   - directory: 已存在的最深一層目錄的 fd。
	///   - directoryPath: 該 fd 的真實路徑（`F_GETPATH`）。
	///   - missingDirectories: 該目錄之下還不存在、執行時要依序建立的目錄名。
	///   - name: 目標的檔名；目標已存在時是它在目錄裡的實際名稱。
	///   - operation: 寫入操作（`create`、`overwrite`、`append`、`delete` 之一）。
	internal init(
		directory: Int32,
		directoryPath: String,
		missingDirectories: [String],
		name: String,
		operation: FileAccessWriteOperation
	) {
		self.directory = directory
		self.directoryPath = directoryPath
		self.missingDirectories = missingDirectories
		self.name = name
		self.operation = operation
		self.realPath = FileAccessPath.lexicallyNormalized(
			([directoryPath] + missingDirectories + [name]).joined(separator: "/")
		)
	}

	deinit {
		close(directory)
	}

	// MARK: Internal

	/// 已存在的最深一層目錄的 fd。
	internal let directory: Int32

	/// ``directory`` 的真實路徑。
	internal let directoryPath: String

	/// 執行時要在 ``directory`` 之下依序建立的目錄名；只有 `create` 會非空。
	internal let missingDirectories: [String]

	/// 目標的檔名；目標已存在時是它在目錄裡的實際名稱。
	internal let name: String

	/// 寫入操作。
	internal let operation: FileAccessWriteOperation

	/// 目標的真實路徑：``directoryPath`` 接上要建立的目錄與檔名，寫進稽核紀錄。
	internal let realPath: String
}
