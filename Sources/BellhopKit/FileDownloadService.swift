//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation

// MARK: - FileDownloadService

/// 查詢 iCloud 項目的下載狀態；只查詢，不觸發下載。
///
/// 判斷與查詢都可注入：測試造不出未下載的檔，要能換成指定的結果。
internal struct FileDownloadService: Sendable {

	// MARK: Internal

	/// 系統此刻回報的下載進度。
	internal struct Progress: Equatable, Sendable {

		/// 是否正在下載。
		internal let isDownloading: Bool

		/// 系統記下的上一次下載錯誤（錯誤網域與代碼）；沒有時為 nil。
		internal let failure: String?
	}

	/// 內容是否在本機。
	internal var isDownloaded: @Sendable (FileAccessOpenedItem) -> Bool = { $0.isDownloaded }

	/// 查一個項目的下載進度。
	internal var progress: @Sendable (URL) -> Progress = { Self.systemProgress(of: $0) }

	/// 把錯誤寫成網域與代碼。
	///
	/// 不用錯誤的說明文字：它可能帶路徑，也會隨系統語言改變。
	internal static func summary(of error: any Error) -> String {
		let error: NSError = error as NSError
		return "\(error.domain) \(error.code)"
	}

	/// 內容在本機、正在下載或未下載，以及不在本機時系統記下的下載錯誤；內容在本機時不向系統查詢。
	internal func status(of item: FileAccessOpenedItem) -> (state: FileDownloadState, failure: String?) {
		if isDownloaded(item) { return (.downloaded, nil) }
		let itemURL: URL = .init(fileURLWithPath: item.realPath, isDirectory: item.kind == .directory)
		let current: Progress = progress(itemURL)
		return (current.isDownloading ? .downloading : .notDownloaded, current.failure)
	}

	// MARK: Private

	/// 以 URL 的資源值查下載進度。
	private static func systemProgress(of itemURL: URL) -> Progress {
		let keys: Set<URLResourceKey> = [.ubiquitousItemIsDownloadingKey, .ubiquitousItemDownloadingErrorKey]
		// 查不到進度不影響判斷：是否已下載由檔案旗標決定，這裡只當成沒有在下載。
		let values: URLResourceValues? = try? itemURL.resourceValues(forKeys: keys)
		return .init(
			isDownloading: values?.ubiquitousItemIsDownloading ?? false,
			failure: values?.ubiquitousItemDownloadingError.map { summary(of: $0) }
		)
	}
}
