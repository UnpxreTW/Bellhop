# 檔案存取政策

`BellhopKit` 內含一組檔案工具——唯讀的 `file_stat`、`file_list`、`file_read`，與寫入的 `file_write`（新建、覆寫、附加）、`file_delete`（刪除）、`file_move`（搬移）——與其存取政策檢查。這六個工具**尚未註冊**進 MCP server，client 看不到也呼叫不到；本文件說明政策檔格式與判定規則。完整說明見原始碼 DocC（`FileAccessPolicy`、`FileAccessChecker`、`FileAccessCredentialStores`、`FileTools`）。

## 政策檔

預設位置 `~/Library/Application Support/Bellhop/file-access-policy.json`。檔不存在＝全拒；讀不到、JSON 不合法、出現未知的鍵、或路徑欄不合法＝全拒（原因碼 `policyUnavailable`）。每次工具呼叫都重新讀取。

```json
{
  "enabled": true,
  "roots": [
    { "path": "~/Documents/Notes", "listable": true, "hardLinksReadable": false, "writes": ["create", "append"] },
    { "path": "/Volumes/Shared/Reports", "listable": false }
  ],
  "denies": ["~/Documents/Notes/private"],
  "permanentDelete": false
}
```

| 欄位 | 必填 | 說明 |
|---|---|---|
| `enabled` | 是 | `false`＝全拒 |
| `roots[].path` | 是 | 可服務的資料夾；絕對路徑或以 `~` 開頭 |
| `roots[].listable` | 否（預設 `false`） | `false`＝只能對已知路徑查屬性與讀取，不能列目錄 |
| `roots[].writes` | 否（預設空） | 該 root 之下允許的寫入操作：`create`、`overwrite`、`append`、`delete`、`move` 的任意組合；空＝唯讀 |
| `roots[].hardLinksReadable` | 否（預設 `false`） | `false`＝不讀該 root 之下連結數大於 1 的檔；`true`＝照常讀取。見〈硬連結〉 |
| `denies` | 否（預設空） | 自訂的拒絕前綴；絕對路徑或以 `~` 開頭 |
| `permanentDelete` | 否（預設 `false`） | `false`＝刪除只能移到垃圾桶；`true` 才准真刪。不授權刪除本身，刪除仍要 root 列出 `delete` |

root 不存在、或為 `/`、家目錄本身、家目錄的祖先目錄時，該 root 無效（略過、不報錯）。`writes` 出現上表以外的操作名＝整份政策不合法（`policyUnavailable`）。

## 內建硬拒清單

政策檔蓋不掉；比對不分大小寫（以大小寫折疊比對，例如 `ſ` 等同 `s`）、先做 Unicode NFC 正規化。`denies` 的比對方式相同。

- 任一路徑段為 `.ssh`、`.gnupg`、`.aws`、`.azure`、`.kube`
- 家目錄下的 `.docker/config.json`、`.config/gh`、`.config/gcloud`、`.netrc`、`.npmrc`、`.pypirc`、`.git-credentials`、`.claude.json`、`Library/Keychains`、`Library/Application Support/com.apple.TCC`、`Library/Application Support/Bellhop`（含其下所有內容）
- 檔名符合 `.env`、`.env.*`、`*.pem`、`*.p12`、`*.pfx`、`*.p8`、`*.key`、`*.keychain`、`*.keychain-db`、`*.mobileprovision`、`id_rsa*`、`id_dsa*`、`id_ecdsa*`、`id_ed25519*`

## 判定流程

1. 政策不合法，或其中有路徑因目錄未下載而解析不了 → `policyUnavailable`；`enabled` 為 `false` → `disabled`。
2. 輸入檢查：空字串、含 NUL、相對路徑 → `invalidPath`。
3. 字面階段（不碰檔案系統）：消去 `.`、`..`、重複斜線 → 內建硬拒（`credentialStore`）→ `denies`（`userDenied`）→ 必須落在有效 root 之下（`outsideRoots`）。前綴以路徑段為單位比對；root 的比對分大小寫、先做 Unicode NFC 正規化。
4. 開啟階段：以 `O_RDONLY | O_CLOEXEC | O_NONBLOCK` 開啟，用 `F_GETPATH` 取 fd 的真實路徑（以下稱系統回報的名稱），對真實路徑重做步驟 3 的三項檢查，再以 `fstat` 判型別（`unsupportedFileType`）。一般檔另取請求路徑自己的實際名稱重做同樣三項檢查，兩個名稱都要准（見〈實際檔名〉）。之後只對這個 fd 讀取。
5. 工具層：列目錄要求 root 可列（`notListable`）；讀取的檔連結數大於 1 時，要求兩個名稱所在的每一個 root 都准（`unsupportedFileType`，見〈硬連結〉）；讀取上限 10 MiB（`tooLarge`）、內容須在本機（`notDownloaded`，見〈未下載的檔〉）、須為 UTF-8（`notText`）；其餘系統呼叫失敗 → `ioError`。

