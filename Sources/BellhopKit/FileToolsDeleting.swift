//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
import MCP

// MARK: - + 刪除工具

/// `file_delete`：把一般檔移到垃圾桶，或在政策另外准許時真刪。
///
/// 稽核順序與 `file_write` 相同（判定 → 記 → 才動）。只收一般檔：刪除目錄會牽動其下被拒的位置與
/// 較嚴的 root，symlink 則一律不碰，兩者都回 ``FileAccessReason/unsupportedFileType``。
extension FileTools {

	// MARK: Internal

	/// `file_delete`：判定 → 寫允許紀錄 → 執行。
	///
	/// 授權先於真刪開關判：沒有 `delete` 授權時一律回該原因碼，不透露開關狀態。`permanent` 缺少或
	/// 不是布林時視為 `false`（較安全的一側）。
	///
	/// - Parameters:
	///   - arguments: 工具參數（`path`、選填的 `permanent`）。
	///   - environment: 外部相依。
	internal static func handleDelete(arguments: [String: Value]?, environment: FileToolsEnvironment) -> CallTool.Result {
		let name: String = "file_delete"
		let requested: String = arguments?["path"]?.stringValue ?? ""
		let permanent: Bool = arguments?["permanent"]?.boolValue ?? false
		let plan: FileAccessWritePlan
		let checker: FileAccessChecker
		switch judge(requested, operation: .delete, environment: environment) {
		case let .success(judged):
			(plan, checker) = judged
		case let .failure(denial):
			let paths: FileAccessAuditPaths = .init(requested: requested, real: denial.realPath)
			return refuse(name: name, paths: paths, reason: denial.reason, environment: environment)
		}
		let paths: FileAccessAuditPaths = .init(requested: requested, real: plan.realPath)
		guard !permanent || checker.permanentDelete else {
			return refuse(name: name, paths: paths, reason: .permanentDeleteDisabled, environment: environment)
		}
		let output: DeleteOutput = .init(realPath: plan.realPath, permanent: permanent)
		return perform(name: name, paths: paths, output: output, environment: environment) {
			executeDelete(plan, permanent: permanent, checker: checker, trash: environment.trash)
		}
	}

	/// 執行一次已判定、已記錄的刪除。
	///
	/// 動手之前以目錄 fd 的真實路徑與目標的實際檔名再判一次，並確認目標仍是一般檔。真刪以目錄 fd 為起點 `unlinkat`。
	/// 移到垃圾桶失敗（例如該磁碟卷沒有垃圾桶）時回 ``FileAccessReason/ioError``，**不**改成真刪。
	///
	/// - Important: 系統的垃圾桶介面只收路徑，最後一次判定與實際移動之間仍有極短的空窗；移動之後會確認
	///   原本的檔案已不在原處，仍在就回 ``FileAccessReason/ioError``。
	///
	/// - Parameters:
	///   - plan: 判定階段的結果。
	///   - permanent: 是否真刪。
	///   - checker: 動手之前用來重判。
	///   - trash: 把一個檔案移到垃圾桶。
	internal static func executeDelete(
		_ plan: FileAccessWritePlan,
		permanent: Bool,
		checker: FileAccessChecker,
		trash: (URL) throws -> Void
	) -> Result<Void, FileAccessReason> {
		guard let directoryPath: String = FileAccessPath.path(ofDescriptor: plan.directory) else { return .failure(.ioError) }
		let judged: Result<FileAccessDirectoryEntry, FileAccessDenial> = checker.judgeEntry(
			plan.name,
			in: plan.directory,
			at: directoryPath,
			permitting: [.delete],
			alsoBy: checker.refreshed()
		)
		let name: String
		let original: stat
		switch judged {
		case let .success(.found(found, status)):
			(name, original) = (found, status)
		case .success:
			return .failure(.ioError)
		case let .failure(denial):
			return .failure(denial.reason)
		}
		guard FileAccessItemKind(mode: original.st_mode) == .file else { return .failure(.unsupportedFileType) }
		if permanent {
			return unlinkat(plan.directory, name, 0) == 0 ? .success(()) : .failure(.ioError)
		}
		let target: String = FileAccessPath.lexicallyNormalized(directoryPath + "/" + name)
		do {
			try trash(URL(fileURLWithPath: target, isDirectory: false))
		} catch {
			return .failure(.ioError)
		}
		var remaining: stat = .init()
		let stillThere: Bool = fstatat(plan.directory, name, &remaining, AT_SYMLINK_NOFOLLOW) == 0
			&& FileAccessDirectoryEntry.isSameItem(remaining, original)
		return stillThere ? .failure(.ioError) : .success(())
	}
}
