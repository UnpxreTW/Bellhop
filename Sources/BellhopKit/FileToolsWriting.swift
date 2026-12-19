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

	/// `file_write` 可做的操作；刪除與搬移另需逐項判定，不在這個工具裡。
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
		do {
			try environment.audit(record(requested, realPath: realPath, reason: nil, environment: environment))
		} catch {
			return denialResult(name: name, requested: requested, reason: .ioError)
		}
		let output: WriteOutput = .init(realPath: realPath, operation: operation, bytesWritten: content.count)
		let outcome: Result<Grant, FileAccessDenial> = execute(plan, content: content, checker: checker)
			.mapError { FileAccessDenial($0, realPath: realPath) }
			.flatMap { grant(output, realPath: realPath) }
		switch outcome {
		case let .success(granted):
			return .init(content: [.text(text: granted.text, annotations: nil, _meta: nil)], isError: false)
		case let .failure(denial):
			return refuse(name: name, requested: requested, denial: denial, environment: environment)
		}
	}

	// MARK: Private

	/// 大小上限、載入政策、判定；不改動檔案系統。
	///
	/// 大小先於判定：超限的內容不碰檔案系統。
	private static func judge(
		_ requested: String,
		operation: FileAccessWriteOperation,
		size: Int,
		environment: FileToolsEnvironment
	) -> Result<(FileAccessWritePlan, FileAccessChecker), FileAccessDenial> {
		guard size <= maximumWriteBytes else { return .failure(.init(.tooLarge)) }
		guard let policy: FileAccessPolicy = FileAccessPolicy.load(from: environment.policyURL) else {
			return .failure(.init(.policyUnavailable))
		}
		let checker: FileAccessChecker = .init(policy: policy, homeDirectory: environment.homeDirectory)
		return checker.planWrite(requested, operation: operation).map { ($0, checker) }
	}

	/// 組一行 `file_write` 的稽核紀錄；`reason` 為 nil＝允許。
	private static func record(
		_ requested: String,
		realPath: String?,
		reason: FileAccessReason?,
		environment: FileToolsEnvironment
	) -> FileAccessAuditRecord {
		.init(
			time: environment.now(),
			tool: "file_write",
			requestedPath: requested,
			realPath: realPath,
			outcome: reason == nil ? .allow : .deny,
			reason: reason
		)
	}

	/// 寫一行拒絕紀錄並組出拒絕回傳。
	private static func refuse(
		name: String,
		requested: String,
		denial: FileAccessDenial,
		environment: FileToolsEnvironment
	) -> CallTool.Result {
		let line: FileAccessAuditRecord = record(
			requested,
			realPath: denial.realPath,
			reason: denial.reason,
			environment: environment
		)
		// 拒絕已是終局：紀錄寫不進去也不會改變結果，故不讓寫入錯誤蓋掉原本的原因碼。
		try? environment.audit(line)
		return denialResult(name: name, requested: requested, reason: denial.reason)
	}
}
