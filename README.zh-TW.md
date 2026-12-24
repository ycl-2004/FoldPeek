<p align="center">
  <img src="FoldPeekApp/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" alt="FoldPeek 圖示" width="120" height="120">
</p>

<h1 align="center">FoldPeek</h1>

<p align="center">
  <strong>直接在 Finder 快速查看中，把資料夾瀏覽成唯讀的紙本索引。</strong>
</p>

<p align="center">
  <a href="https://github.com/ycl-2004/FoldPeek/releases/latest"><img src="https://img.shields.io/github/v/release/ycl-2004/FoldPeek?label=release&amp;color=111111" alt="最新版本"></a>
  <a href="https://github.com/ycl-2004/FoldPeek/releases"><img src="https://img.shields.io/github/downloads/ycl-2004/FoldPeek/total?label=downloads&amp;color=111111" alt="累計下載"></a>
  <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?logo=apple&amp;logoColor=white" alt="macOS 13.0 或以上版本">
  <img src="https://img.shields.io/badge/Mac-Universal%202-111111?logo=apple&amp;logoColor=white" alt="支援 Apple Silicon 與 Intel 的通用 App">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%C2%B7%20AppKit-F05138?logo=swift&amp;logoColor=white" alt="以 SwiftUI 與 AppKit 開發">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-111111" alt="MIT 授權條款"></a>
</p>

<p align="center">
  <a href="https://github.com/ycl-2004/FoldPeek/releases/latest/download/FoldPeek.zip"><strong>⬇ 下載 macOS 版</strong></a>
  ·
  <a href="https://github.com/ycl-2004/FoldPeek/releases">所有版本</a>
  ·
  <a href="#功能">功能</a>
  ·
  <a href="#隱私權與安全性">隱私權與安全性</a>
  ·
  <a href="#從原始碼建置">從原始碼建置</a>
  ·
  <a href="#授權">授權</a>
  ·
  <a href="README.md">English</a>
</p>

在 Finder 選取一個資料夾，按下**空白鍵**。FoldPeek 會把原本單調的資料夾預覽，換成有上限、可展開的索引，旁邊的檢視器則能顯示文字、程式碼、Markdown、表格、PDF、Word 文件、圖片、聲音與影片。你可以排序和篩選索引、走進子資料夾再回來，也能把檔案拷貝或拖曳出去。這一切都在「快速查看」裡完成，不需要另外開著一個檔案管理視窗。

FoldPeek 不會更動它所顯示的資料夾。它不發出網路要求、不執行外部工具，也沒有任何刪除、重新命名或移動檔案的指令。主 App 唯一的用途，是說明如何啟用「快速查看」延伸功能。

> **發布狀態：** 公開的 Universal 2 版本採 ad-hoc 簽署，未經 Apple 公證，因此第一次打開時 macOS 會要求你明確表示信任。它支援 Apple Silicon 與 Intel Mac；完整原始碼可供檢視，也可以自行建置。

## 快速開始

