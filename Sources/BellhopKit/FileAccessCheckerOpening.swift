//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - + 開啟階段

/// 判定流程的開啟階段：唯一碰檔案系統取得 fd 的地方。
///
/// 與字面階段分檔：字面階段是純字串運算、可在不碰檔案系統的情況下單獨測；開啟階段
/// 的失敗模式（路徑不存在、權限、型別）屬系統呼叫一側。
extension FileAccessChecker {

	// MARK: Internal

	/// 判定並開啟一條路徑：字面階段通過後開啟、以 fd 的真實路徑重驗、再判型別；一般檔另以請求路徑自己的實際
	/// 名稱重驗一次（``entryPath(of:matching:)``），兩個名稱都要准。
	///
	/// 開啟帶 `O_NONBLOCK`，所以 FIFO 不會在 `open(2)` 卡住，之後由型別檢查拒絕。
	///
	/// - Parameters:
	///   - requested: client 送來的原始路徑。
	///   - accepting: 可接受的型別（只認 ``FileAccessItemKind/file`` 與 ``FileAccessItemKind/directory``）。
	/// - Returns: 通過時為持有 fd 的 ``FileAccessOpenedItem``；不過時為拒絕原因與已取得的真實路徑。
	internal func open(
		_ requested: String,
		accepting: Set<FileAccessItemKind>
	) -> Result<FileAccessOpenedItem, FileAccessDenial> {
		let normalized: String
		switch checkLiteral(requested) {
		case let .success(path):
			normalized = path
		case let .failure(reason):
			return .failure(.init(reason))
		}
		let descriptor: Int32 = Darwin.open(normalized, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
		guard descriptor >= 0 else { return .failure(.init(FileAccessDownloading.reason(forErrorCode: errno))) }
		let result: Result<FileAccessOpenedItem, FileAccessDenial> = inspect(
			descriptor: descriptor,
			requested: normalized,
			accepting: accepting
		)
		if case .failure = result { close(descriptor) }
		return result
	}

	/// 讀出一個已開啟項目的內容之前的判定，准許時為 nil：一般檔連結數大於 1 時，要求兩個名稱所在的**每一個** root 都准。
	///
	/// 連結數取自開啟階段對 fd 的 `fstat`，不另以路徑查詢，所以檢查之後路徑被換掉也不影響。
	/// 兩個名稱是 ``FileAccessOpenedItem/realPath`` 與 ``FileAccessOpenedItem/descriptorPath``；重疊的 root 之間取
	/// 較嚴的一側，與 `listable`、`writes` 的重疊規則同一方向。
	///
	/// - Note: 只查屬性的工具不必呼叫；凡是會回傳檔案內容的工具都要先通過這一項。
	/// - Returns: 不准時為 ``FileAccessReason/unsupportedFileType``，帶沒通過的那個名稱。
	internal func readingDenial(of item: FileAccessOpenedItem) -> FileAccessDenial? {
		guard
			item.kind == .file,
			item.linkCount > 1
		else { return nil }
		let refused: String? = [item.realPath, item.descriptorPath].first { path -> Bool in
			!matchingRoots(of: path).allSatisfy(\.hardLinksReadable)
		}
		return refused.map { .init(.unsupportedFileType, realPath: $0) }
	}

	/// 請求路徑自己的實際名稱，並確認它就是已開啟的那個項目。
	///
	/// 名稱來源是 ``FileAccessPath/located(_:)``：解析 symlink 之後，父目錄的真實路徑接上目錄清單裡的檔名。
	/// 目錄清單取不到名稱時，只有連結數為 1 的檔可以沿用解析得到的檔名。
	///
	/// - Parameters:
	///   - path: 字面正規化後的請求路徑。
	///   - status: 已開啟項目的 `fstat` 結果。
	/// - Returns: 實際路徑；判不出名稱，或該路徑上已不是同一個項目時為 nil。
	internal static func entryPath(of path: String, matching status: stat) -> String? {
		guard
			let located: FileAccessPath.Located = FileAccessPath.located(path),
			located.isListed || status.st_nlink == 1
		else { return nil }
		var found: stat = .init()
		guard
			lstat(located.path, &found) == 0,
			FileAccessDirectoryEntry.isSameItem(found, status)
		else { return nil }
		return located.path
	}

	// MARK: Private

	/// 開啟後的檢查：真實路徑重驗三項、`fstat` 判型別、一般檔再以請求路徑的實際名稱重驗三項。失敗時 fd 由
	/// 呼叫端關閉。
	private func inspect(
		descriptor: Int32,
		requested: String,
		accepting: Set<FileAccessItemKind>
	) -> Result<FileAccessOpenedItem, FileAccessDenial> {
		guard let descriptorPath: String = FileAccessPath.path(ofDescriptor: descriptor) else {
			return .failure(.init(.ioError))
		}
		var root: FileAccessResolvedRoot
		switch check(descriptorPath) {
		case let .success(matched):
			root = matched
		case let .failure(reason):
			return .failure(.init(reason, realPath: descriptorPath))
		}
		var status: stat = .init()
		guard fstat(descriptor, &status) == 0 else { return .failure(.init(.ioError, realPath: descriptorPath)) }
		let kind: FileAccessItemKind = .init(mode: status.st_mode)
		guard
			kind == .file || kind == .directory,
			accepting.contains(kind)
		else { return .failure(.init(.unsupportedFileType, realPath: descriptorPath)) }
		var realPath: String = descriptorPath
		// 目錄只有一個名稱，fd 的真實路徑就是它；一般檔可能有好幾個。
		if kind == .file {
			guard let entryPath: String = Self.entryPath(of: requested, matching: status) else {
				return .failure(.init(.ioError, realPath: descriptorPath))
			}
			switch check(entryPath) {
			case let .success(matched):
				root = matched
			case let .failure(reason):
				return .failure(.init(reason, realPath: entryPath))
			}
			realPath = entryPath
		}
		return .success(
			.init(
				descriptor: descriptor,
				realPath: realPath,
				descriptorPath: descriptorPath,
				root: root,
				status: status
			)
		)
	}
}
