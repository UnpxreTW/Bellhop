//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Darwin

// MARK: - FileAccessDirectoryEntry

/// 一個檔名在某個目錄裡對應到的項目，以及它在目錄裡的實際名稱。
///
/// 檔案系統可能把不同寫法視為同名（不分大小寫、Unicode 正規化形不同），所以請求裡的檔名不一定是目錄裡
/// 記的那個。政策比對的是路徑字串，對已存在的項目要用這裡取得的實際名稱。
internal enum FileAccessDirectoryEntry {

	/// 目錄裡沒有這個項目。
	case absent

	/// 有這個項目：目錄裡記的名稱，以及它本身（不追蹤 symlink）的 `stat`。
	case found(name: String, status: stat)

	/// 有這個項目但判不出實際名稱，或查詢失敗；寫入判定一律當成拒絕。
	case undetermined

	// MARK: Internal

	/// 查一個檔名在目錄裡的項目。
	///
	/// 是不是同一個名稱由檔案系統判斷：先以 `fstatat(2)` 讓它解析請求的檔名，再到目錄清單裡找出該項目，
	/// 最後以找到的名稱再查一次，是同一個項目才算數。
	///
	/// - Parameters:
	///   - name: 檔名（單一路徑段）。
	///   - directory: 已開啟的目錄 fd。
	internal static func lookup(_ name: String, in directory: Int32) -> Self {
		var status: stat = .init()
		guard fstatat(directory, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
			return errno == ENOENT ? .absent : .undetermined
		}
		guard let actual: String = actualName(of: name, status: status, in: directory) else { return .undetermined }
		// 列目錄期間項目可能被換掉：用找到的名稱再查一次，確認仍是同一個項目。
		var confirmed: stat = .init()
		guard
			fstatat(directory, actual, &confirmed, AT_SYMLINK_NOFOLLOW) == 0,
			isSameItem(status, confirmed)
		else { return .undetermined }
		return .found(name: actual, status: confirmed)
	}

	/// 兩個 `stat` 是否指同一個 inode。
	internal static func isSameItem(_ lhs: stat, _ rhs: stat) -> Bool {
		lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
	}

	// MARK: Private

	/// 在目錄清單裡找出實際名稱：逐位元組相同的那一個，否則取大小寫折疊後相同、又是同一個項目的那一個。
	///
	/// 是不是同一個項目以 `fstatat(2)` 逐一確認，不看目錄清單列出的 inode 編號：有些檔案系統對空檔列出的編號
	/// 與 `stat` 的不同。
	///
	/// - Parameters:
	///   - requested: 請求的檔名。
	///   - status: 檔案系統以請求的檔名查到的項目。
	///   - directory: 已開啟的目錄 fd。
	/// - Returns: 列目錄失敗，或符合的不是剛好一個時為 nil。
	private static func actualName(of requested: String, status: stat, in directory: Int32) -> String? {
		// 另開一個 fd 來列：直接用傳入的 fd 會動到它的讀取位置，closedir 也會把它關掉。
		let descriptor: Int32 = openat(directory, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
		guard descriptor >= 0 else { return nil }
		guard let stream: UnsafeMutablePointer<DIR> = fdopendir(descriptor) else {
			close(descriptor)
			return nil
		}
		defer { closedir(stream) }
		let folded: String = FileAccessPath.comparable(requested, caseInsensitive: true)
		var candidates: [String] = []
		errno = 0
		while let entry: UnsafeMutablePointer<dirent> = readdir(stream) {
			// 紀錄是變長的：只碰名稱實際佔用的長度，不讀整個宣告為 1024 位元組的欄位。
			let capacity: Int = .init(entry.pointee.d_namlen) + 1
			let name: String? = withUnsafePointer(to: &entry.pointee.d_name) { field -> String? in
				field.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingCString: $0) }
			}
			if let name {
				if FileAccessPath.sameBytes(name, requested) { return name }
				let comparable: String = FileAccessPath.comparable(name, caseInsensitive: true)
				if FileAccessPath.sameBytes(comparable, folded) { candidates.append(name) }
			}
			errno = 0
		}
		guard errno == 0 else { return nil }
		let matching: [String] = candidates.filter { candidate -> Bool in
			var found: stat = .init()
			return fstatat(directory, candidate, &found, AT_SYMLINK_NOFOLLOW) == 0 && isSameItem(found, status)
		}
		return matching.count == 1 ? matching[0] : nil
	}
}
