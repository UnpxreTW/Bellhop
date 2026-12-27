//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - FileDownloadState

/// 一個項目的內容在不在本機；raw value 即工具輸出 JSON 的 `download_state` 欄。
///
/// 一般的本機項目也是 ``downloaded``。
internal enum FileDownloadState: String, Encodable, Sendable {

	/// 內容在本機。雲端是否有更新的版本不在判斷之內。
	case downloaded

	/// 系統正在下載。
	case downloading

	/// 內容不在本機，也沒有在下載；曾經開始又停下來的也是這個值。
	case notDownloaded
}
