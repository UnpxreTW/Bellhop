//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

// MARK: - + 寫入執行

/// `file_write` 的執行階段：只以 ``FileAccessWritePlan`` 持有的目錄 fd 為起點操作，不再以路徑解析。
///
/// 新建與覆寫的互斥在系統呼叫層成立：兩者都先把內容寫進同目錄的暫存檔，新建以
/// `renameatx_np(RENAME_EXCL)` 換上（目標已存在即失敗），覆寫以 `renameatx_np(RENAME_SWAP)`
/// 換上（目標不存在即失敗）——即使目標在判定之後才出現或消失，也不會讓一種操作做成另一種。
extension FileTools {

	// MARK: Internal

	/// 執行一份已判定、已記錄的寫入計畫。
	///
	/// - Parameters:
	///   - plan: 判定階段的結果。
	///   - content: 要寫入的位元組。
	///   - checker: 換上或附加之前，用來對 fd 的真實路徑重判。
	/// - Returns: 失敗時為原因碼；失敗時暫存檔已刪除，但已建立的目錄不回收。
	internal static func execute(
		_ plan: FileAccessWritePlan,
		content: Data,
		checker: FileAccessChecker
	) -> Result<Void, FileAccessReason> {
		let refreshed: FileAccessChecker = checker.refreshed()
		guard let directory: Int32 = makeMissingDirectories(of: plan) else { return .failure(.ioError) }
		defer {
			if directory != plan.directory { close(directory) }
		}
		return currentEntry(plan.name, in: directory, permitting: [plan.operation], checkers: (checker, refreshed))
			.flatMap { entry -> Result<Void, FileAccessReason> in
				guard plan.operation != .create else { return replace(plan.name, in: directory, with: content, replacing: nil) }
				guard case let .found(_, status) = entry else { return .failure(.ioError) }
				return plan.operation == .append
					? append(content, named: plan.name, in: directory, judged: status, checker: checker)
					: replace(plan.name, in: directory, with: content, replacing: status)
			}
	}

	/// 動手之前以目錄 fd 此刻的真實路徑與目標此刻的實際檔名重判，回傳查到的項目。
	///
	/// 判定之後目錄可能被搬到 root 之外（目錄 fd 跟著 inode 走），目標與 root 也可能被改名或換掉。
	/// `checkers` 是判定時的那一份與動手之前重新解析的那一份（``FileAccessChecker/refreshed()``），兩份都要准。
	internal static func currentEntry(
		_ name: String,
		in directory: Int32,
		permitting operations: [FileAccessWriteOperation],
		checkers: (judged: FileAccessChecker, refreshed: FileAccessChecker)
	) -> Result<FileAccessDirectoryEntry, FileAccessReason> {
		guard let directoryPath: String = FileAccessPath.path(ofDescriptor: directory) else { return .failure(.ioError) }
		return checkers.judged
			.judgeEntry(name, in: directory, at: directoryPath, permitting: operations, alsoBy: checkers.refreshed)
			.mapError(\.reason)
	}

	/// 依序建立計畫中缺的目錄，回傳目標所在目錄的 fd；任一層失敗回 nil，已建立的目錄不回收。
	///
	/// 沒有缺的目錄時回傳的就是 ``FileAccessWritePlan/directory``；是另一個 fd 時由呼叫端關閉。
	internal static func makeMissingDirectories(of plan: FileAccessWritePlan) -> Int32? {
		var directory: Int32 = plan.directory
		var directoryPath: String = plan.directoryPath
		for component in plan.missingDirectories {
			directoryPath = FileAccessPath.lexicallyNormalized(directoryPath + "/" + component)
			let next: Int32? = makeDirectory(named: component, in: directory, expecting: directoryPath)
			if directory != plan.directory { close(directory) }
			guard let next else { return nil }
			directory = next
		}
		return directory
	}

	// MARK: Private

	/// 建立一層目錄並開啟它；失敗、或開啟後的真實路徑不是 `expectedPath` 時回 nil。
	private static func makeDirectory(named name: String, in parent: Int32, expecting expectedPath: String) -> Int32? {
		guard mkdirat(parent, name, 0o755) == 0 || errno == EEXIST else { return nil }
		// 判定之後同名項目可能被換成 symlink：O_NOFOLLOW 讓它開不起來，真實路徑再確認一次位置。
		let descriptor: Int32 = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
		guard descriptor >= 0 else { return nil }
		guard
			let actual: String = FileAccessPath.path(ofDescriptor: descriptor),
			FileAccessPath.sameBytes(actual, expectedPath)
		else {
			close(descriptor)
			return nil
		}
		return descriptor
	}