### 實際檔名

檔案系統可能把不同寫法視為同名：不分大小寫的磁碟卷上 `notes.md` 與 `NOTES.md` 是同一個檔，Unicode 組合形與分解形也是。項目已存在時，政策比對的是它在檔案系統上的實際名稱，不只是請求的寫法：

- 讀取比對兩個名稱，兩個都要准：系統回報的名稱（步驟 4），以及請求路徑自己的實際名稱（解析 symlink 之後，父目錄的真實路徑接上目錄裡的檔名，並確認它就是已開啟的那個檔）。檔案有硬連結時，前者可能是同一個檔的另一個名稱；沒有硬連結時兩者相同。兩個名稱的授權不同時取較嚴的一側。目錄只有一個名稱，只比對前者。
- 寫入、刪除、搬移以父目錄的真實路徑接上檔名：先以請求的檔名判一次，再到目錄裡找出該項目的實際檔名判一次，兩次都要准。目標還不存在時只有請求的檔名可判。
- 判不出實際檔名 → `ioError`：列不出目錄、在目錄裡找不到該項目，或同時有好幾個名稱符合。讀取連結數為 1 的檔時，取不到目錄裡的檔名仍可讀，改用解析後路徑的檔名；該路徑上已不是開啟的那個檔時同樣回 `ioError`。

分大小寫的磁碟卷上，只差大小寫的兩個名稱是兩個檔，各照自己的 root 判。

## 硬連結

同一個檔案可以有多條路徑（硬連結），判定只看得到請求的那一條，以及系統回報的名稱（見〈實際檔名〉）。root 之內的檔若另有一條路徑在 root 之外、在 `denies` 之下或在內建硬拒清單內，讀它就等於讀到那個位置的內容；判定流程不追查其他路徑在哪裡。

所以 `file_read` 預設拒絕連結數大於 1 的一般檔（`unsupportedFileType`），連結數取自已開啟的 fd。要讀這種檔，在該 root 加上 `"hardLinksReadable": true`：

- 只作用在該 root。請求路徑的實際名稱與系統回報的名稱（見〈實際檔名〉）所在的每一個 root 都要是 `true` 才准，與 `listable`、`writes` 的重疊規則同一方向。
- 打開之後，`denies` 與內建硬拒清單仍只比對上述兩個名稱，不追查其他路徑，擋不住經由硬連結讀到的內容。只對內容來源可信的資料夾打開。
- `file_stat` 與 `file_list` 不回傳檔案內容，不受此欄影響。
- `append` 與 `file_move` 不看此欄，連結數大於 1 的檔一律拒絕附加與搬移。

缺省值與未加入此欄之前的行為不同：原本讀得到的硬連結檔，沒寫這一欄的政策檔會改為拒讀。

## 未下載的檔

iCloud 雲碟的檔可能只在本機留下檔名與屬性，內容還沒下載。讀這種檔時系統會先下載，讀取要等下載結束才返回，可能停很久。

唯讀工具（`file_stat`、`file_list`、`file_read`）在整個呼叫期間不讓系統下載：

- `file_read` 遇到內容不在本機的檔 → `notDownloaded`，不讀、也不代為下載。先在 Finder 或以 `brctl download` 下載，再呼叫一次。超過 10 MiB 的檔仍先回 `tooLarge`。
- `file_stat` 只用到屬性，未下載的檔照常回傳；大小是完整內容的大小。`download_state` 是 `downloaded`（內容在本機，一般的本機項目也是）、`downloading`（系統正在下載）或 `notDownloaded`，查這個狀態不會觸發下載。內容不在本機（`downloading` 或 `notDownloaded`）而系統記著下載錯誤時另有 `download_error`（錯誤網域與代碼），可能是更早一次留下的。
- 目錄的內容不在本機時，列出它或存取它底下的項目 → `notDownloaded`，不會回傳空清單。
- 政策檔的 `roots` 或 `denies` 有任何一條經過這種目錄時，解析不出真實路徑，每次呼叫都拒絕（`policyUnavailable`），直到該目錄下載為止。只略過那一條會讓指到別處的 `denies` 失效，或讓較嚴的 root 不參與判定。

