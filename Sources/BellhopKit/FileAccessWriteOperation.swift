//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - FileAccessWriteOperation

/// 政策可逐 root 授權的寫入操作；raw value 即政策檔 `roots[].writes` 陣列裡的字串。
///
/// 每種操作分開授權，沒列在某個 root 的 `writes` 裡就不准——新建與覆寫刻意分開，
/// 讓「只能放新檔、不能蓋掉既有檔」的位置寫得出來。政策檔出現此處以外的字串時整份政策不合法
/// （``FileAccessReason/policyUnavailable``），拼錯的操作名不會被靜默略過。
internal enum FileAccessWriteOperation: String, Codable, Sendable, CaseIterable {

	/// 在不存在的路徑建立新檔。
	case create

	/// 以新內容取代既有檔。
	case overwrite

	/// 在既有檔尾端附加內容。
	case append

	/// 刪除既有項目。
	case delete

	/// 把項目搬到另一個路徑；來源端與目的端各自另需的操作見 `docs/file-access-policy.md`。
	case move
}
