//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - + 寫入授權

/// 寫入操作的授權判定：在讀取側的三項檢查（內建硬拒、`denies`、root）之上，再要求所屬 root
/// 的 `writes` 列出該操作。
///
/// 只判「准不准」，不碰檔案系統。寫入工具要對實際開啟的對象（或其父目錄）的真實路徑
/// 再判一次，與讀取側的開啟階段同一套做法。
extension FileAccessChecker {

	// MARK: Internal

	/// 字面階段的寫入判定：輸入檢查、字面正規化，再做 ``permits(_:at:)``。
	///
	/// 與讀取側的 ``checkLiteral(_:)`` 一樣不碰檔案系統，所以對尚不存在的路徑（新建的目標）也判得出。
	///
	/// - Parameters:
	///   - requested: client 送來的原始路徑。
	///   - operation: 要做的寫入操作。
	/// - Returns: 通過時為字面正規化後的路徑；不過時為原因碼。
	internal func checkLiteral(
		_ requested: String,
		permitting operation: FileAccessWriteOperation
	) -> Result<String, FileAccessReason> {
		checkLiteral(requested).flatMap { normalized -> Result<String, FileAccessReason> in
			permits(operation, at: normalized).map { _ in normalized }
		}
	}

	/// 對一條已正規化的路徑判定某個寫入操作。
	///
	/// 政策不合法或總開關關閉時先拒；再做 ``check(_:)`` 的三項檢查（原因碼照讀取側），再要求路徑所在的**每一個** root 都列出該操作——
	/// 重疊的 root 之間取較嚴的一側，與 `listable` 的重疊規則同一方向（任一個 root 不可列，該處即不可列）。
	///
	/// - Parameters:
	///   - operation: 要做的寫入操作。
	///   - path: 已字面正規化的路徑（字面形或 fd 的真實路徑）。
	/// - Returns: 通過時為 ``check(_:)`` 命中的 root；不過時為原因碼，`writes` 沒列出時為
	///   ``FileAccessReason/notWritable``。
	///
	/// - Important: 只判路徑本身與其祖先，不判其下的內容。對目錄做刪除或搬移會牽動其下的被拒位置與
	///   較嚴的 root；目標是政策檔所在目錄的上層時也會牽動政策檔。呼叫端須另行逐項判定或拒絕。重疊比較只納入有效（存在）的 root。
	internal func permits(
		_ operation: FileAccessWriteOperation,
		at path: String
	) -> Result<FileAccessResolvedRoot, FileAccessReason> {
		// 寫入判定可能不經字面階段直接被呼叫（例如對父目錄的真實路徑），政策狀態在這裡再擋一次。
		guard wellFormed else { return .failure(.policyUnavailable) }
		guard enabled else { return .failure(.disabled) }
		return check(path).flatMap { matched -> Result<FileAccessResolvedRoot, FileAccessReason> in
			let everyRootAllows: Bool = matchingRoots(of: path).allSatisfy { $0.writes.contains(operation) }
			return everyRootAllows ? .success(matched) : .failure(.notWritable)
		}
	}
}