`file_write`、`file_delete`、`file_move` 不會自己關掉下載。程序本身已設成不下載時，政策的路徑解析不了同樣拒絕（`policyUnavailable`）。

## 寫入授權

寫入判定沿用上節步驟 1–3（政策、輸入、內建硬拒、`denies`、root），再要求路徑所在的每一個 root 的 `writes` 都列出該操作；任一個沒列 → `notWritable`。重疊的 root 之間取較嚴的一側，與 `listable` 的重疊規則同一方向（任一個 root 不可列，該處即不可列）；只有有效（存在）的 root 參與這項比較，不存在的 root 不算。內建硬拒清單與 `denies` 對寫入同樣生效，以政策檔所在目錄或其下為目標的寫入一律拒絕。

判定只看目標路徑本身與它的祖先，不看它底下的內容。刪除或搬移一個目錄會牽動其下所有項目（包括被拒的位置、或屬於較嚴 root 的位置）；目標本身是政策檔所在目錄的上層時，也會牽動政策檔；對目錄做這兩種操作的工具須另行逐項判定或直接拒絕。`file_delete` 與 `file_move` 採直接拒絕。

`move` 除了來源與目的兩端都要列出 `move`，另要求來源端可 `delete`、目的端可 `create`；目的已有同名項目時目的端另需 `overwrite`。

## 寫入工具（`file_write`）

`file_write` 參數為 `path`、`operation`（`create`、`overwrite`、`append` 之一）、`content`（UTF-8 文字，單次最多 10 MiB，超過 → `tooLarge`；附加不限檔案總大小）。`operation` 不是這三種、或缺 `content` 時直接回錯，不寫稽核紀錄。

1. 字面階段照〈寫入授權〉判定。
2. 開啟父目錄，以它的真實路徑（`F_GETPATH`）接上檔名，再判一次；目標已存在時另以實際檔名判（見〈實際檔名〉）。`create` 時父目錄不存在，就往上找到存在的那一層，其下缺的每一層目錄都要准 `create` 才會在執行時建立（權限 0755）；`overwrite` 與 `append` 的父目錄不存在 → `ioError`。
3. 目標現況（不追蹤 symlink）：`create` 的目標已存在（含 symlink）→ `ioError`；`overwrite`、`append` 的目標不存在 → `ioError`，不是一般檔（目錄、symlink 等）→ `unsupportedFileType`；`append` 的目標連結數大於 1 → `unsupportedFileType`（附加會寫進同一個 inode，它可能另有一條在 root 之外的路徑）。
4. 寫允許紀錄；寫不進去 → `ioError`，檔案系統不動。
5. 執行，只以父目錄的 fd 為起點：
   - 建立缺的目錄時，每一層以 `O_NOFOLLOW` 開啟並確認真實路徑。
   - 換上或附加之前，再以目錄 fd 的真實路徑與目標此刻的實際檔名判一次；root 與 `denies` 也重新解析一次，新舊兩份都要准。`file_delete` 與 `file_move` 的重判相同。重新解析在建立缺的目錄之前做，原本不存在的 root 不因本次呼叫建出它的位置就變成有效。
   - `create`：內容寫進同目錄的暫存檔，以 `renameatx_np` 的 `RENAME_EXCL` 換上，目標在判定之後才出現也不會被蓋掉。
   - `overwrite`：內容寫進同目錄的暫存檔（沿用既有檔的 rwx 權限位元，不沿用 setuid、setgid、sticky），以 `RENAME_SWAP` 換上，目標在判定之後消失也不會變成新建；換下的不是剛才重判的那個一般檔時換回去並回 `unsupportedFileType`（換回失敗則兩個名字都不動、回 `ioError`）；換上之後刪不掉舊檔，仍算覆寫成功，舊內容留在暫存檔名下。
   - `append`：以 `O_APPEND | O_NOFOLLOW` 開啟，再確認一次是剛才重判的那個檔、連結數為 1 的一般檔、且真實路徑准 `append`，才寫。

步驟 5 失敗時暫存檔會刪除，但已建立的目錄不回收。附加在寫到一半失敗時，已寫進的部分不回收。

## 刪除工具

`file_delete` 參數為 `path` 與選填的 `permanent`（預設 `false`；缺少或不是布林時同 `false`）。只收一般檔，目錄與 symlink 一律拒絕。