1. **[下載 `FoldPeek.zip`](https://github.com/ycl-2004/FoldPeek/releases/latest/download/FoldPeek.zip)** 並解壓縮。
2. 將 `FoldPeek.app` 移到 `/Applications`。
3. 清除隔離標記——公開版本是 ad-hoc 簽署，未經公證：

   ```bash
   xattr -dr com.apple.quarantine /Applications/FoldPeek.app
   ```

4. 在系統設定中找到**快速查看**延伸功能的列表，啟用 **FoldPeek**。FoldPeek App 裡有一個按鈕可以帶你前往系統設定。

   | macOS | 列表位置 |
   | --- | --- |
   | 15 以上 | **系統設定 → 一般 → 登入項目與延伸功能 → 快速查看** |
   | 13 與 14 | **系統設定 → 隱私權與安全性 → 延伸功能 → 快速查看** |

5. 在同一個列表裡，關閉其他會預覽資料夾的延伸功能。同時啟用多個時，由 macOS 決定資料夾交給哪一個顯示。
6. 在 Finder 選取一個資料夾，按下**空白鍵**。

### 系統需求

- macOS 13.0 或以上版本
- Apple Silicon（`arm64`）或 Intel（`x86_64`）Mac
- 執行時不需要帳號、相依套件或網路連線

## 為什麼用 FoldPeek

- **留在 Finder 裡。** 不必打開另一個視窗，也不會失去原本選取的檔案，就能查看資料夾內容。
- **沒有破壞性操作。** 延伸功能只有「使用者選取的檔案」唯讀權限，程式中也沒有重新命名、刪除、移動或丟到垃圾桶的功能。拷貝檔案或把它拖出去時，原始檔案都留在原處。
- **只載入你要的內容。** 第一層立即顯示；子資料夾在你打開時才讀取，篩選也絕不會觸發目錄讀取。
- **原始碼就當原始碼處理。** 程式碼使用有上限的單趟語法掃描器；Markdown 使用行程內的惰性排版器，不經過 HTML 或文件引擎。
- **不猜測文件讀取器。** Word、RTF 與 OpenDocument 檔案都明確指定要用哪一個 AppKit 讀取器，因此沒有檔案能把自己導向 HTML 路徑。FoldPeek 讀不了的格式，由 Apple 自己的縮圖服務在另一個行程中繪製，不在這裡解析。
- **不可信的輸入都有上限。** 目錄列舉、樹狀結構大小、預覽位元組數、壓縮檔解開後的大小、圖片解碼所占的記憶體、語法上色與 Markdown 排版，在程式碼中都有硬性上限。

## 功能

介面上的文字照原樣（簡體中文）引用，並附上說明。

**資料夾索引**

- 依類型將資料夾自己的內容分組——資料夾、符號連結、文件、試算表、簡報、圖片、影片、音訊、程式碼、文字、資料、封存檔，以及其他——每組都有自己顏色的標題線。按一下標題可以收合該組。
- 列出目前有哪些群組與各組數量；這排圖例也是跳轉目標，不必捲動就能到達某一組。
- 每一列都有以類別顏色標示的副檔名標籤，圖片列則顯示縮圖；空間足夠時，後面接著修改日期與大小。
- 可以就地展開子資料夾，也可以進入它，讓它占滿索引。路徑列顯示你從所預覽的資料夾往下走到了哪裡；上一頁、下一頁與上一層都沿著它移動，不會離開該資料夾。
- 依名稱篩選所有已讀取的項目，不限層級，並顯示符合項目所在的路徑。
- 資料夾裡有 readme 時先顯示它，否則顯示第一個 FoldPeek 能呈現的檔案。
- 符號連結會列為項目，但絕不跟隨。

其餘設定都在篩選欄旁的選項按鈕（**显示选项**）裡：

| 設定 | 選項 |
| --- | --- |
| 排序方式 | 名稱（**按名称**）、修改日期（**按修改日期**）、大小（**按大小**）或類型（**按种类**）；遞增或遞減 |
| 資料夾排在前面（**文件夹排在前面**） | 開或關，作用於展開的資料夾內 |
| 隱藏檔案（**显示隐藏文件**） | 關或開 |
| 文字大小（**文字大小**） | 75 % 到 200 % |
| 列高（**行高**） | 緊湊、標準或寬鬆 |
| 整棵樹 | 展開所有資料夾（**展开全部文件夹**）、收合所有資料夾（**折叠全部文件夹**） |

**檔案檢視器**

- 顯示類型、大小、修改日期與路徑；標題徽章使用該項目的類別顏色。
- **文字**：支援 UTF-8、UTF-16、UTF-32，以及 GB 18030、Big5 等常見的舊編碼；不是 UTF-8 時，會在檔案資訊旁標明編碼。超過上限的 `.log` 檔從結尾顯示，其他檔案從開頭顯示。
- **程式碼**：有行號、縮排輔助線、語法顏色與括號深度顏色，涵蓋 35 種語言與設定檔格式。HTML 以原始碼顯示，絕不算繪成網頁。
- **Markdown**：以安全的子集排版，包括 front matter、標題、清單與待辦清單、表格、引文、強調、刪除線、分隔線，以及圍欄或縮排程式碼。連結只顯示文字，圖片顯示帶有說明的占位標記，HTML 標籤維持原樣；三者都不會載入任何東西。
- **CSV 與 TSV**：顯示成有格線的表格，可切換到原始文字。欄位照原樣顯示，不解讀數字、日期或公式。
- **Excel 活頁簿**（`.xlsx`、`.xlsm`）：顯示成有格線的表格，每張工作表一個分頁；若檔案附有頁面圖片，可在圖片與資料之間切換。公式顯示檔案所儲存的結果，沒有結果時顯示公式本身，絕不重新計算。
- **PDF**：透過 PDFKit 顯示所有頁面，連結已停用，點按不會打開瀏覽器。上鎖的 PDF 會直接拒絕，不詢問密碼。
- **Word**（`.doc`、`.docx`）、RTF 與 OpenDocument：把文字重新排版到紙面上，保留結構，捨棄文件自己的字體、連結與圖片。
- **圖片**：透過 ImageIO 解碼，最長邊不超過 2,048 px。動畫顯示第一格，並註明總格數。
- **聲音與影片**：使用 Apple 的內嵌播放器。按下播放才會開始，選取其他檔案就會停止。
- **二進位屬性列表**：寫成 XML 顯示。
- **Pages、Keynote、Numbers 與部分 Office 檔案**：顯示檔案內原本就附帶的首頁圖片，在行程內讀取，不使用文件解析器。
- **其他格式**——PowerPoint、舊版 Office、SVG、macOS 無法播放的影音——顯示 Apple 縮圖服務所畫的圖片；這需要一項指名的沙盒例外，列在[下方](#隱私權與安全性)。取不到圖片時，SVG 改以原始碼顯示，其他檔案則由面板說明原因。

**操作**

- 在一列上按右鍵，選單提供：**进入此文件夹**（進入此資料夾）、**打开**（打開）、**打开方式**（打開方式）、**在访达中显示**（在 Finder 中顯示）、**拷贝**（拷貝檔案）、**拷贝名称**（拷貝名稱）與 **拷贝路径**（拷貝路徑）。
- 把一列拖出面板，會在放下的位置拷貝一份檔案。面板不接受拖入。
- 按兩下與 **Return** 只會打開文件。指令檔、安裝程式、磁碟映像檔、封存檔、含巨集的 Office 檔案與未知類型都會被拒絕並說明原因，因為一時手滑不該啟動程式；右鍵選單的**打开**仍可打開它們。符號連結與 Finder 替身一律不打開。
- 打開檔案與在 Finder 中顯示，都是向 macOS 提出要求，由 macOS 決定沙盒中的「快速查看」面板能不能這麼做；遭拒時索引下方會說明原因，檔案仍可拷貝或拖出。

**紙張介面**

- 固定的奶油色紙張、酒紅色識別色、丹寧藍結構線、襯線內文與等寬字體的技術細節。
- 「快速查看」面板內的索引與內容窗格可以調整寬度。
- 刻意固定使用淺色配色，不隨深色模式改變。

### 滑鼠與鍵盤

| 操作 | 效果 |
| --- | --- |
| 按一下資料夾列 | 展開或收合 |
| 按兩下資料夾，或按 **Return** | 進入資料夾 |
| 按兩下文件，或按 **Return** | 用預設的 App 打開 |
| **⌘[** · **⌘]** · **⌘↑** | 上一頁 · 下一頁 · 上一層資料夾 |
| **⌘F** | 移到篩選欄 |
| 在篩選欄按 **Return** 或 **↓** | 移到列表 |
| **Esc** | 清除篩選；在列表中且沒有篩選時，關閉面板 |
| 在列表中按 **⌘C** | 拷貝選取的檔案 |

**空白鍵**仍由「快速查看」處理，按下會關閉面板。

## 運作方式

```text
Finder 選取項目
      │
      ▼
「快速查看」延伸功能
      │
      ├── 有上限的單層目錄列舉
      ├── 展開時才讀取的索引 + 記憶體內篩選
      └── 所選檔案的有上限預覽 + 檔案資訊
```

延伸功能只登記 `public.folder`、`public.directory` 與 `public.volume`，因此可以預覽資料夾與已掛載的卷宗。檔案與子資料夾是在最初的預覽要求之後才讀取，所以預覽面板存在期間它會保留 security-scoped 存取權，面板消失後就釋放。

## 隱私權與安全性

FoldPeek 沒有帳號、分析、廣告、遙測或更新服務，執行時也不存取網路。它不儲存資料夾列表、檔名、路徑或預覽過的內容。它只在面板之間記住七項顯示設定：排序依據、排序方向、資料夾排在前面、隱藏檔案、文字大小、列高，以及分隔線的位置，全都存放在延伸功能自己的沙盒容器裡。

儲存庫中的 entitlements 刻意維持精簡：

| 目標 | Entitlement | 用途 |
| --- | --- | --- |
| 主 App | `com.apple.security.app-sandbox` | 在 App Sandbox 中執行 |
| 「快速查看」延伸功能 | `com.apple.security.app-sandbox` | 在 App Sandbox 中執行 |
| 「快速查看」延伸功能 | `com.apple.security.files.user-selected.read-only` | 讀取你所預覽的內容；不能寫入 |
| 「快速查看」延伸功能 | `com.apple.security.temporary-exception.mach-lookup.global-name` | 只連到 `com.apple.quicklook.ThumbnailsAgent` 這一項服務，由它繪製 FoldPeek 讀不了的頁面 |

以下是你可能會碰到的上限，全都固定，並由原始碼強制執行：

| 項目 | 上限 |
| --- | ---: |
| 每個資料夾列出的項目 | 2,000 |
| 目前資料夾總共讀取的項目 | 20,000 |
| 目前資料夾之下的展開深度 | 8 層 |
| 每個檔案讀取的文字 | 256 KB |
| 表格的列數、欄數與每格字元數 | 400 × 32 × 240 |
| 每本活頁簿的工作表 | 64 |
| 可接受的圖片檔 | 64 MB |
| 解碼後的圖片邊長 | 2,048 px |
| 可接受的 PDF 檔 | 512 MB |
| 可接受的 Word／RTF／OpenDocument 檔 | 32 MB |
| 文件排版的字元數 | 400,000 |
| 可接受的二進位屬性列表 | 16 MB |
| 語法上色或 Markdown 排版的字元數 | 200,000 |
| 系統頁面繪製 | 512 MB、8 秒 |

項目總數與深度的上限，每進入一個資料夾就重新計算。有內容沒列出或沒顯示時，索引與檢視器都會說明。[`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md#bounds) 有完整的上限列表與各自對應的常數；[`docs/SECURITY_AUDIT.md`](docs/SECURITY_AUDIT.md) 說明信任邊界、實際具備的能力、驗證清單與剩餘風險。

## 下載

[最新版本](https://github.com/ycl-2004/FoldPeek/releases/latest)附有兩個檔案：

| 檔案 | 用途 |
| --- | --- |
| `FoldPeek.zip` | 適用於 macOS 13.0 或以上版本的 ad-hoc 簽署 Universal 2 App |
| `FoldPeek.zip.sha256` | 用來驗證下載內容的 SHA-256 校驗碼 |

在同時放有這兩個檔案的資料夾中驗證：

```bash
shasum -a 256 -c FoldPeek.zip.sha256
```

## 常見問題

<details>
<summary>為什麼看到的還是另一種資料夾預覽？</summary>

可能是 FoldPeek 沒有啟用，也可能是另一個資料夾預覽延伸功能同時開著。請在「快速查看」延伸功能的列表中檢查這兩件事；列表位置見[快速開始](#快速開始)。

</details>

<details>
<summary>為什麼篩選不到我還沒打開的資料夾裡的檔案？</summary>

篩選刻意只涵蓋已讀取的項目。按鍵絕不會走訪整棵目錄樹，因此篩選不會繞過深度與項目上限，也不會造成意料之外的磁碟活動。**展开全部文件夹**（展開所有資料夾）會先在這些上限之內把整棵樹讀進來。

</details>

<details>
<summary>為什麼方向鍵會切換 Finder 的選取項目，而不是在索引中移動？</summary>

「快速查看」把方向鍵留給 Finder，用來切換 Finder 選取的項目。只有鍵盤焦點在索引的列表中時，方向鍵才會在索引裡移動。

</details>

<details>
<summary>如何解除安裝 FoldPeek？</summary>

在「快速查看」延伸功能的列表中關閉 **FoldPeek**，再把 `FoldPeek.app` 移到垃圾桶。FoldPeek 不會安裝輔助程式、LaunchAgent 或登入項目。留下的只有 macOS 為 App 與延伸功能各建立的一個沙盒容器，後者存有顯示設定。若要一併移除，請將 `~/Library/Containers` 中的 `com.yichenlin.foldpeek` 與 `com.yichenlin.foldpeek.preview` 移到垃圾桶；Finder 可能會以 App 的名稱顯示它們。

</details>

<details>
<summary>可以把建置好的版本傳給別人嗎？</summary>

請分享[最新版本](https://github.com/ycl-2004/FoldPeek/releases/latest)的 zip，並附上以簡體中文撰寫的 [`INSTALL.md`](INSTALL.md)。這個版本採 ad-hoc 簽署且未經公證，收件者必須明確信任它，並在打開前清除 macOS 的隔離標記。

</details>

## 從原始碼建置

<details>
<summary>需求、建置驗證、測試與簽署說明</summary>

需求：

- Xcode 16 或以上版本，因為專案的目標直接以資料夾為單位
- 執行單元測試需要 macOS 14.0 或以上版本；App 本身可在 macOS 13.0 執行
- 不使用 Swift Package Manager 相依套件
- 共用的專案沒有設定 Apple Developer Team

打開 `FoldPeek.xcodeproj`，選擇 `FoldPeek` scheme 和 **My Mac**，然後建置或執行。如果 Xcode 要求簽署設定，請選擇自己的 Team，或使用下方不簽署的驗證指令。

在沒有簽署身分的情況下驗證 Release 建置：

```bash
xcodebuild -project FoldPeek.xcodeproj \
  -scheme FoldPeek \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/FoldPeekDerivedData \
  SYMROOT=/tmp/FoldPeekBuild \
  OBJROOT=/tmp/FoldPeekIntermediates \
  CODE_SIGNING_ALLOWED=NO \
  build
```

執行單元測試，過程中不會啟動 App：

```bash
xcodebuild test -project FoldPeek.xcodeproj \
  -scheme FoldPeekTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/FoldPeekDerivedData \
  SYMROOT=/tmp/FoldPeekBuild \
  OBJROOT=/tmp/FoldPeekIntermediates \
  CODE_SIGNING_ALLOWED=NO
```

`scripts/package.sh` 是手動封裝指令檔。它會執行乾淨的 Universal 2 Release 建置，移除偵錯符號，以儲存庫中的 entitlements 重新簽署主 App 與延伸功能，結果與本文件所述不完全相符就拒絕繼續，最後寫出 `dist/FoldPeek.zip` 與 `dist/FoldPeek.zip.sha256`。各項檢查列在 [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md#packaging)。

</details>

## 專案結構

- `FoldPeekApp/` — 以 SwiftUI 撰寫、只有一頁說明的主 App，以及它的 entitlements 與視覺素材。
- `FoldPeekPreviewExtension/` — 「快速查看」控制器、索引、操作、設定，以及所有預覽畫面。
- `Shared/` — 檔案格式、有上限的目錄與檔案讀取，以及 ZIP、XML、CSV、屬性列表與活頁簿讀取器。
- `FoldPeekTests/` — 上面兩個資料夾的單元測試。
- `FoldPeek.xcodeproj/` — 含三個目標的 Xcode 專案。
- `docs/DEVELOPMENT.md` — 架構、不變條件、上限、驗證與封裝。
- `docs/SECURITY_AUDIT.md` — 目前的信任邊界、能力與剩餘風險。
- `scripts/package.sh` — 供直接分享用的手動 ad-hoc 封裝指令檔。
- `artwork/` — 用來產生 App 圖示的原始美術素材。

## 版本與發布

`FoldPeek.xcodeproj/project.pbxproj` 中的 `MARKETING_VERSION` 與 `CURRENT_PROJECT_VERSION` 是所有目標版本號的唯一來源。原始碼的版本是 `2.0 (build 2)`；已安裝的版本可以在 FoldPeek App 中查看。

公開版本使用三段式標籤（2.0 版是 `v2.0.0`），附上檔名固定的 `FoldPeek.zip` 與 `FoldPeek.zip.sha256`，並明確寫出簽署與公證狀態。

## 已知限制

- ad-hoc 版本未經 Apple 公證，在其他 Mac 上需要手動信任。
- 篩選只涵蓋目前預覽面板中已讀取的項目。
- 紙張配色刻意維持淺色，不隨深色模式改變。
- 介面只有簡體中文，不隨 Mac 的語言設定改變；檔案類型、日期、大小等由 macOS 提供的文字也是簡體中文。
- 活頁簿會顯示數值、日期與百分比；其他數字格式、圖表與儲存格樣式不會重現。
- 動畫圖片只顯示第一格。
- 封存檔只會列為檔案，不顯示其中的內容。
- 所有上限都是固定值，無法在介面中更改。
- 沒有 CI 工作流程；測試與封裝指令檔都需手動執行。

## 未來方向

以下兩項目前都還不存在：

- **預覽封存檔的內容**，例如 ZIP 檔，不必先解壓縮。
- **圖示或格狀檢視**，作為索引列表之外的另一種呈現方式。

## 授權

FoldPeek 著作權所有 © 2026 YC，依 [MIT 授權條款](LICENSE)發布。
