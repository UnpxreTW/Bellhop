//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation

// MARK: - + 輸出形

/// 檔案工具回給 client 的 JSON 形（編碼時屬性名轉 snake_case，時間為 ISO 8601）。
extension FileTools {

	/// `file_stat` 的輸出。
	internal struct StatOutput: Encodable {

		/// `file` 或 `directory`。
		internal let type: FileAccessItemKind

		/// 位元組數。
		internal let size: Int64

		/// 最後修改時間。
		internal let modified: Date

		/// 請求路徑自己的實際名稱（完整路徑）。
		internal let realPath: String

		/// 內容在不在本機；目錄指它的項目清單，不含裡面各檔的內容。
		internal let downloadState: FileDownloadState

		/// 內容不在本機時，系統記著的下載錯誤（錯誤網域與代碼）；可能是更早一次留下的。沒有時不輸出這一欄。
		internal let downloadError: String?
	}

	/// `file_list` 的一個項目。
	internal struct ListEntry: Encodable, Equatable {

		/// 項目名稱（單層、不含路徑）。
		internal let name: String

		/// 型別；symlink 不追蹤、以 `symlink` 回報。
		internal let type: FileAccessItemKind

		/// 位元組數；`fstatat` 失敗（例如列出後即被刪除）時為 nil。
		internal let size: Int64?

		/// 最後修改時間；`fstatat` 失敗時為 nil。
		internal let modified: Date?
	}

	/// `file_list` 的輸出。
	internal struct ListOutput: Encodable {

		/// 目錄的真實路徑。
		internal let path: String

		/// 依名稱排序後的前 ``FileTools/maximumListEntries`` 筆項目。
		internal let entries: [ListEntry]

		/// 項目總數超過上限、只回傳了前段。
		internal let truncated: Bool
	}

	/// `file_read` 的輸出。
	internal struct ReadOutput: Encodable, Equatable {

		/// 切出的文字（行間以 `\n` 相接、末行不帶換行）。
		internal let content: String

		/// 起始行（1 起算）。
		internal let offset: Int

		/// 本次回傳的行數。
		internal let lineCount: Int

		/// 檔案總行數。
		internal let totalLines: Int
	}

	/// `file_write` 的輸出。
	internal struct WriteOutput: Encodable {

		/// 目標的真實路徑。
		internal let realPath: String

		/// 做了哪一種寫入。
		internal let operation: FileAccessWriteOperation

		/// 本次寫入的位元組數（附加時不含既有內容）。
		internal let bytesWritten: Int
	}

	/// `file_delete` 的輸出。
	internal struct DeleteOutput: Encodable {

		/// 目標刪除前的真實路徑。
		internal let realPath: String

		/// `true`＝已真刪；`false`＝已移到垃圾桶。
		internal let permanent: Bool
	}

	/// `file_move` 的輸出。
	internal struct MoveOutput: Encodable {

		/// 來源搬移前的真實路徑。
		internal let realPath: String

		/// 目的地的真實路徑。
		internal let realDestination: String

		/// 是否取代了目的地既有的同名檔。
		internal let replaced: Bool
	}
}
