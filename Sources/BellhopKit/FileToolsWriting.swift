//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import MCP

// MARK: - + 寫入工具

/// `file_write` 的分派與稽核：新建、覆寫、附加 UTF-8 文字。
///
/// 稽核順序與唯讀工具不同：唯讀工具做完才記，寫入是「判定 → 記 → 才動」——允許紀錄寫不進去時
/// 檔案系統一點都不動。記完之後系統呼叫才失敗時，紀錄會是一行 `allow` 接著一行同路徑的 `deny`
/// （原因碼照失敗處），第二行寫不進去不影響回傳。
extension FileTools {

	// MARK: Internal

	/// `file_write` 可做的操作；刪除是另一個工具（`file_delete`），搬移牽涉兩個路徑，都不在這個工具裡。
	internal static let writeToolOperations: Set<FileAccessWriteOperation> = [.create, .overwrite, .append]

	/// `file_write` 單次可寫入的內容上限（UTF-8 位元組數，與讀取上限相同）；附加不限檔案總大小。
	internal static let maximumWriteBytes: Int = 10 * 1024 * 1024

	/// `file_write`：參數檢查 → 判定 → 寫允許紀錄 → 執行。
	///
	/// `operation` 不是三種之一、或缺 `content` 時直接回 `isError`、不寫紀錄（與未知工具名相同：
	/// 這兩種錯誤不涉及任何路徑的存取判定）。
	///
	/// - Parameters:
	///   - arguments: 工具參數（`path`、`operation`、`content`）。
	///   - environment: 外部相依。
	internal static func handleWrite(arguments: [String: Value]?, environment: FileToolsEnvironment) -> CallTool.Result {
		let name: String = "file_write"
		let requested: String = arguments?["path"]?.stringValue ?? ""
		guard
			let operationName: String = arguments?["operation"]?.stringValue,
			let operation: FileAccessWriteOperation = .init(rawValue: operationName),
			writeToolOperations.contains(operation)
		else { return errorResult("Invalid operation: \(name) accepts create, overwrite, or append.") }
		guard let text: String = arguments?["content"]?.stringValue else {
			return errorResult("Missing content: \(name) requires a string content.")
		}
		let content: Data = .init(text.utf8)
		let plan: FileAccessWritePlan
		let checker: FileAccessChecker
		switch judge(requested, operation: operation, size: content.count, environment: environment) {
		case let .success(judged):
			(plan, checker) = judged
		case let .failure(denial):
			return refuse(name: name, requested: requested, denial: denial, environment: environment)
		}
		let realPath: String = plan.realPath
		let output: WriteOutput = .init(realPath: realPath, operation: operation, bytesWritten: content.count)
		return perform(name: name, requested: requested, realPath: realPath, environment: environment) {
			execute(plan, content: content, checker: checker)
				.mapError { FileAccessDenial($0, realPath: realPath) }
				.flatMap { grant(output, realPath: realPath) }
		}
	}

	/// 判定通過之後的共用流程：寫允許紀錄 → 執行 → 組回傳。
	///
	/// 允許紀錄寫不進去時不執行；執行失敗時再記一行同路徑的拒絕。
	///
	/// - Parameters:
	///   - name: 工具名。
	///   - requested: client 送來的原始路徑。
	///   - realPath: 判定階段取得的真實路徑。
	///   - environment: 外部相依。
	///   - action: 實際改動檔案系統的動作。
	internal static func perform(
		name: String,
		requested: String,
		realPath: String,
		environment: FileToolsEnvironment,
		action: () -> Result<Grant, FileAccessDenial>
	) -> CallTool.Result {
		do {
			try environment.audit(
				record(requested, tool: name, realPath: realPath, reason: nil, environment: environment)
			)
		} catch {
			return denialResult(name: name, requested: requested, reason: .ioError)
		}
		switch action() {
		case let .success(granted):
			return .init(content: [.text(text: granted.text, annotations: nil, _meta: nil)], isError: false)
		case let .failure(denial):
			return refuse(name: name, requested: requested, denial: denial, environment: environment)
		}
	}

	/// 大小上限、載入政策、判定；不改動檔案系統。
	///
	/// 大小先於判定：超限的內容不碰檔案系統。不帶內容的操作省略 `size`。
	internal static func judge(
		_ requested: String,
		operation: FileAccessWriteOperation,
		size: Int = 0,
		environment: FileToolsEnvironment
	) -> Result<(FileAccessWritePlan, FileAccessChecker), FileAccessDenial> {
		guard size <= maximumWriteBytes else { return .failure(.init(.tooLarge)) }
		guard let policy: FileAccessPolicy = FileAccessPolicy.load(from: environment.policyURL) else {
			return .failure(.init(.policyUnavailable))
		}
		let checker: FileAccessChecker = .init(policy: policy, homeDirectory: environment.homeDirectory)
		return checker.planWrite(requested, operation: operation).map { ($0, checker) }
	}

	/// 寫一行拒絕紀錄並組出拒絕回傳。
	internal static func refuse(
		name: String,
		requested: String,
		denial: FileAccessDenial,
		environment: FileToolsEnvironment
	) -> CallTool.Result {
		let line: FileAccessAuditRecord = record(
			requested,
			tool: name,
			realPath: denial.realPath,
			reason: denial.reason,
			environment: environment
		)
		// 拒絕已是終局：紀錄寫不進去也不會改變結果，故不讓寫入錯誤蓋掉原本的原因碼。
		try? environment.audit(line)
		return denialResult(name: name, requested: requested, reason: denial.reason)
	}

	// MARK: Private

	/// 組一行寫入工具的稽核紀錄；`reason` 為 nil＝允許。
	private static func record(
		_ requested: String,
		tool: String,
		realPath: String?,
		reason: FileAccessReason?,
		environment: FileToolsEnvironment
	) -> FileAccessAuditRecord {
		.init(
			time: environment.now(),
			tool: tool,
			requestedPath: requested,
			realPath: realPath,
			outcome: reason == nil ? .allow : .deny,
			reason: reason
		)
	}
}
