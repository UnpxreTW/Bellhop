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
	/// `create`、對目標判該操作（``judgeEntry(_:in:at:permitting:alsoBy:)``）→ 檢查目標現況：`create` 要求目標不存在；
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

	/// 判定目錄下的一個檔名：請求的檔名與目錄裡的實際檔名都要准許這些操作。
	///
	/// 規劃時與動手之前共用。目標還不存在時只有請求的檔名可判。
	///
	/// - Parameters:
	///   - name: 請求的檔名。
	///   - directory: 所在目錄的 fd。
	///   - directoryPath: 該 fd 的真實路徑。
	///   - operations: 每一個都要准許的操作。
	///   - refreshed: 動手之前重新解析的判定器（``refreshed()``）；有給時兩份都要准。
	/// - Returns: 通過時為查到的項目；判不出實際檔名時為 ``FileAccessReason/ioError``、不帶真實路徑。
	internal func judgeEntry(
		_ name: String,
		in directory: Int32,
		at directoryPath: String,
		permitting operations: [FileAccessWriteOperation],
		alsoBy refreshed: FileAccessChecker? = nil
	) -> Result<FileAccessDirectoryEntry, FileAccessDenial> {
		func denial(for name: String) -> FileAccessDenial? {
			refusal(of: operations, for: name, at: directoryPath)
				?? refreshed?.refusal(of: operations, for: name, at: directoryPath)
		}
		if let denied: FileAccessDenial = denial(for: name) { return .failure(denied) }
		let entry: FileAccessDirectoryEntry = .lookup(name, in: directory)
		switch entry {
		case .absent:
			return .success(entry)
		case let .found(actual, _):
			if let denied: FileAccessDenial = denial(for: actual) { return .failure(denied) }
			return .success(entry)
		case .undetermined:
			return .failure(.init(.ioError))
		}
	}

	// MARK: Private

	/// 目錄下的一個檔名不准其中任一個操作時的拒絕；全部准許時為 nil。
	private func refusal(
		of operations: [FileAccessWriteOperation],
		for name: String,
		at directoryPath: String
	) -> FileAccessDenial? {
		let target: String = FileAccessPath.lexicallyNormalized(directoryPath + "/" + name)
		for operation in operations {
			if case let .failure(reason) = permits(operation, at: target) { return .init(reason, realPath: target) }
		}
		return nil
	}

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
		var actualName: String = name
		if missing.isEmpty {
			switch judgeEntry(name, in: directory, at: directoryPath, permitting: [operation]) {
			case let .success(entry):
				if case let .found(found, _) = entry { actualName = found }
				if let problem: FileAccessReason = Self.targetProblem(entry, for: operation) {
					let target: String = FileAccessPath.lexicallyNormalized(directoryPath + "/" + actualName)
					return .failure(.init(problem, realPath: target))
				}
			case let .failure(denial):
				return .failure(denial)
			}
		} else if let denial: FileAccessDenial = refusal(of: [operation], for: name, at: prefix) {
			// 有待建目錄時目標必然不存在（只有新建會走到這裡），不必查目標現況。
			return .failure(denial)
		}
		return .success(
			.init(
				directory: directory,
				directoryPath: directoryPath,
				missingDirectories: missing,
				name: actualName,
				operation: operation
			)
		)
	}

	/// 檢查目標現況（不追蹤 symlink）是否符合該操作的前提。
	///
	/// - Returns: 符合時為 nil；不符時為原因碼——`create` 撞到既有項目、其他操作的目標
	///   不存在為 ``FileAccessReason/ioError``，目標不是一般檔或附加的目標連結數大於 1 為
	///   ``FileAccessReason/unsupportedFileType``。
	private static func targetProblem(
		_ entry: FileAccessDirectoryEntry,
		for operation: FileAccessWriteOperation
	) -> FileAccessReason? {
		guard case let .found(_, status) = entry else { return operation == .create ? nil : .ioError }
		guard operation != .create else { return .ioError }
		guard FileAccessItemKind(mode: status.st_mode) == .file else { return .unsupportedFileType }
		// 附加直接寫進既有的 inode：連結數大於 1 時，同一個 inode 可能另有一條在 root 之外的路徑。
		// 覆寫是換掉目錄項目、不寫既有 inode，所以不受此限。
		return operation == .append && status.st_nlink > 1 ? .unsupportedFileType : nil
	}
}
