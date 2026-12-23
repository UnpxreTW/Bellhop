//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - FileAccessMoveDenial

/// 一次被拒的搬移：原因碼、是哪一端被拒，加上拒絕當下兩端已取得的真實路徑。
internal struct FileAccessMoveDenial: Error, Equatable, Sendable {

	/// 拒絕原因。
	internal let reason: FileAccessReason

	/// 是否由目的端造成；來源端先判，所以來源端被拒時目的端還沒判過。
	internal let atDestination: Bool

	/// 來源的真實路徑；取得之前就被拒時為 nil。
	internal let realPath: String?

	/// 目的地的真實路徑；還沒判到、或取得之前就被拒時為 nil。
	internal let realDestination: String?
}
