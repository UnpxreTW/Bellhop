//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - + 寫入規劃

/// 寫入的判定階段：開啟目標路徑上已存在的最深一層目錄、以它的真實路徑重判，不改動檔案系統。
///
/// 與讀取側的開啟階段同一套做法——判定看的是 fd 的真實路徑，不是 client 送來的字面路徑，
/// 所以路徑中途的 symlink 指到 root 之外時照樣被拒。
extension FileAccessChecker {

	// MARK: Internal

	/// 判定一次寫入，通過時回傳執行所需的 ``FileAccessWritePlan``。
	///
	/// 步驟：字面階段（``checkLiteral(_:permitting:)``）→ 開啟父目錄；`create` 時父目錄不存在
	/// 就往上找到存在的那一層，其下缺的目錄記為待建 → 取該目錄 fd 的真實路徑，對每一層待建目錄判
	/// `create`、對目標判該操作（``permits(_:at:)``）→ 檢查目標現況：`create` 要求目標不存在；
	/// `overwrite`、`append`、`delete` 要求目標是一般檔（不是 symlink），`append` 另要求連結數為 1。
	///
	/// - Parameters:
	///   - requested: client 送來的原始路徑。
	///   - operation: 寫入操作。
	/// - Returns: 通過時為持有目錄 fd 的計畫；不過時為拒絕原因與已取得的真實路徑。
	///
	/// - Important: 不處理 `move`（牽涉兩個路徑），見 ``planMove(from:to:)``。`delete` 只收一般檔、目錄一律拒，
	///   所以不必逐項判定目標其下的內容。
	internal func planWrite(
		_ requested: String,
		operation: FileAccessWriteOperation
	) -> Result<FileAccessWritePlan, FileAccessDenial> {
		let normalized: String
		switch checkLiteral(requested, permitting: operation) {
		case let .success(path):
			normalized = path
		case let .failure(reason):
			return .failure(.init(reason))
		}
		var parents: [String] = FileAccessPath.components(of: normalized)
		guard let name: String = parents.popLast() else { return .failure(.init(.invalidPath)) }
		var missing: [String] = []
		var descriptor: Int32 = Darwin.open("/" + parents.joined(separator: "/"), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
		while descriptor < 0 {
			// 只有新建會自動補目錄；覆寫、附加、刪除的目標必須已存在，父目錄缺了就是目標不存在。
			guard
				errno == ENOENT,
				operation == .create,
				let last: String = parents.popLast()
			else { return .failure(.init(.ioError)) }
			missing.insert(last, at: 0)
			descriptor = Darwin.open("/" + parents.joined(separator: "/"), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
		}
		let result: Result<FileAccessWritePlan, FileAccessDenial> = inspectWrite(
			directory: descriptor,
			missing: missing,
			name: name,
			operation: operation
		)
		if case .failure = result { close(descriptor) }
		return result
	}

	// MARK: Private

	/// 開啟後的檢查：真實路徑重判、目標現況。失敗時 fd 由呼叫端關閉。
	private func inspectWrite(
		directory: Int32,
		missing: [String],
		name: String,
		operation: FileAccessWriteOperation
	) -> Result<FileAccessWritePlan, FileAccessDenial> {
		guard let directoryPath: String = FileAccessPath.path(ofDescriptor: directory) else {
			return .failure(.init(.ioError))
		}
		var prefix: String = directoryPath
		for component in missing {
			prefix = FileAccessPath.lexicallyNormalized(prefix + "/" + component)
			if case let .failure(reason) = permits(.create, at: prefix) { return .failure(.init(reason, realPath: prefix)) }
		}
		let target: String = FileAccessPath.lexicallyNormalized(prefix + "/" + name)
		if case let .failure(reason) = permits(operation, at: target) { return .failure(.init(reason, realPath: target)) }
		// 有待建目錄時目標必然不存在（只有新建會走到這裡），不必再查。
		let problem: FileAccessReason? = missing.isEmpty
			? Self.targetProblem(in: directory, named: name, for: operation)
			: nil
		if let problem { return .failure(.init(problem, realPath: target)) }
		return .success(
			.init(
				directory: directory,
				directoryPath: directoryPath,
				missingDirectories: missing,
				name: name,
				operation: operation
			)
		)
	}

	/// 以 `fstatat(2)`（不追蹤 symlink）檢查目標現況是否符合該操作的前提。
	///
	/// - Returns: 符合時為 nil；不符時為原因碼——`create` 撞到既有項目、其他操作的目標
	///   不存在為 ``FileAccessReason/ioError``，目標不是一般檔或附加的目標連結數大於 1 為
	///   ``FileAccessReason/unsupportedFileType``。
	private static func targetProblem(
		in directory: Int32,
		named name: String,
		for operation: FileAccessWriteOperation
	) -> FileAccessReason? {
		var status: stat = .init()
		let exists: Bool = fstatat(directory, name, &status, AT_SYMLINK_NOFOLLOW) == 0
		guard exists || errno == ENOENT else { return .ioError }
		guard operation != .create else { return exists ? .ioError : nil }
		guard exists else { return .ioError }
		guard FileAccessItemKind(mode: status.st_mode) == .file else { return .unsupportedFileType }
		// 附加直接寫進既有的 inode：連結數大於 1 時，同一個 inode 可能另有一條在 root 之外的路徑。
		// 覆寫是換掉目錄項目、不寫既有 inode，所以不受此限。
		return operation == .append && status.st_nlink > 1 ? .unsupportedFileType : nil
	}
}
