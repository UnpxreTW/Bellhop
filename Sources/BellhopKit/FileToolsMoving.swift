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

// MARK: - + 搬移工具

/// `file_move`：在同一個磁碟卷內把一般檔搬到另一個路徑（含改名）。
///
/// 稽核順序與 `file_write` 相同（判定 → 記 → 才動），一次呼叫的兩個路徑記在同一行。內容不經過本程式，
/// 所以沒有大小上限。
extension FileTools {

	// MARK: Internal

	/// `file_move`：判定 → 寫允許紀錄 → 執行。
	///
	/// - Parameters:
	///   - arguments: 工具參數（`path`、`destination`）。
	///   - environment: 外部相依。
	internal static func handleMove(arguments: [String: Value]?, environment: FileToolsEnvironment) -> CallTool.Result {
		let name: String = "file_move"
		var paths: FileAccessAuditPaths = .init(requested: arguments?["path"]?.stringValue ?? "", real: nil)
		let destination: String = arguments?["destination"]?.stringValue ?? ""
		paths.requestedDestination = destination
		guard let policy: FileAccessPolicy = FileAccessPolicy.load(from: environment.policyURL) else {
			return refuse(name: name, paths: paths, reason: .policyUnavailable, environment: environment)
		}
		let checker: FileAccessChecker = .init(policy: policy, homeDirectory: environment.homeDirectory)
		switch checker.planMove(from: paths.requested, to: destination) {
		case let .success(plan):
			let output: MoveOutput = .init(
				realPath: plan.source.realPath,
				realDestination: plan.destination.realPath,
				replaced: plan.destination.operation == .overwrite
			)
			paths = .init(
				requested: paths.requested,
				real: output.realPath,
				requestedDestination: destination,
				realDestination: output.realDestination
			)
			return perform(name: name, paths: paths, output: output, environment: environment) {
				executeMove(plan, checker: checker)
			}
		case let .failure(denial):
			paths = .init(
				requested: paths.requested,
				real: denial.realPath,
				requestedDestination: destination,
				realDestination: denial.realDestination
			)
			return refuse(
				name: name,
				paths: paths,
				reason: denial.reason,
				refusedPath: denial.atDestination ? destination : nil,
				environment: environment
			)
		}
	}

	/// 執行一次已判定、已記錄的搬移。
	///
	/// 動手之前以兩端目錄 fd 的真實路徑與實際檔名各再判一次。目的地沒有同名項目時以 `renameatx_np` 的 `RENAME_EXCL`
	/// 搬過去，判定之後才出現的同名項目不會被蓋掉；要取代既有檔時以 `RENAME_SWAP` 對調，確認後才刪掉
	/// 換到來源檔名下的舊檔。搬完發現搬到的不是判定時的那個檔，就搬回去。
	///
	/// - Parameters:
	///   - plan: 判定階段的結果。
	///   - checker: 動手之前用來重判。
	/// - Returns: 失敗時為原因碼；失敗時兩端的檔案維持原樣（搬回去也失敗時除外），但已建立的目錄不回收。
	///
	/// - Important: 取代既有檔時，舊檔有極短的時間出現在來源的檔名下；別的程式若剛好在確認與刪除之間
	///   以同名檔取代它，被刪掉的會是那個新檔。
	internal static func executeMove(
		_ plan: FileAccessMovePlan,
		checker: FileAccessChecker
	) -> Result<Void, FileAccessReason> {
		let source: FileAccessWritePlan = plan.source
		let refreshed: FileAccessChecker = checker.refreshed()
		let judgedSource: Result<FileAccessDirectoryEntry, FileAccessReason> = currentEntry(
			source.name,
			in: source.directory,
			permitting: [.delete, .move],
			checkers: (checker, refreshed)
		)
		if case let .failure(reason) = judgedSource { return .failure(reason) }
		guard let directory: Int32 = makeMissingDirectories(of: plan.destination) else { return .failure(.ioError) }
		defer {
			if directory != plan.destination.directory { close(directory) }
		}
		return currentEntry(
			plan.destination.name,
			in: directory,
			permitting: [.create, .move, plan.destination.operation],
			checkers: (checker, refreshed)
		)
		.flatMap { entry -> Result<Void, FileAccessReason> in
			guard plan.destination.operation == .overwrite else { return moveExclusively(plan, into: directory) }
			guard case let .found(_, status) = entry else { return .failure(.ioError) }
			return moveReplacing(plan, into: directory, replacing: status)
		}
	}

	// MARK: Private

	/// 目的地沒有同名項目的搬移；搬到的不是原本的檔時搬回去並回 ``FileAccessReason/unsupportedFileType``。
	private static func moveExclusively(
		_ plan: FileAccessMovePlan,
		into directory: Int32
	) -> Result<Void, FileAccessReason> {
		let source: FileAccessWritePlan = plan.source
		let name: String = plan.destination.name
		let exclusive: UInt32 = .init(RENAME_EXCL)
		guard renameatx_np(source.directory, source.name, directory, name, exclusive) == 0 else { return .failure(.ioError) }
		guard itemStatus(name, in: directory).map(plan.isOriginal) != true else { return .success(()) }
		let restored: Bool = renameatx_np(directory, name, source.directory, source.name, exclusive) == 0
		return .failure(restored ? .unsupportedFileType : .ioError)
	}

	/// 取代既有檔的搬移：對調兩個檔名，確認兩邊都是預期的一般檔（舊檔是剛才重判的 `existing`）之後刪掉舊檔。
	///
	/// 任一邊不符就對調回去並回 ``FileAccessReason/unsupportedFileType``；舊檔刪不掉也對調回去，
	/// 回 ``FileAccessReason/ioError``。
	private static func moveReplacing(
		_ plan: FileAccessMovePlan,
		into directory: Int32,
		replacing existing: stat
	) -> Result<Void, FileAccessReason> {
		let source: FileAccessWritePlan = plan.source
		let name: String = plan.destination.name
		let swapping: UInt32 = .init(RENAME_SWAP)
		guard renameatx_np(source.directory, source.name, directory, name, swapping) == 0 else { return .failure(.ioError) }
		let arrived: Bool = itemStatus(name, in: directory).map(plan.isOriginal) == true
		// 兩個檔名若在判定之後變成同一個檔，對調等於沒動，刪掉來源檔名就會丟掉唯一的內容。
		let replaced: stat? = itemStatus(source.name, in: source.directory)
		let replacedIsExisting: Bool = replaced.map { status -> Bool in
			FileAccessItemKind(mode: status.st_mode) == .file
				&& FileAccessDirectoryEntry.isSameItem(status, existing)
				&& !plan.isOriginal(status)
		} == true
		let removed: Bool = arrived && replacedIsExisting && unlinkat(source.directory, source.name, 0) == 0
		guard !removed else { return .success(()) }
		let restored: Bool = renameatx_np(source.directory, source.name, directory, name, swapping) == 0
		return .failure(restored && !(arrived && replacedIsExisting) ? .unsupportedFileType : .ioError)
	}

	/// 目錄下某個名字的 `stat`（不追蹤 symlink）；取不到為 nil。
	private static func itemStatus(_ name: String, in directory: Int32) -> stat? {
		var status: stat = .init()
		return fstatat(directory, name, &status, AT_SYMLINK_NOFOLLOW) == 0 ? status : nil
	}
}
