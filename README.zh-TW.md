# rex-files-sidecar

給 [Rex](https://www.superlogical.com/rex) 終端機用的右側檔案欄。按 **`ctrl+b` 放開再按 `e`**，
分頁右邊就會開出 [yazi](https://yazi-rs.github.io) 檔案管理員，顯示你目前所在的資料夾。再按一次就關掉。

> 非官方專案：不是 Rex 的開發商 Superlogical 製作，也沒有得到他們的背書，與他們無關。

[English](README.md) · [給 AI coding agent 的說明](AGENTS.md)

```
┌──────────────────────────────────────┬────────────────────┐
│ ~/project $ git status               │ ~/project          │
│ On branch main                       │   docs/            │
│ nothing to commit                    │   src/             │
│ ~/project $ █                        │   tests/           │
│                                      │   README.md        │
│                                      │   package.json     │
│          你原本的 pane（70%）          │  yazi 檔案欄（30%） │
└──────────────────────────────────────┴────────────────────┘
```

- **一個鍵，開關切換**：分頁裡沒有檔案欄就開，有就關。在哪個 pane 按都可以，包括檔案欄自己。
- **從你在的地方開始**：yazi 會開在你按鍵的那個 pane 所在的資料夾。
- **整個分頁的高度**：分頁已經切成好幾格時，檔案欄還是貼著整個分頁的右邊，從頂到底。
- **每個分頁各一個**：每個分頁有自己的檔案欄；連續快速按也不會開出兩個。
- **安裝很謹慎**：`--dry-run` 會先列出所有會做的事。寫入任何東西之前，會先在私人暫存資料夾把所有檢查做完；
  通過之後才先備份、再在你的 Rex 設定檔加一個有標記的區塊。`uninstall.sh` 會把設定檔還原到跟安裝前逐位元組相同
  （唯一例外：原檔最後沒有換行時，會多一個換行）。

## 需求

| | 測試過的版本 | 說明 |
|---|---|---|
| Rex | 1.0.1（API revision 31） | `rex` 指令要在 PATH 裡 |
| yazi | 26.5.6 | 沒裝的話，檔案欄裡會告訴你怎麼裝 |
| macOS | 有測試 | Linux 還沒測過 |
| bash、awk、jq | 系統內建版本 | `jq` 只有跑測試時需要 |

## 安裝

```sh
git clone https://github.com/YCHung1998/rex-files-sidecar.git rex-files-sidecar
cd rex-files-sidecar
scripts/install.sh --dry-run    # 先看會改什麼，這一步不會改任何東西
scripts/install.sh              # 安裝，並讓 Rex 重新載入設定
```

裝好後按 `ctrl+b`，放開，再按 `e`。也可以從 Rex 的指令面板執行 **Files: Toggle Sidebar**。

選項：

| 選項 | 作用 |
|---|---|
| `--config PATH` | 改另一個設定檔（預設 `$REX_CONFIG`，沒設的話是 `~/.config/rex/init.lua`） |
| `--no-reload` | 最後不執行 `rex config reload` |
| `--dry-run` | 只印出會改什麼，然後停止 |
| `--replace-block` | 就算區塊被手改過（或是比較新的版本寫的），也直接覆蓋 |

快捷鍵預設是 `ctrl+b>e`，要換的話寫在設定行裡（見[設定](#設定)）。

要更新時，再跑一次 `scripts/install.sh` 就好：它會原地改寫自己的區塊（區塊內容永遠一樣）、絕不碰你的設定行，也不會多加一個區塊。
舊版本寫的區塊會直接升級（見[相容性](#相容性)）。如果區塊被手改過、或是比較新的版本寫的，它會停下來、什麼都不改（結束碼 1，加 `--dry-run` 也一樣）。
先用 `--dry-run --replace-block` 看差異，把想保留的設定自己搬到設定行，再加 `--replace-block` 跑一次。

結束碼：`0` 完成；`1` 失敗，你的設定檔和外掛都沒被改；`2` 用法錯誤；`3` 已經裝好，但 `rex config reload`
失敗（請自己執行一次）；`4` 寫到一半失敗，訊息會告訴你要把哪一份備份複製回去。兩支腳本都拒絕用 root 執行，也拒絕處理 Windows 換行（CRLF）或 `rex-files-sidecar` 標記損壞的設定檔。

### 關於 `ctrl+b`

綁了 `ctrl+b>e` 之後，`ctrl+b` 會變成組合鍵的開頭，單獨按 `ctrl+b` 就送不到 shell 了
（shell 裡它是游標往左一格）。如果你的設定檔還沒處理這件事，`install.sh` 會印出一行設定，
加上去之後連按兩次 `ctrl+b` 就等於送出一次：

```lua
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })
```

或者在區塊上方寫 `rex_files_sidecar = { key = "cmd+shift+e" }`，改綁一個沒有前綴的鍵。

## 移除

```sh
scripts/uninstall.sh --dry-run
scripts/uninstall.sh
```

會先備份設定檔，再刪掉安裝時複製的外掛檔案（刪完資料夾變空的話也一起刪；你自己放的其他檔案會留著），
接著刪掉設定檔裡的區塊，Rex 有在跑的話就讓它重新載入。你的 `rex_files_sidecar = { ... }` 設定行會保留。
設定檔刪完區塊後如果什麼都不剩，就直接刪掉這個檔案（如果它是捷徑／symlink，就改成清空它指向的檔案）。

## 安裝會改什麼

兩件事，外加一份備份和需要的資料夾：

1. 把 `plugin/init.lua` 複製到 `~/.config/rex/plugins/rex-files-sidecar/init.lua`。
2. 在 `~/.config/rex/init.lua` 最後面加上這個區塊（已經有的話就原地改寫）：

   ```lua
   -- >>> rex-files-sidecar >>>
   -- Managed by rex-files-sidecar (scripts/install.sh); scripts/uninstall.sh removes it.
   -- Settings go in a rex_files_sidecar = { ... } line above this block, not in it.
   -- A broken plugin only logs a warning here; the rest of this file still loads.
   do
     local ok, err = pcall(function()
       dofile("/absolute/path/to/.config/rex/plugins/rex-files-sidecar/init.lua").setup(rex_files_sidecar or { key = "ctrl+b>e" })
     end)
     if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
   end
   -- <<< rex-files-sidecar <<<
   ```

3. 備份：`~/.local/state/rex-files-sidecar/backups/init.lua.<日期>-<時間>.<亂數>`（有設 `$XDG_STATE_HOME` 就放在那底下）。
   備份放在設定檔資料夾以外，所以不會跑進 dotfiles repo。備份是設定檔的完整副本，用不到的可以自己刪。

寫入任何東西之前，會在私人暫存資料夾用 `rex config check` 檢查兩樣東西：你目前的設定檔，以及加上區塊之後的設定檔
（這時外掛不包 `pcall` 載入，有錯才看得到；而且必須剛好多註冊一個動作）。任何一項失敗就什麼都不寫。
（這些檢查會執行你設定檔裡的 Lua，跟 Rex 本身載入時一樣。）
正式環境讀的是安裝時複製過去的那一份，所以你改原始碼不會影響正在用的 Rex，要再跑一次安裝才會更新。

## 設定

把你的設定寫成獨立的一行，放在設定檔裡區塊的**上方**：

```lua
rex_files_sidecar = { key = "ctrl+b>e", ratio = 0.6, yazi = "/opt/homebrew/bin/yazi" }
```

有這個表的話，外掛會用它，不用區塊裡的預設值（所以要綁鍵的話記得寫 `key`）。
`install.sh` 和 `uninstall.sh` 永遠不會改區塊以外的行，所以你的設定在更新後還會在。請不要直接改區塊本身。
不認得或不合法的欄位會被忽略，並在 Rex 的 log 記警告（見[相容性](#相容性)）。欄位：

| 欄位 | 預設 | 意思 |
|---|---|---|
| `key` | 無 | 要綁的鍵，例如 `"ctrl+b>e"` |
| `ratio` | `0.7` | 原本的 pane 保留的寬度比例，剩下的給檔案欄 |
| `yazi` | `"yazi"` | yazi 程式：在你 shell 的 `PATH` 裡找，或填絕對路徑 |
| `path` | 無 | 要放到檔案欄 `PATH` 最前面的資料夾，例如 `{ "/opt/homebrew/bin" }` |
| `name` | `"files_toggle"` | 動作名稱，用來設第二組有自己快捷鍵的檔案欄（`a-z 0-9 _`） |
| `label` | `rex-files-sidecar`（有 `name` 時是 `rex-files-sidecar.<name>`；DEV 伺服器上多一段 `-dev`） | pane 標籤，必須以 `rex-files-sidecar` 開頭 |

## 開發

改程式和測試都在**另一個獨立的 Rex 伺服器**上進行，所以開發時完全不會動到你平常在用的 Rex：

```sh
make test                 # 一次跑完下面所有測試（會自己開關 DEV 伺服器）
scripts/dev.sh up         # 開 DEV 伺服器（socket、設定檔、state 都在這個資料夾裡）
scripts/dev.sh status     # 並排顯示 PROD（正式）和 DEV（開發）兩邊的狀態
# 改 plugin/init.lua，然後：
scripts/dev.sh reload
tests/smoke.sh            # 在 DEV 上跑完整流程測試，最後一項確認 PROD 沒被動到
tests/install.test.sh     # 用拋棄式的設定檔測 install.sh/uninstall.sh
scripts/dev.sh down
scripts/install.sh        # 滿意了再把新版裝進你正式的 Rex
```

Rex App 看不到 DEV 伺服器。要操作它用 `scripts/dev.sh rex ...`，要看某個 pane 的畫面用
`scripts/dev.sh rex capture -s <session> -b <block> --trim`。

## 運作原理

外掛只定義一個動作。執行時，它先列出 session 裡所有的 pane，在同一個分頁找標籤是 `rex-files-sidecar` 的那一個；
找到就用 `block.close` API 關掉。找不到的話，就問目前 pane 所在的資料夾，用 `session.view` 找出分頁最外層的 split，
在它後面加一個 `ratio = 0.7` 的 shell pane 來跑 yazi。
標籤是唯一的狀態，所以 Rex 重新載入設定或重新啟動之後，行為都一樣（Rex 重啟後還原出來的檔案欄會變成一般的 shell，快捷鍵照樣能把它關掉）。

## 安全性

- **先確認你要裝的是什麼**：`install.sh` 會用 `rex config check` 執行這份 checkout 裡的 Lua，之後 Rex 每次啟動都會用你的權限載入它。
  請從專案自己的頁面（https://github.com/YCHung1998/rex-files-sidecar）clone，並用 `git rev-parse HEAD` 對照頁面上列的 commit 或 release。不放心的話，`plugin/init.lua` 大約 250 行，可以先讀過。
- **不用 root，也不連網**：兩支腳本拒絕用 root 執行，不會連到任何網路；外掛只呼叫 Rex 自己的 API。
- **檔案欄就是 yazi**：yazi 的預覽器和開啟程式，會對你瀏覽的檔案執行其他程式。這是 yazi 本身的行為，由你的 yazi 設定決定。
- **關閉時靠標籤認 pane**：按下快捷鍵時，會關掉同一個分頁裡標籤是 `rex-files-sidecar`（有自訂 `name` 的話是
  `rex-files-sidecar.<name>`）的 pane，並結束裡面跑的程式。標籤一定以 `rex-files-sidecar` 開頭，所以絕不會碰到 Rex 自己用的標籤
  （例如每個一般 pane 的 `shell`）。如果別的 pane 用其他方式拿到這個標籤（你自己設的，或切 pane 時被複製），也會被關：
  CLI 的 `rex split` 不會複製標籤；Rex App 裡切 pane 會不會複製，還沒有驗證過。
- 發現漏洞時，請用 repo 頁面上的「Report a vulnerability」按鈕（GitHub 的私下漏洞回報）私下告知，不要開公開的 issue。

## 相容性

以下這些保持穩定，更新時不會讓你意外：

- **你的設定行一直有效**：每個版本都讀 `rex_files_sidecar = { ... }`。版本不認得的欄位（例如給新版用的）會被忽略，
  並在 Rex 的 log 記一則警告。型別錯誤、或值違反 Rex 1.0.1 已知規則的欄位（`name`：只能用 `a-z 0-9 _`，其他字元會換成 `_`；
  `label`：必須以 `rex-files-sidecar` 開頭，後面只能用 `A-Z a-z 0-9 - _ .`，最多 64 個字，確保關得掉、也不會誤關別的 pane；`path`：非空的清單），會改用預設值。這些都不會讓外掛載入失敗。由 Rex 自己檢查的有：快捷鍵（Rex 看不懂的鍵是設定錯誤，
  `rex config check` 會回報，install.sh 寫入前會先跑這個檢查），以及新版 Rex 可能加的其他規則（那時按快捷鍵會顯示 Rex 的錯誤訊息）。
  欄位將來如果改名，舊名稱繼續有效。
- **更新認得舊的安裝**：區塊裡有格式編號（`-- rex-files-sidecar block format: N`）。`install.sh` 遇到「跟某個舊版本寫出來的
  一模一樣」的區塊（0.3.x 起），會直接升級、不用問；你手改過的區塊不動；比自己*新*的版本寫的區塊也不動，並明說是新版寫的，
  不會誤報成「被手改過」。
- **任何版本都能移除任何版本**：兩行標記 `-- >>> rex-files-sidecar >>>`／`-- <<< rex-files-sidecar <<<`、外掛路徑
  `<設定資料夾>/plugins/rex-files-sidecar/init.lua`、設定名稱 `rex_files_sidecar`、動作名稱 `files_toggle`，
  除非升主版本號，否則不會改。
- **Rex 版本**：在 Rex 1.0.1（API revision 31）測試。你的 Rex 回報其他 revision 時，`install.sh` 會印一則提醒，但照樣安裝。
  外掛用到的 Rex API 不存在或失敗時，會改用替代做法（例如改成切開目前的 pane，而不是整個分頁），或說明該怎麼做，而不是直接壞掉。
- **版本號**遵守語意化版本：修補版只修 bug；次版本加新東西、不破壞上面這些；只有主版本可以改上面任何一項，
  而且 CHANGELOG 會寫清楚怎麼搬。

`tests/fixtures/` 存著各個已發布版本實際寫出來的設定檔；每次跑測試都會確認目前版本能把它們升級、也能移除。

## 限制

- 只在 macOS + Rex 1.0.1 上測過。這裡依賴的 Rex 行為是實際觀察得到的，不是來自公開的 API 文件，之後的版本可能會變。
- 遠端主機上的 session（`rex -S`）還沒測過。
- 檔案欄只有 30% 寬，yazi 的三欄版面會比較擠。
- Rex App 看不到 DEV 伺服器。

## 授權

MIT，見 [LICENSE](LICENSE)；第三方程式碼列在 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