	/// 附加：以 `O_APPEND | O_NOFOLLOW` 開啟既有檔，確認是剛才重判的那個檔（`judged`）、仍是連結數為 1 的
	/// 一般檔、真實路徑仍准附加後才寫。
	private static func append(
		_ content: Data,
		named name: String,
		in directory: Int32,
		judged: stat,
		checker: FileAccessChecker
	) -> Result<Void, FileAccessReason> {
		let descriptor: Int32 = openat(directory, name, O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
		guard descriptor >= 0 else { return .failure(.ioError) }
		defer { close(descriptor) }
		var status: stat = .init()
		guard fstat(descriptor, &status) == 0 else { return .failure(.ioError) }
		guard
			FileAccessDirectoryEntry.isSameItem(status, judged),
			FileAccessItemKind(mode: status.st_mode) == .file,
			status.st_nlink == 1
		else { return .failure(.unsupportedFileType) }
		guard let realPath: String = FileAccessPath.path(ofDescriptor: descriptor) else { return .failure(.ioError) }
		if case let .failure(reason) = checker.permits(.append, at: realPath) { return .failure(reason) }
		return writeAll(content, to: descriptor) ? .success(()) : .failure(.ioError)
	}

	/// 新建或覆寫：內容先寫進同目錄的暫存檔，再以 `renameatx_np` 一次換上。
	///
	/// `existing` 是要覆寫的既有檔（剛才重判的那個），新建時為 nil。覆寫時暫存檔沿用它的 rwx 權限位元（不沿用 setuid、setgid、sticky：新內容由 client 決定，
	/// 沿用會造出內容任意的 setuid 檔）；換上之後暫存檔名底下是被換下的舊項目，確認就是那個既有檔才刪，
	/// 不是（重判之後被換成別的檔或目錄等）就換回去並回 ``FileAccessReason/unsupportedFileType``。
	private static func replace(
		_ name: String,
		in directory: Int32,
		with content: Data,
		replacing existing: stat?
	) -> Result<Void, FileAccessReason> {
		let mode: mode_t? = existing.map { $0.st_mode & 0o777 }
		let temporary: String = ".bellhop-write-\(UUID().uuidString).tmp"
		let descriptor: Int32 = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
		guard descriptor >= 0 else { return .failure(.ioError) }
		let prepared: Bool = writeAll(content, to: descriptor)
			&& (mode.map { fchmod(descriptor, $0) == 0 } ?? true)
			&& fsync(descriptor) == 0
		close(descriptor)
		let flags: UInt32 = .init(existing == nil ? RENAME_EXCL : RENAME_SWAP)
		guard
			prepared,
			renameatx_np(directory, temporary, directory, name, flags) == 0
		else {
			unlinkat(directory, temporary, 0)
			return .failure(.ioError)
		}
		guard let existing else { return .success(()) }
		var status: stat = .init()
		let replacedIsExisting: Bool = fstatat(directory, temporary, &status, AT_SYMLINK_NOFOLLOW) == 0
			&& FileAccessDirectoryEntry.isSameItem(status, existing)
			&& FileAccessItemKind(mode: status.st_mode) == .file
		guard replacedIsExisting else {
			// 換回失敗時兩個名字都不動：被換下的項目不是本工具的，不能刪。
			guard renameatx_np(directory, temporary, directory, name, flags) == 0 else { return .failure(.ioError) }
			unlinkat(directory, temporary, 0)
			return .failure(.unsupportedFileType)
		}
		// 新內容已經換上；舊檔刪不掉只會留下暫存檔名的舊內容，不改變覆寫已完成的事實。
		unlinkat(directory, temporary, 0)
		return .success(())
	}

	/// 把內容全部寫進 fd（處理部分寫入與 `EINTR`）；失敗回 `false`。
	private static func writeAll(_ content: Data, to descriptor: Int32) -> Bool {
		content.withUnsafeBytes { buffer -> Bool in
			guard let base: UnsafeRawPointer = buffer.baseAddress else { return buffer.isEmpty }
			var offset: Int = 0
			while offset < buffer.count {
				let count: Int = Darwin.write(descriptor, base + offset, buffer.count - offset)
				if count < 0 {
					if errno == EINTR { continue }
					return false
				}
				offset += count
			}
			return true
		}
	}
}
