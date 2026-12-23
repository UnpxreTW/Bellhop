//
//  BellhopKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import MCP

@testable import BellhopKit

// MARK: - 搬移測試輔助

/// 第二個 root（目的端）。
internal func inbox(_ fixture: FileAccessFixture) -> String {
	fixture.home + "/Inbox"
}

/// 建好第二個 root 並寫政策檔：來源端與目的端各准指定的操作（預設各自剛好夠用，目的端含 `overwrite`）。
internal func writeMovePolicy(
	_ fixture: FileAccessFixture,
	source: [FileAccessWriteOperation] = FileAccessWriteOperation.allCases,
	destination: [FileAccessWriteOperation] = [.create, .overwrite, .move],
	denies: [String] = [],
	extraRoot: String? = nil
) throws {
	try FileManager.default.createDirectory(atPath: inbox(fixture), withIntermediateDirectories: true)
	var roots: [FileAccessPolicyRoot] = [
		.init(path: fixture.root, listable: true, writes: source),
		.init(path: inbox(fixture), listable: true, writes: destination)
	]
	if let extraRoot { roots.append(.init(path: extraRoot, listable: true, writes: destination)) }
	try fixture.writePolicy(.init(enabled: true, roots: roots, denies: denies))
}

/// 呼叫 `file_move`。
internal func move(
	_ fixture: FileAccessFixture,
	_ source: String,
	_ destination: String,
	recorder: AuditRecorder = .init()
) -> CallTool.Result {
	fixture.call("file_move", source, extra: ["destination": .string(destination)], recorder: recorder)
}

/// 呼叫 `file_move`，並在判定通過、動手之前執行 `interference`（稽核紀錄剛好寫在這兩步之間）。
internal func move(
	_ fixture: FileAccessFixture,
	_ source: String,
	_ destination: String,
	recorder: AuditRecorder = .init(),
	interference: @escaping @Sendable () throws -> Void
) -> CallTool.Result {
	let audit: @Sendable (FileAccessAuditRecord) throws -> Void = { record in
		try recorder.record(record)
		if record.outcome == .allow { try interference() }
	}
	return FileTools.handle(
		name: "file_move",
		arguments: ["path": .string(source), "destination": .string(destination)],
		environment: fixture.environment(audit: audit)
	)
}

/// 讀文字檔。
internal func text(_ path: String) throws -> String {
	try String(contentsOfFile: path, encoding: .utf8)
}

/// 目錄下的項目名稱，依名稱排序。
internal func names(in directory: String) throws -> [String] {
	try FileManager.default.contentsOfDirectory(atPath: directory).sorted()
}