1. 照〈寫入工具（`file_write`）〉步驟 1–2 判定 `delete`；父目錄不存在 → `ioError`。
2. 目標現況（不追蹤 symlink）：不存在 → `ioError`；不是一般檔 → `unsupportedFileType`。連結數不限：刪除只移除這一個名字。
3. `permanent` 為 `true` 而政策的 `permanentDelete` 不是 `true` → `permanentDeleteDisabled`，檔案不動、也不會改成移到垃圾桶。
4. 寫允許紀錄；寫不進去 → `ioError`，檔案系統不動。
5. 執行之前，以父目錄 fd 的真實路徑與目標此刻的實際檔名再判一次，並確認目標仍是一般檔。
   - 預設：移到系統垃圾桶。失敗（例如該磁碟卷沒有垃圾桶）→ `ioError`，不會改成真刪。系統的垃圾桶介面只收路徑，最後一次判定與實際移動之間仍有極短的空窗；移動之後確認原本的檔案已不在原處，仍在 → `ioError`。
   - `permanent`：以父目錄 fd 為起點 `unlinkat`。

## 搬移工具

`file_move` 參數為 `path`（來源）與 `destination`（目的路徑，含檔名，不是目的資料夾）。改名是同一個資料夾內的搬移。只收連結數為 1 的一般檔，目錄與 symlink 一律拒絕；內容不經過工具，沒有大小上限。

1. 來源端照〈寫入工具（`file_write`）〉步驟 1–2 判定 `delete` 與 `move`（字面路徑與真實路徑都要准）；不存在 → `ioError`，不是一般檔或連結數大於 1 → `unsupportedFileType`（這種檔可能另有一條在 root 之外的路徑，搬進 `hardLinksReadable` 為 `true` 的 root 就讀得到那個位置的內容）。
2. 目的端照〈寫入工具（`file_write`）〉步驟 1–2 判定 `create` 與 `move`，缺的父目錄同 `create` 處理。已有同名項目時另需 `overwrite`（沒列 → `notWritable`），且該項目必須是一般檔（目錄、symlink 等 → `unsupportedFileType`）。
3. 兩端不在同一個磁碟卷 → `ioError`，不會改成複製再刪除。目的地就是來源檔本身（含經 symlink 目錄繞回原處，以及在不分大小寫的磁碟卷上只改大小寫）時不會搬移：沒列 `overwrite` → `notWritable`，有列 → `ioError`。
4. 寫允許紀錄；寫不進去 → `ioError`，檔案系統不動。
5. 執行之前，以兩端目錄 fd 的真實路徑與此刻的實際檔名各再判一次；建立缺的目錄同 `file_write`。
   - 目的地沒有同名項目：以 `renameatx_np` 的 `RENAME_EXCL` 搬移，判定之後才出現的同名項目不會被蓋掉。
   - 取代既有檔：以 `RENAME_SWAP` 對調兩個檔名，確認兩邊都是預期的一般檔之後，刪掉換到來源檔名下的舊檔（不進垃圾桶，與 `overwrite` 相同）。舊檔有極短的時間出現在來源的檔名下，別的程式若剛好在確認與刪除之間以同名檔取代它，被刪掉的會是那個新檔。
   - 搬到的不是判定時的那個檔、它在判定之後多了硬連結、或被取代的不是剛才重判的那個一般檔時，搬回去並回 `unsupportedFileType`。舊檔刪不掉時也對調回去，回 `ioError`；搬回去本身失敗同樣回 `ioError`。

步驟 5 失敗時已建立的目錄不回收。錯誤訊息裡的路徑是判定時被拒的那一端；執行階段才失敗時一律是來源路徑。

## 稽核紀錄

通過參數檢查的每次呼叫寫一行 JSON（`file_write`、`file_delete`、`file_move` 執行失敗時兩行，見下）到 `~/Library/Application Support/Bellhop/file-access-audit.jsonl`（目錄 0700、檔案 0600、附加寫入），欄位為 `time`、`tool`、`requested_path`、`real_path`（取得了才有）、`result`、`reason`；`file_move` 另有 `requested_destination` 與 `real_destination`（取得了才有），兩個路徑記在同一行。`file_read` 與 `file_stat` 的 `real_path` 在允許時是請求路徑自己的實際名稱，`file_stat` 回傳給 client 的也是它；其中一個名稱沒通過判定而拒絕時，是那個名稱；判不出請求路徑的實際名稱、或型別不收時是系統回報的名稱；其他拒絕（例如 `tooLarge`）同樣是請求路徑的實際名稱。不記檔案內容與列出的檔名。紀錄寫不進去時，該次呼叫改判拒絕（`ioError`）。唯讀工具在存取之後記錄；`file_write`、`file_delete`、`file_move` 在動檔案系統之前記錄，記完之後執行才失敗時，會再記一行同路徑的拒絕（原因碼照失敗處）。
