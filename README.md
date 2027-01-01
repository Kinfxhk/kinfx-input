# KINFX Input — 香港速成・中英混打輸入法

**手機測試版：[Android](android/) · [iOS](ios/)**：九字一頁、空格翻頁、觸控選字，展開選字時取代鍵盤，毋須數字揀字。手機版共用速成字表，不依賴 librime。以下安裝包及版本號適用於桌面版。

![release](https://img.shields.io/github/v/release/Kinfxhk/kinfx-input?label=release)
![platform](https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Linux-blue)

香港繁體速成輸入法，**獨立安裝版**：下載安裝包就用得，唔使先裝小狼毫、鼠鬚管或 Fcitx。打英文唔使切換模式，候選字次序同 Windows 11 微軟速成逐頁一致。

**[☕ Buy Me a Coffee](https://buymeacoffee.com/kinfxhk)** · [GitHub Sponsors](https://github.com/sponsors/Kinfxhk)

快速示例：`vd` `1` → 好　·　`hello` `␣` → `hello `　·　`of` `⇧` → `of`　·　`openai` `␣` → `OpenAI `

![喺「繁體中文」下面加入輸入法時，會見到「KINFX 速成中英混打」](docs/assets/kinfx-input-add-source.png)

喺 macOS 系統設定加入輸入法：語言揀「繁體中文」，第一個就係「KINFX 速成中英混打」。

---

## 支援系統

| 系統 | 版本 | 架構 | 安裝檔 |
| --- | --- | --- | --- |
| **macOS** | 13 Ventura 或以上 | Apple Silicon／Intel（同一包） | `.pkg` |
| **Windows** | 10／11 | 64-bit | `.exe` |
| **Linux** | Ubuntu／Debian（IBus 1.5+、librime 1.16+） | amd64 | `.deb` |

未支援：iPhone／iPad、Android。其他 Linux 發行版只要符合上述套件版本，多數可用，但現時只提供 `.deb`。

最新版本 **v0.1.15**：[下載頁](https://github.com/Kinfxhk/kinfx-input/releases/tag/v0.1.15)

---

## 安裝

### macOS

1. 下載 [`KINFX-Input-0.1.15-macOS.pkg`](https://github.com/Kinfxhk/kinfx-input/releases/download/v0.1.15/KINFX-Input-0.1.15-macOS.pkg)。
2. 雙擊安裝。若彈出「無法打開，因為無法驗證開發者」，請**右擊圖示 → 開啟**（未簽名、未公證）。
3. 安裝完**登出再登入一次**。macOS 要把新輸入法交給系統，第一次一定要重登。
4. 系統設定 → 鍵盤 → 文字輸入 → 輸入法 → 編輯 → `+` → 中文（繁體）→「**KINFX 速成中英混打**」。

安裝位置係你個人嘅 `~/Library/Input Methods`，唔使管理員權限。

### Windows

1. 下載 [`KINFX-Input-0.1.15-Windows-x64.exe`](https://github.com/Kinfxhk/kinfx-input/releases/download/v0.1.15/KINFX-Input-0.1.15-Windows-x64.exe)。
2. **右擊 → 以系統管理員身分執行**（安裝輸入法要寫系統登錄）。
3. 完成後按 `Win + Space`，或撳工作列右下角輸入法圖示，揀「**KINFX Input**」。
4. 首次執行可能出 SmartScreen：更多資訊 → 仍要執行。

安裝會加入「中文（繁體，台灣）」語言，並接管 `Ctrl + Shift` 熱鍵（同微軟速成習慣一致）。卸載時會自動還原你原本嘅熱鍵。

### Linux（amd64）

```sh
sudo apt install ./kinfx-input_0.1.15_amd64.deb
ibus restart
```

然後：設定 → 鍵盤 → 輸入來源 → `+` → 中文（台灣）→「**KINFX Input**」。毋須自行安裝 Rime 方案。

---

## 五分鐘上手

先約定兩個寫法：

- `␣` ＝ 空白鍵
- `⇧` ＝ **左邊 Shift 單按一下**（唔好同其他鍵一齊按）

### 1. 打中文字：兩碼 + 數字

速成＝頭尾兩碼，再按數字揀字。

- `vd` → 候選「好 她 妹 …」→ `1` → **好**
- `ab` `1` → **明**
- `k` `1` → **大**（一個碼都可以）
- `o` `1` → **人**

### 2. 打中文詞：繼續打第三、四碼

- `vdhk` `1` → **好笑**
- `vdvd` `1` → **好好**

接得上就出詞；接唔上，系統會自動保留已經打出嘅字，再繼續。

### 3. 翻頁揀字

有候選字時，**空白＝下一頁**（同微軟速成一樣）。`-`、`=`、`←`、`→` 一樣可以翻頁。
想打真正嘅空格，等候選窗消失先按。

### 4. 打英文：直接打，按空白

唔使轉模式，直接打英文詞，按空白就上屏，仲會自動加一個空格：

- `hello` `␣` → `hello `
- `startup` `␣` → `startup `
- `hello world` `␣` → `hello world `

常用品牌、網站名會自動正確大小寫：

- `openai` `␣` → `OpenAI `
- `adsense` `␣` → `AdSense `
- `iphone` `␣` → `iPhone `
- `nasa` `␣` → `NASA `

### 5. 短英文字、撞碼英文字：撳一下左 Shift

兩個字母嘅英文（of、go、hi、is、in、to…）同時係速成碼，空白只會翻中文候選。
呢個時候打完字母，撳一下**左 Shift**，就會原樣出英文字母：

- `of` `⇧` → `of`
- `go` `⇧` → `go`
- `is` `⇧` → `is`
- `dog` `⇧` → `dog`（`dog` 撞速成碼，打落去會出「來」；左 Shift 一定出字母）

左 Shift 係「逃生門」：**任何**已打嘅字母，撳一下左 Shift 都會當英文上屏，唔會出中文。

### 6. 中英夾雜：照打，唔使切換

- `vd` `hello` `␣` → `好hello `
- `hello` `␣` `vd` `1` → `hello 好`
- `vd` `1` `kinfx` `␣` → `好KINFX `

### 7. 標點：預設半形，Shift+Space 轉中文標點

- **預設半形**：`,` `.` `?` `!` `(` `)` 直接出 ASCII，打 code、網址、英文句子最安全。
- **要中文標點** `，。？！「」『』《》`：按 **Shift + 空白** 轉「全形」，再打標點。再按一次返半形（狀態會記住）。
- 英文詞後面嘅標點永遠保持半形：`hello` `,` → `hello,`，唔會變 `hello，`。

### 8. 要打大段英文：Ctrl+Space

`Ctrl + Space` 或 `Ctrl + Shift` 切換中／英模式（caret 旁邊顯示「中」或「英」）。英文模式下所有鍵原樣輸出；再按一次返中文。

### 9. 睇提示決定撳空白定 Shift

打字母期間，候選窗第一個字旁邊會有提示：

- 見到 `␣hello` → 撳空白會上屏英文
- 見到 `⇧of` → 撳空白只會翻頁，要撳左 Shift

唔想睇提示都冇問題：**撳左 Shift 一定出字母**。

### 10. 打錯字

`Backspace` 刪最後一個字母，唔會中途上屏中文。`Enter` 直接上屏，`Esc` 取消（已頂出嘅中文照樣上屏）。

---

## 幾時可以直接打到按空白？三條規則

1. **英文詞 3 個字母或以上，而且喺內置詞表** → 一路打完成個詞，撳空白 = 上屏英文＋一個空格。
2. **有中文候選／中文常用詞保留緊** → 撳空白 = 翻頁（同微軟速成一樣）。
3. **唔肯定** → 睇候選窗提示（`␣` 定 `⇧`），或者直接撳左 Shift。

補充兩點，解釋大部分「點解唔同想像」嘅情況：

- **兩個字母嘅英文詞**（of、go、hi、is、in、to、we、he、on、it、no…）全部當速成碼，空白只會翻頁 → 用左 Shift。
- **唔喺詞表嘅名**（公司名、產品名、內部代號）：5 個字母或以上、開頭似英文 → 多數可以直接按空白；4 個字母或以下 → 用左 Shift 最穩。

---

## 例子對照表

| 你想打 | 你撳 | 出嚟 | 說明 |
| --- | --- | --- | --- |
| 好 | `vd` `1` | 好 | 兩碼 + 數字 |
| 明 | `ab` `1` | 明 | 同上 |
| 好笑 | `vdhk` `1` | 好笑 | 常用詞 |
| 第二頁揀字 | `vd` `␣` `2` | 槳 | 空白翻頁，再按數字 |
| hello | `hello` `␣` | `hello ` | 3 字母以上，空白上屏＋空格 |
| hello world | `hello world` `␣` | `hello world ` | 成句都可以 |
| OpenAI | `openai` `␣` | `OpenAI ` | 品牌自動大小寫 |
| AdSense | `adsense` `␣` | `AdSense ` | 同上 |
| of | `of` `⇧` | `of` | 2 字母，空白只會翻頁 |
| dog | `dog` `⇧` | `dog` | 撞速成碼，左 Shift 出字母 |
| 你好混合 | `vd` `hello` `␣` | `好hello ` | 中英夾雜 |
| hello 好 | `hello` `␣` `vd` `1` | `hello 好` | 英文後接中文 |
| 網址 | `https://kinfx.hk` `␣` | `https://kinfx.hk ` | 符號全部 ASCII |
| email | `kinfx@gmail.com` `␣` | `KINFX@gmail.com ` | 品牌名自動大寫 |
| 中文逗號 | `Shift+空白` `vd` `1` `,` | `好，` | 全形模式 |
| 半形逗號 | `vd` `1` `,` | `好,` | 預設半形 |
| 聯想詞 | `vd` `1` `Shift+2` | 好的 | 揀完字用 Shift+數字揀下一個詞 |

---

## 未解決／要留意嘅情況

以下係已知限制，唔係 bug；每一項都有解決方法。

1. **兩個字母嘅英文詞**（of、to、is、go、hi、in、on、at、be、we、he、it、my、no、up、ok…）
   空白一定會翻頁 → 用左 Shift。

2. **同速成碼撞嘅常用英文詞**（內置 362 個，例如 dog、give、sure、john、mark、gif、girl、door、hard、harm、dove）
   打落去會出中文 → 用左 Shift，一定出原字母。

3. **唔喺詞表嘅短名**（4 個字母或以下），或者開頭唔似英文（`qwx`、`zztop`）
   打落去可能出中文，或者停留在輸入狀態、空白冇反應 → 用左 Shift。

4. **3 個字母以上嘅常用英文字會優先過中文**
   例如 `the` 有中文候選「水」、`and` 有「日子」，但撳空白會出英文 `the `、`and `。
   要嗰個中文字，請按**數字**揀，唔好撳空白。

5. **單一大寫字母＋符號／數字**
   單字母一定當速成碼：`C++` → `金++`、`v1.2` → `女.2`。
   解法：先按 `Ctrl+Space` 轉英文模式再打，或者打完整個詞（`hello` `,` 冇問題）。

6. **即時自動完成嘅輸入框**（瀏覽器網址列、終端機、搜尋建議）
   會見到中文遲一兩個按鍵先上屏——呢個係「延遲頂字」嘅設計代價，打正常輸入框唔會察覺。

7. **Windows 嘅 Alt+Shift** 交返系統（切換鍵盤／語言），唔係中英切換。中英切換用 `Ctrl+Space`／`Ctrl+Shift`。

8. **未簽名**：macOS 首次要右擊開啟；Windows 會出 SmartScreen 提示。程式唔連網、唔收集輸入內容。

9. **iOS／Android 未有**（見下方平台狀態）。

---

## 按鍵一覽

| 按鍵 | 作用 |
| --- | --- |
| 字母 | 打速成碼；同時用作英文 |
| `1`–`9` | 揀候選字（中文） |
| `Shift` + `1`–`9` | 揀聯想詞 |
| `␣` 空白 | 有候選＝翻頁；英文詞＝上屏英文＋空格；冇候選＝空格 |
| 左 `Shift` 單按 | 把已打嘅字母當英文上屏 |
| `Ctrl` + `Space`／`Ctrl` + `Shift` | 中英模式切換（macOS／Linux 亦可用 `Alt+Shift`） |
| `Shift` + `Space` | 半形／全形（中文標點） |
| `-` `=` `←` `→` | 翻頁 |
| `Enter` | 上屏 |
| `Esc` | 取消（已頂出嘅中文照上屏） |
| `Backspace` | 刪一個字母 |
| `Ctrl` + `.` | 全形時強制 ASCII 標點（少用） |

---

## 設定

全部用「KINFX Input 設定」視窗改，改動即時生效，**毋須編輯任何 yaml／lua**。
（macOS：輸入法選單 → 設定；Windows：開始菜單 → KINFX Input 設定；Linux：輸入來源旁邊嘅設定按鈕。）

| 設定 | 選項 | 幾時改 |
| --- | --- | --- |
| 每頁候選數 | 9 個（預設）／5 個 | 螢幕細、想少啲字 |
| 英文詞後按空白 | 安全詞上屏（預設）／只限長詞／關閉 | 唔想英文搶走中文 |
| 聯想詞 | 開啟（預設）／關閉 | 唔想選字後彈詞 |
| 選字後按空白 | 翻頁（預設，Windows 做法）／輸入空格 | 慣咗打完字即刻打空格 |
| 常用詞前綴 | 熱門（預設）／全部／關閉 | 想多啲詞候選 |
| 未輸入時按左 Shift | 不動作（預設）／臨時英文 | 想撳 Shift 即轉英文 |
| 短碼離開焦點 | 保留英文字母（預設）／上屏首選字 | 切視窗時嘅行為 |
| 預編輯顯示 | 字母（預設）／字根 | 想睇速成字根 |
| 選字表 | 直排（預設）／橫排 | 排版喜好 |

---

## 同 KINFX IME（Rime 方案包）嘅分別

本 repo 係獨立直裝版外殼（Windows TSF／macOS IMK／Linux IBus）；核心引擎由 [KINFX IME](https://github.com/Kinfxhk/kinfx-ime) 統一維護，經 `scripts/sync-engine.py` 同步過嚟。兩邊共用同一套引擎、詞庫同中英混打行為。

| | **KINFX Input**（本 repo） | **KINFX IME**（方案包） |
| --- | --- | --- |
| 安裝 | 直接下載安裝包 | 先裝小狼毫／鼠鬚管／Fcitx，再裝方案 |
| 引擎 | 內嵌 librime，隨安裝包 | 用宿主提供嘅 librime |
| 設定 | 設定視窗，即時生效 | 編輯 yaml／lua |
| 適合 | 想裝完即用、唔想搞設定檔 | 已用開 Rime、想統一管理 |

---

## 平台狀態

| 平台 | 系統 API | 狀態 |
| --- | --- | --- |
| macOS | Input Method Kit | 已推出（免費開源） |
| Windows | TSF | 已推出（免費開源） |
| Linux | IBus（amd64） | 已推出（免費開源） |
| Android | IME | 測試版（[Release APK](https://github.com/Kinfxhk/kinfx-input/releases/tag/mobile-v0.1.12)） |
| iPad／iOS | Keyboard Extension | App Store 版 |

---

## 常見問題

**裝完打唔到字？**
macOS 要登出再登入，並喺系統設定加入「KINFX 速成中英混打」；Windows 要喺 `Win+Space` 揀返 KINFX Input；Linux 要 `ibus restart` 再加輸入來源。

**打中文點解彈咗英文？**
3 個字母以上嘅常用英文字會優先（見「未解決」第 4 點）。下次按數字揀字，或者喺設定把「英文詞後按空白」改做「只限長詞」。

**打英文點解出咗中文？**
撳一下左 Shift，或者 `Ctrl+Space` 轉英文模式。

**點解逗號係半形？**
預設半形（打 code 安全）。要中文標點按 `Shift+Space` 轉全形。

**候選字次序同微軟速成唔同？**
兩個字母嘅次序同 Windows 11 微軟速成逐頁對照；港字（㗎、嘅、𠻹、𨋢 等）排喺微軟候選之後，唔會打亂原有位置。

---

## 開發

```sh
python3 scripts/sync-engine.py --from-dir ../kinfx-ime   # 同步引擎
mac/build.sh selftest                                    # macOS 引擎自測
```

引擎、詞庫、Lua 喺 `engine/`；三個平台嘅殼分別喺 `mac/`、`windows/`、`linux/`。

授權：MIT（內嵌 librime 為 BSD-3-Clause；詞庫授權見 `engine/licenses/`）。
