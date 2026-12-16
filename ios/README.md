# KINFX 速成 · iOS

在設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤加入 KINFX 速成。毋須完整取用。密碼欄等由 iOS 改用系統鍵盤。

- 候選每頁九字；空格、左右掃翻頁。上掃展開，下掃收起。Enter 保留英文原碼。
- 選字後顯示完整關聯字庫的候選，空格翻頁。閒置時點齒輪進入設定頁，選主題或開啟數字列（預設關閉，原鍵不縮小）。旁邊按鈕收起整個鍵盤。App 試打及系統鍵盤獨立儲存，請在實際鍵盤設定。
- 長按刪除，左移 36 / 96 pt 加速，移回減速。長按空格移游標；系統鍵盤上下按可讀取的換行符定位，非螢幕自動折行。
- 輕觸地球笑臉切換中英，長按開 Emoji。長按逗號或句號滑選符號，按住 ?123 滑選一次。雙擊 Shift 鎖定大寫。

在 ios/ 以 `xcodegen generate` 產生 Xcode 專案，選 KinQuick scheme 及本機開發團隊。引擎測試：`swiftc Shared/Quick.swift Shared/Emoji.swift Tests/main.swift -o build/check && build/check`（先建立 build 目錄）。Typing UI 測試以數字列關閉開始。SystemCheck 需在模擬器先啟用鍵盤。

單碼候選尾可揀小寫或大寫英文；輸入 `vd` 後，右下鍵顯示原碼並可直接輸出，空格仍然翻頁。長按逗號／句號滑選標點。鍵盤設定提供英文提示、數字列及九款主題（包括 Terminal、Nord、Solar）。
