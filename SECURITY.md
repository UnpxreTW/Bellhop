# Security Policy

## Reporting a vulnerability

請將安全問題以 email 回報至 **mail@unpxre.me**，**不要**開公開 issue。我會盡快回覆並協調修補與揭露時程。

## Security model

Bellhop 以**啟動它的使用者權限**運行，透過 `osascript` 對 Terminal.app 發 Apple Event、透過 `screencapture` 讀取螢幕。目前的工具面：

- `terminal_open`、`terminal_run`——可執行任意 shell 命令。這在設計上等同**任意程式執行**——這正是「終端機控制」功能本身，不是缺陷。
- `terminal_list_windows`——唯讀列舉視窗 id、標題與忙碌狀態。
- `screen_capture`——把螢幕內容截圖存檔（需 macOS Screen Recording 權限）；對畫面上的機敏資訊是一條讀取路徑。
- `window_list`、`window_layout_list`——唯讀列舉跨 App 視窗與已存 layout。視窗**標題**需宿主已授 Screen Recording 權限才讀得到；標題可能含機敏資訊（文件名、網頁標題），是一條讀取路徑。
- `window_save_layout`——把視窗幾何快照（含 app 名與視窗標題）寫進 `~/Library/Application Support/Bellhop/layouts/`；屬本機狀態檔、不外傳。

檔案工具與其存取政策模組已在 library 內，但尚未註冊為工具，不構成上列以外的讀寫路徑：

- `file_stat`、`file_list`、`file_read`——唯讀：查屬性、列單層目錄、讀 UTF-8 文字。
- `file_write`——寫入：新建、覆寫、附加 UTF-8 文字。註冊之後就是一條寫入路徑，被誘導的呼叫端可以改掉政策允許位置內的檔案內容。
- `file_delete`——刪除一般檔：預設移到垃圾桶，政策的 `permanentDelete` 為 `true` 時可以永久刪除。
- `file_move`——搬移或改名一般檔；政策准許時會取代目的地的既有檔，被取代的檔不進垃圾桶。

這些工具只能存取政策檔（`~/Library/Application Support/Bellhop/file-access-policy.json`）列出的 root；政策檔不存在或不合法＝全拒。憑證類位置有一份依路徑比對、政策蓋不掉的內建硬拒清單；root 開啟 `hardLinksReadable` 時，這份清單擋不住經由硬連結讀到的內容。寫入、刪除、搬移另須該 root 的 `writes` 逐項列出操作，缺省為唯讀。允許的結果要先寫進稽核紀錄才回給呼叫端，寫不進去就改判拒絕；寫入、刪除、搬移則在動檔案系統之前記錄，記不進去就不執行。拒絕的紀錄盡力寫入。政策格式與判定規則見 [`docs/file-access-policy.md`](docs/file-access-policy.md)。

因此使用上請注意：

- **只把 Bellhop 註冊給你信任的 MCP client。** 一個會讀取不受信任內容（例如 connected folder 內的檔案、網頁、郵件）的 agent，可能被注入的指示誘導去呼叫這些工具。
- Bellhop **不**暴露 `run_shell()` 這類泛用接口，只提供具名工具；但具名工具仍能執行命令。
- 若未來要把 Bellhop 給較不受信任的呼叫端使用，應先加上 cwd 白名單與命令 gating。

## Supported versions

專案處於 pre-1.0，僅最新發佈版本接受安全修補。
