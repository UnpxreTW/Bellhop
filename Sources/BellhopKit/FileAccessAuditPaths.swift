//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - FileAccessAuditPaths

/// 一筆寫入工具的稽核紀錄涉及的路徑；目的端兩欄只有搬移會有。
internal struct FileAccessAuditPaths: Equatable, Sendable {

	/// client 送來的原始路徑。
	internal let requested: String

	/// 判定階段取得的真實路徑；取得之前就被拒時為 nil。
	internal let real: String?

	/// client 送來的目的路徑。
	internal var requestedDestination: String?

	/// 目的端的真實路徑；還沒判到目的端、或取得之前就被拒時為 nil。
	internal var realDestination: String?
}
