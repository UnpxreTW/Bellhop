//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - + 搬移規劃

/// 搬移的判定階段：兩端各自照寫入規劃判定，再檢查兩端之間的關係，不改動檔案系統。
extension FileAccessChecker {

	// MARK: Internal

	/// 判定一次搬移，通過時回傳執行所需的 ``FileAccessMovePlan``。
	///
	/// 來源端要准 `delete` 與 `move`、是連結數為 1 的一般檔；目的端要准 `create` 與 `move`，已有同名
	/// 項目時另要准 `overwrite`、且該項目是一般檔。兩端必須在同一個磁碟卷，也不能是同一個檔。
	///
	/// - Parameters:
	///   - source: client 送來的來源路徑。
	///   - destination: client 送來的目的路徑（含檔名，不是目的資料夾）。
	///
	/// - Note: 連結數大於 1 的檔不搬：它可能另有一條在 root 之外的路徑，搬進 `hardLinksReadable` 為
	///   `true` 的 root 就讀得到那個位置的內容。
	internal func planMove(
		from source: String,
		to destination: String
	) -> Result<FileAccessMovePlan, FileAccessMoveDenial> {
		planMoveSource(source)
			.mapError { denial -> FileAccessMoveDenial in
				.init(reason: denial.reason, atDestination: false, realPath: denial.realPath, realDestination: nil)
			}
			.flatMap { planned -> Result<FileAccessMovePlan, FileAccessMoveDenial> in
				planMoveDestination(destination, for: planned.original)
					.map { FileAccessMovePlan(source: planned.plan, destination: $0, original: planned.original) }
					.mapError { denial -> FileAccessMoveDenial in
						.init(
							reason: denial.reason,
							atDestination: true,
							realPath: planned.plan.realPath,
							realDestination: denial.realPath
						)
					}
			}
	}

	// MARK: Private

	/// 來源端：`delete` 與 `move` 都准、是連結數為 1 的一般檔；一併回傳它此刻的 `stat`。
	private func planMoveSource(
		_ requested: String
	) -> Result<(plan: FileAccessWritePlan, original: stat), FileAccessDenial> {
		planMovable(requested, operation: .delete)
			.flatMap { requiring([.move], of: $0) }
			.flatMap { plan -> Result<(plan: FileAccessWritePlan, original: stat), FileAccessDenial> in
				var status: stat = .init()
				guard fstatat(plan.directory, plan.name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
					return .failure(.init(.ioError, realPath: plan.realPath))
				}
				guard
					FileAccessItemKind(mode: status.st_mode) == .file,
					status.st_nlink == 1
				else { return .failure(.init(.unsupportedFileType, realPath: plan.realPath)) }
				return .success((plan: plan, original: status))
			}
	}

	/// 目的端：先當成新建判；撞到既有項目時改當成覆寫判，`create` 仍要准。
	private func planMoveDestination(
		_ requested: String,
		for original: stat
	) -> Result<FileAccessWritePlan, FileAccessDenial> {
		var planned: Result<FileAccessWritePlan, FileAccessDenial> = planMovable(requested, operation: .create)
		// 帶著目標真實路徑的 ioError＝已判到目標現況、那裡有既有項目；沒有真實路徑的是父目錄打不開。
		if case let .failure(denial) = planned, denial.reason == .ioError, denial.realPath != nil {
			planned = planWrite(requested, operation: .overwrite)
		}
		return planned
			.flatMap { requiring([.create, .move], of: $0) }
			.flatMap { plan -> Result<FileAccessWritePlan, FileAccessDenial> in
				guard let problem: FileAccessReason = Self.destinationProblem(plan, for: original) else { return .success(plan) }
				return .failure(.init(problem, realPath: plan.realPath))
			}
	}

	/// 字面路徑先要准 `move`，再照 ``planWrite(_:operation:)`` 規劃另一個操作。
	///
	/// 經 symlink 目錄繞到別的 root 時，字面路徑與真實路徑落在不同的 root，兩邊都要列 `move`；真實路徑
	/// 那一側由 `requiring(_:of:)` 判。
	private func planMovable(
		_ requested: String,
		operation: FileAccessWriteOperation
	) -> Result<FileAccessWritePlan, FileAccessDenial> {
		checkLiteral(requested, permitting: .move)
			.mapError { .init($0) }
			.flatMap { _ in planWrite(requested, operation: operation) }
	}

	/// 要求計畫的目標（真實路徑）另外准許這些操作。
	private func requiring(
		_ operations: [FileAccessWriteOperation],
		of plan: FileAccessWritePlan
	) -> Result<FileAccessWritePlan, FileAccessDenial> {
		for operation in operations {
			if case let .failure(reason) = permits(operation, at: plan.realPath) {
				return .failure(.init(reason, realPath: plan.realPath))
			}
		}
		return .success(plan)
	}

	/// 目的端與來源之間的關係：不同磁碟卷、或目的地就是來源檔本身，都回 ``FileAccessReason/ioError``。
	///
	/// 跨磁碟卷的搬移只能複製再刪除，中途失敗會留下兩份或半份，所以不做。目的地是來源檔本身的情況
	/// 包含經 symlink 目錄繞回原處，以及不分大小寫的磁碟卷上只改檔名大小寫。
	private static func destinationProblem(_ plan: FileAccessWritePlan, for original: stat) -> FileAccessReason? {
		var directory: stat = .init()
		guard
			fstat(plan.directory, &directory) == 0,
			directory.st_dev == original.st_dev
		else { return .ioError }
		guard plan.operation == .overwrite else { return nil }
		var existing: stat = .init()
		guard fstatat(plan.directory, plan.name, &existing, AT_SYMLINK_NOFOLLOW) == 0 else { return .ioError }
		return existing.st_ino == original.st_ino ? .ioError : nil
	}
}
