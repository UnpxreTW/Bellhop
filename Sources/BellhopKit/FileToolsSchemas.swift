//
//  BellhopKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import MCP

// MARK: - + 工具 schema

/// 檔案工具的 schema。
extension FileTools {

	/// 已定型但**尚未註冊**進 ``BellhopServer`` 的工具。
	///
	/// schema 與實作已定型，可單獨審查 client 可見的介面形狀；對外工具面不含這六顆。
	internal static let plannedTools: [Tool] = [
		Tool(
			name: "file_stat",
			description: """
				Get the type (file or directory), size, modification time, resolved path, and \
				download state (`downloaded`, `downloading`, or `notDownloaded`) of an item \
				inside a folder allowed by the file access policy. `download_error`, \
				present only when the contents are not on this Mac (`downloading` or `notDownloaded`), \
				is the last error macOS recorded and may be left over from an earlier attempt. Never \
				starts a download; an item inside a folder that is not downloaded is refused with \
				the reason `notDownloaded`. \
				Access outside the allowed folders is refused (isError).
				""",
			inputSchema: pathOnlySchema(description: "Absolute path, or a path starting with ~.")
		),
		Tool(
			name: "file_list",
			description: """
				List the immediate entries of a directory inside a listable allowed folder: \
				name, type, size, and modification time, sorted by name. Not recursive; \
				symbolic links are reported, not followed. At most 1000 entries are \
				returned; `truncated` is true when more exist.
				""",
			inputSchema: pathOnlySchema(description: "Absolute directory path, or a path starting with ~.")
		),
		Tool(
			name: "file_read",
			description: """
				Read a UTF-8 text file inside an allowed folder. Returns the selected lines \
				and the total line count. Files larger than 10 MiB or not valid UTF-8 are \
				refused (isError), and so are files with more than one hard link unless the \
				policy allows reading them. Files whose contents are not on this Mac, such as \
				iCloud Drive files that have not been downloaded, are refused with \
				`notDownloaded`; they are not downloaded automatically.
				""",
			inputSchema: .object([
				"type": .string("object"),
				"properties": .object([
					"path": .object([
						"type": .string("string"),
						"description": .string("Absolute file path, or a path starting with ~.")
					]),
					"offset": .object([
						"type": .string("integer"),
						"description": .string("First line to return, 1-based. Defaults to 1.")
					]),
					"limit": .object([
						"type": .string("integer"),
						"description": .string("Number of lines to return. Defaults to and capped at 2000.")
					])
				]),
				"required": .array([.string("path")])
			])
		),
		Tool(
			name: "file_write",
			description: """
				Write UTF-8 text to a file inside a folder whose policy allows the operation. \
				`create` makes a new file (refused if the path exists) and creates missing parent \
				directories where `create` is allowed; `overwrite` replaces an existing regular file; \
				`append` adds to the end of an existing regular file. Content larger than 10 MiB \
				is refused (isError).
				""",
			inputSchema: .object([
				"type": .string("object"),
				"properties": .object([
					"path": .object([
						"type": .string("string"),
						"description": .string("Absolute file path, or a path starting with ~.")
					]),
					"operation": .object([
						"type": .string("string"),
						"enum": .array([.string("create"), .string("overwrite"), .string("append")]),
						"description": .string("Which write to perform.")
					]),
					"content": .object([
						"type": .string("string"),
						"description": .string("UTF-8 text to write.")
					])
				]),
				"required": .array([.string("path"), .string("operation"), .string("content")])
			])
		),
		Tool(
			name: "file_delete",
			description: """
				Delete a regular file inside a folder whose policy allows `delete`. The file is \
				moved to the Trash by default; `permanent` removes it for good and is refused \
				unless the policy turns on permanent deletion. Directories and symbolic links are \
				refused (isError).
				""",
			inputSchema: .object([
				"type": .string("object"),
				"properties": .object([
					"path": .object([
						"type": .string("string"),
						"description": .string("Absolute file path, or a path starting with ~.")
					]),
					"permanent": .object([
						"type": .string("boolean"),
						"description": .string("Remove the file instead of moving it to the Trash. Defaults to false.")
					])
				]),
				"required": .array([.string("path")])
			])
		),
		Tool(
			name: "file_move",
			description: """
				Move or rename a regular file within the same volume. The source folder's policy must \
				allow `delete` and `move`; the destination folder's must allow `create` and `move`, plus \
				`overwrite` when a file already exists there (it is replaced). Missing parent directories \
				are created where `create` is allowed. No size limit. Directories, symbolic links, \
				files with more than one hard link, and renames that only change letter case on a \
				case-insensitive volume are refused (isError).
				""",
			inputSchema: .object([
				"type": .string("object"),
				"properties": .object([
					"path": .object([
						"type": .string("string"),
						"description": .string("Absolute path of the file to move, or a path starting with ~.")
					]),
					"destination": .object([
						"type": .string("string"),
						"description": .string("Absolute path of the new file, including its name, or a path starting with ~.")
					])
				]),
				"required": .array([.string("path"), .string("destination")])
			])
		)
	]

	/// 只有一個必填 `path` 參數的 schema。
	private static func pathOnlySchema(description: String) -> Value {
		.object([
			"type": .string("object"),
			"properties": .object([
				"path": .object([
					"type": .string("string"),
					"description": .string(description)
				])
			]),
			"required": .array([.string("path")])
		])
	}
}
