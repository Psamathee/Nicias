<p align="center">
  <a href="#zh">中文</a> | <a href="#en">English</a>
</p>

<a name="zh"></a>

# Nicias

Nicias 是一个用 Swift / AppKit 编写的原生 macOS 效率启动器与节点图 workflow 工作台。

它受 Alfred 的快捷面板与 workflow 理念启发，但这是一个完全独立实现的项目（靠指使AI干活儿)。

- 菜单栏常驻（无 Dock 图标），`⌥Space` 唤出主面板
- 原生输入框 + 可扩展结果列表 + 右侧预览区
- 自定义默认搜索结果，支持 Bing、Google、百度、DuckDuckGo、自定义网址和本地文件
- 内置计算器
- 内置 Apple Music 音乐库（默认 `⌃⌘↩`，可更改或关闭）
- 可视化节点图工作台：热键触发、关键词触发、Shell / 包内脚本、截图 / Apple Music 动作、剪贴板 / 通知 / 朗读 / 打开链接 / 面板结果
- `.nicias` 单文件 workflow 包：双击打开、内置解压、自定义文件图标
- [Nicias 图标](NiciasSource/Artwork/IconPreview.png)将卷轴和羽毛笔合成字母 N。应用使用墨灰底，`.nicias` 归档使用纸白底、墨灰卷轴和浅色羽毛笔。

## 环境与构建

- macOS 13 或更高版本
- Apple Silicon（构建脚本目标为 `arm64-apple-macos13.0`；Intel 机器可自行修改 `scripts/build.sh` 的目标架构）
- Xcode Command Line Tools，需 Swift 6.2 或更高版本。应用和图标工具均使用 Swift 6 语言模式及完整并发检查。
- 导入附录的源码包需要 Nicias 1.1.7 或更新版本、本机 Rust 工具链和 Xcode 命令行工具。普通工作流无需安装 Rust。

```bash
./scripts/release.sh
```

脚本通过 Image I/O 生成两套图标。离线自测、签名校验和压缩包解压复验全部通过后，才替换发布目录。

构建产物为 `release/Nicias.app`。默认使用临时签名（ad hoc），重新构建后 macOS 可能要求重新授予辅助功能、屏幕录制或自动化权限。已有代码签名证书时，可将 `NICIAS_SIGN_IDENTITY` 设为钥匙串中固定的签名身份，后续各次构建沿用同一身份。若上个发布包已用证书签名，脚本会在缺少该设置时停止，避免意外切回临时签名。

## 首次使用

1. 打开 `Nicias.app`，按 `⌥Space` 唤出主面板。
2. 输入 `wb` / `工作台` 打开工作台，点击「导入…」导入附带的 `.nicias` 包，或新建空白 workflow 自行搭建。
3. 在 workflow 的「编辑环境变量」里填入自己的 API 密钥 / 服务地址（所有密钥都只保存在该 workflow 包内）。
4. 按需授予权限：
   - **辅助功能**：选中文字输入、双击修饰键触发、自动粘贴
   - **屏幕录制**：工作流里的截图动作
   - **自动化 → 音乐**：播放音乐库歌曲、Apple Music 动作卡片

## 主面板功能

- **空面板**：只有输入框和「打开工作台」条目。
- **默认搜索** 初始顺序为 Bing、Google、本地文件。打开「设置 → 默认结果」，在第一行选「预设 → 百度」，点击「保存」即可将百度设为首选。可逐行开关、上下移动、添加或移除网站，也可以编辑名称和搜索网址。用 `{query}` 表示搜索词，例如 `https://www.baidu.com/s?wd={query}`。
- **内置功能** 打开「设置 → 通用」可分别开关音乐库、计算器和文件搜索，或修改主面板和音乐库的快捷键。清除快捷键后仍可从菜单打开。工作流动作与快捷键在工作台单独设置。
- **`find 关键词`**：直接搜索本地文件。
- **内置计算器**：输入 `1+2*3`、`(1+2)^2`、`sqrt(16)`、`50%`、`log(8, 2)` 等表达式，结果置顶显示，`↵` 复制，`⇧↵` 预览；也支持 `=42` 强制计算。
- **音乐库（默认 `⌃⌘↩`）**：
  - 本地音乐库按「专辑 → 歌曲」层级展示；
  - 命中艺人列出该艺人全部专辑（折叠，`⇧` 展开全部歌曲）；命中歌曲自动展开对应专辑并显示匹配歌曲；只命中专辑时保持折叠；
  - 右侧显示大封面、艺人、专辑、时长、曲目、专辑曲目数、格式等信息；
  - 多碟专辑按碟号和曲号排列。回车播放时优先复用已有的专辑队列，使用 Assistant 的上一首和下一首可跨碟切歌。
  - 索引只存在内存中，不写数据库或缓存文件，不读取音频本体。
- **面板排版**：结果条目支持 Markdown 富标题、内联 SF Symbol、`subtitle1 / subtitle2 = 65 : 10 : 25` 布局、两行截断、`⇧` 展开完整内容，以及右侧深色半透明 WebKit 预览窗。

## 工作台

- 节点图画布支持拖动卡片、端口拖线、缩放（`⌘+ / ⌘- / ⌘0`）、框选 / 多选、复制 / 剪切 / 粘贴 / 创建副本，跨 workflow 粘贴时自动复制引用的包内资源。
- 卡片分五大类：**热键触发**（全局快捷键、双击修饰键、唤出对话框、空面板快捷动作、未匹配输入回退）、**关键词触发**、**脚本执行**（Shell / 包内脚本）、**动作**（截图、Apple Music）、**结果**（显示到面板、复制到剪贴板、通知、说话、打开链接）。
- 每张卡片可自定义 SF Symbol icon。
- 连线可设置输入来源（上游内容、剪贴板文本 / 图片、macOS 选中文字、固定文本、空内容）与任意多个键值参数。
- 每个 workflow 有独立的固定环境变量；脚本通过 `$A`（上游内容）、`$K`（连线键值对 JSON 字典）和 `$KEY` 读取。
- 左下 Terminal 日志盘可用于查看运行日志与开启 Debug 详细日志。

## `.nicias` 资源包

- 每个 workflow 是 `~/Library/Application Support/Nicias/Workflows/<UUID>.nicias/` 目录包，包含 `workflow.json`、可选 `icon.png`、`scripts/`、`resources/`、`bin/`。
- 单文件归档只解压一次。Nicias 将解压后的整个包移入工作流目录，直接在这里执行 `./bin/` 和 `./scripts/` 中的程序。解释型脚本保存后下次运行生效。修改 Rust 源码需要重新编译。原始压缩包可移走，无需重复导入。
- 直接导入一个已展开的旧版文件夹会创建独立副本，保留原文件夹。
- 「导出…」会生成单个 `.nicias` 文件（zip 格式），并把自定义图标写入文件。
- 从访达将一个或多个 `.nicias` 拖到工作台，看到数量提示后松开。混选会忽略其他文件和本次重复的路径。编译中追加拖入的文件会排队导入。
- 双击 `.nicias` 会由 Nicias 打开并导入到工作台；Finder 右键「打开方式」也可以选择 macOS 自带的「归档实用工具」解压。
- 菜单栏「解压 .nicias 归档…」或工作台「解压…」按钮可以把 `.nicias` 展开为同名文件夹。
- 导出时，「导出值」未勾选的环境变量只保留变量名，值会被清空。

## 附带 workflow（`附录/`）

以下 `.nicias` 包随仓库附带，导入后即可在工作台查看、修改和导出。**所有包内的环境变量值均为空**，首次使用请到工作台 → 对应 workflow →「编辑环境变量」填入自己的密钥。

### `Assistant.nicias`

- `⌃P`：播放 / 暂停音乐
- `⌃K`：上一首
- `⌃L`：下一首
- `⌃X`：读取当前选中的文字，用 Rust 版 `trim_txt` 整理连续空行与中英文间距，然后复制到剪贴板（这样可以快捷实现“只粘贴文本”的功能）
- 无需环境变量；Rust 源码在包内 `scripts/Trans_Trim.rs`

### `Capture and OCR.nicias`

- `⌃2`：框选截图 → 腾讯云 OCR（`Accurate`）→ 复制结果并显示通知
- 关键词 `oot`：框选截图 → 腾讯云 OCR（`Fast`）→ 复制并通知
- 关键词 `ooe`：框选截图 → 腾讯云 OCR（`Sheets` 表格）→ 复制并通知
- `⌃3`：框选截图 → 本地 macOS Vision OCR → 复制并通知
- 环境变量：`TC_SecretId`、`TC_SecretKey`（均为空，需要填写自己的腾讯云密钥）
- Rust 源码在包内 `scripts/Trans_TencentOCR.rs`、`scripts/Trans_VisionOCR.rs`

这两个识别程序属于工作流。Nicias 运行 Shell 卡片中保存的命令，`$A` 为截图路径，`$K` 为连线参数。更新应用不会重编译工作流内的程序。

### `DeepSeek Translation.nicias`

- 选中文字后双击左 `Option`：调用 DeepSeek 翻译并给出解释，在面板中展示结果
- 环境变量：`DS_API`（为空，需要填写自己的 DeepSeek API Key）
- Rust 源码在包内 `scripts/Trans_Deepseek.rs`

### `Mydict Translation.nicias`

- 关键词 `en` / `de` / `la`：分别查询牛津高阶英汉、Duden 德英、SPQR 拉英词典，结果在面板中分组展示
- `⌃Z`：打开无前缀输入框，停顿 0.5 秒后查询全部词典；无结果时用 DeepSeek 兜底解释
- 环境变量：`HOST_ADDR`（MyDict 服务地址）、`MYDICT_KEY`（MyDict Token）、`DS_API`（兜底 DeepSeek Key），三者均为空
- Rust 源码在包内 `scripts/Trans_MyDict.rs`
- 说明：要实现这个功能，需要自己在一个服务器上搭建好poxenstuaio/mydict的服务，然后导入牛津英汉、杜登德英词典等等，可以实现英汉、德英、拉英的翻译。

### Rust 源码包

附录四个包只分发工作流配置、Rust 源码和编译清单。导入时核实来源并点「信任并编译」，每批确认一次。底栏显示导入进度，可以取消。每个包独立安装，编译失败不会添加该工作流，已成功安装的其他包会保留。仅解压不会编译。

在 `scripts/rust-build.json` 中用源码文件名指定 `bin/` 下的输出名。例如：

```json
{
  "Trans_VisionOCR.rs": ["local_ocr"],
  "Trans_TencentOCR.rs": ["tencent_ocr"]
}
```

- 清单和源码都放在 `scripts/` 下，可通过「添加资源…」加入。每份源码可以对应多个文件名，最多共 32 个输出。只支持可由 `rustc --edition 2021 -O` 独立编译的程序，不运行 Cargo、安装脚本或自定义构建命令。编译时不会执行成品。
- 工作流直接使用 `./bin/local_ocr` 等原路径。源码包导出时排除生成的 `bin/`。若其中有未声明的文件，导出会停止并提示。旧包没有清单时继续沿用原来的导入和导出方式。
- 旧工作流若要保留本机配置并改用源码分发，可解压同名新版归档，把其中的 `rust-build.json` 通过「添加资源…」加入旧工作流，再导出。每次重新导入都创建独立的安装目录。
- 点击工作台垃圾桶会显示待删除的工作流及本机路径。确认后立即永久删除该目录，包含配置和密钥。外部的原始归档保持不变。

## 权限与隐私

在 Nicias 设置 → 权限中查看运行版本、应用路径及授权状态。要排查截图按键，请在设置 → 通用 → 全局快捷键下展开「截图工作流快捷键」。

- 首次请求录屏使用 ScreenCaptureKit，不会截图或保存窗口列表。若系统没有弹窗或列表里没有 Nicias，在「设置 → 权限」点「重新申请」。录屏重试使用 Core Graphics，辅助功能重试会再次发起系统请求。「前往设置」只打开对应的页面。
- 录屏或辅助功能列表仍为空时，点「复制应用路径」。在系统设置点 ＋，选择 App 时按 ⇧⌘G 并粘贴路径，确认后开启对应权限。
- 在「自动化 · 音乐」点击「请求授权」可单独请求控制权限。需要时会打开「音乐」，不会播放或切歌。
- 提示需要屏幕录制权限，说明按键已触发。若系统开关已开启而应用仍显示未授权，请先彻底退出所有 Nicias 实例，再打开当前版本。仍无效时，在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中移除旧的 Nicias 条目，用加号重新添加当前应用，开启后再退出重开。
- 若显示「未注册」，检查系统和其他应用的快捷键冲突，然后点「重试注册未生效的快捷键」。同一组合键只列一次，按工作流排序决定优先级，并标明重复触发器数量。
- 使用附带的 Capture and OCR 工作流测试时，看到框选光标后按 Esc 即可取消。确认选区会运行后续 OCR 步骤，其中 `⌃2` 使用云端服务。

- 应用本体不保存任何 API 密钥，也不使用钥匙串；设置保留全局快捷键、默认搜索网址、内置功能开关、自动粘贴和开机自启动等偏好。请勿把密钥写入搜索网址。
- Workflow 的固定环境变量保存在对应 `.nicias` 包的 `workflow.json` 中；导出时请确认「导出值」开关，避免把密钥分享出去。
- 音乐库索引只存在于内存中，不生成缓存或数据库文件。
- 开机自启动通过 `~/Library/LaunchAgents/local.nicias.Nicias.login.plist` 登录项实现，可在 设置… → 通用 中开关。

## 目录结构

```
Nicias/
├── README.md
├── LICENSE
├── .gitignore
├── NiciasSource/          # 应用源码
│   ├── Sources/           # Swift 源码
│   ├── Artwork/           # 图标预览与设计说明
│   ├── Tools/             # 图标生成脚本
│   ├── build.command
│   └── Info.plist
└── 附录/                  # 附带 workflow 包
    ├── Assistant.nicias
    ├── Capture and OCR.nicias
    ├── DeepSeek Translation.nicias
    └── Mydict Translation.nicias
```

## License

MIT License，详见 [LICENSE](LICENSE)。

---

<a name="en"></a>

# Nicias (English)

Nicias is a native macOS launcher with a visual workflow editor built in Swift using AppKit.

Alfred inspired the quick panel and workflows. Nicias was built independently (with a little help from an AI I bossed around).

- Nicias lives in the menu bar and stays out of the Dock. Press `⌥Space` to open the main panel.
- Search from a native text field, expand results, and preview them on the right.
- Choose from Bing, Google, Baidu, DuckDuckGo, custom search URLs, and local files.
- Calculate expressions directly in the panel.
- Browse your Apple Music library with `⌃⌘↩`. You can change or disable this shortcut.
- Connect hotkeys and keywords to scripts, screenshots, Music controls, clipboard actions, notifications, speech, links, and panel results.
- Double-click a single-file `.nicias` package to import it, or extract it from the workbench.
- The [Nicias icons](NiciasSource/Artwork/IconPreview.png) combine a scroll and quill into the letter N. The app uses an ink-gray background. Workflow archives use a dark scroll and pale quill on paper white.

## Requirements & Build

- macOS 13 or later
- Apple Silicon (the build script targets `arm64-apple-macos13.0`; Intel users can change the target architecture in `scripts/build.sh`)
- Xcode Command Line Tools with Swift 6.2 or later. The app and icon renderer build in Swift 6 mode with complete concurrency checking.
- Importing the four bundled workflows requires Nicias 1.1.7 or later, Rust and Xcode Command Line Tools. Workflows without a Rust build manifest do not require Rust for import.

```bash
./scripts/release.sh
```

The script uses Image I/O to render the app and document icons. It runs the offline tests, verifies the app signature, then extracts the ZIP and checks the signature again. Only after all checks pass does it replace `release/`.

The app is built at `release/Nicias.app`. The default ad hoc signature can cause macOS to request permissions again after an update. To keep a consistent signing identity, set `NICIAS_SIGN_IDENTITY` to the same signing identity in your keychain for each build. If the previous release used a certificate, the script stops when this variable is missing.

## First Run

1. Open `Nicias.app` and press `⌥Space` to bring up the main panel.
2. Type `wb` or `工作台` to open the workbench. Drag packages from [Add_on](Add_on/) into the window, click **Import…**, or create a blank workflow.
3. Select a workflow and open **Edit Environment Variables** to enter any required API keys and service URLs. Nicias stores these values in the installed workflow package.
4. Grant permissions as needed.

   - **Accessibility** enables selected-text input, double-tap modifier triggers, and automatic pasting.
   - **Screen Recording** enables screenshot actions.
   - **Automation → Music** lets the library and workflow cards control Music.

## Main Panel

- **Empty panel** shows the search field and an **Open Workbench** entry.
- **Default results** start with Bing, Google, and local files. To put Baidu first, open **Settings → Default Results**, choose **Presets → Baidu** in the first row, and click **Save**. You can toggle or reorder rows, add or remove sites, and edit names and URLs. Use `{query}` for the search term, as in `https://www.baidu.com/s?wd={query}`.
- **Settings → General** lets you toggle the music library, calculator, and file search independently. You can also change or clear the panel and library shortcuts. Both remain available from the menu. Configure workflow shortcuts separately in the workbench.
- **File search** accepts `find keyword` to search local files directly.
- **Calculator** evaluates expressions such as `1+2*3`, `(1+2)^2`, `sqrt(16)`, `50%`, and `log(8, 2)`. Press `↵` to copy the top result or `⇧↵` to preview it. Start with `=` to force evaluation, as in `=42`.
- **Music library** opens with `⌃⌘↩` by default.
  - Browse tracks by album. An artist match lists all of that artist’s albums collapsed. Press `⇧` to see all tracks. A song match expands its album to show matching tracks. Albums that match only by title stay collapsed.
  - The preview shows artwork, artist, album, duration, track number, track count, and format.
  - Multi-disc albums sort by disc number, then track number. Pressing `↵` reuses the album queue when possible. The Assistant workflow’s previous and next shortcuts work across disc boundaries.
  - The index stays in memory. Indexing reads no audio data and writes no database or cache files.
- **Results** support Markdown titles, inline SF Symbols, and a 65:10:25 layout. Text is limited to two lines until you press `⇧` to expand it. A dark, translucent WebKit pane displays previews on the right.

## Workbench

- The node-graph canvas supports card dragging, port-to-port wiring, zooming (`⌘+ / ⌘- / ⌘0`), marquee / multi-selection, copy / cut / paste / duplicate, and automatically copies referenced package resources when pasting across workflows.
- Cards are grouped into five categories: **Hotkey Triggers** (global hotkey, double-tap modifier, prompt dialog, empty-panel quick action, unmatched-input fallback), **Keyword Triggers**, **Scripts** (inline Shell / bundled script), **Actions** (Screenshot, Apple Music), **Results** (show in palette, copy to clipboard, notification, speak, open URL).
- Each card can use a custom SF Symbol icon.
- Edges support configurable input sources (upstream output, clipboard text / image, macOS selected text, fixed text, empty) and arbitrary key-value parameters.
- Each workflow has isolated fixed environment variables; scripts read `$A` (upstream content), `$K` (edge key-value dict as JSON), and `$KEY`.
- The bottom-left Terminal log tray shows run logs and Debug details.

## `.nicias` Packages

- Each workflow is a directory package at `~/Library/Application Support/Nicias/Workflows/<UUID>.nicias/`, containing `workflow.json`, optional `icon.png`, `scripts/`, `resources/`, and `bin/`.
- A single-file archive is unpacked once. Nicias moves the unpacked package into the workflow directory and runs scripts and executables directly from that package. Importing an existing folder makes an independent copy to preserve the original.
- "Export…" creates a single `.nicias` file (zip format) and writes the custom icon into the file.
- Drag one or more local `.nicias` packages from Finder onto the workbench. The drop count excludes unrelated files and duplicate paths. Additional batches wait for the current import to finish.
- Double-clicking a `.nicias` file opens and imports it in Nicias; Finder's right-click "Open With" can also choose macOS's built-in Archive Utility to extract it.
- The menu bar item "Extract .nicias Archive…" or the workbench "Extract…" button unpacks a `.nicias` file into a same-named folder.
- On export, environment variables with "Export value" unchecked keep only their key, and their values are cleared.

- Click the trash icon to review the workflow name and installation path. Confirming permanently deletes that directory, including its settings and keys. The original archive stays intact.

## Bundled Workflows ([Add_on](Add_on/))

Import these four workflows to inspect, edit, or export them in the workbench. **All environment variable values are blank.** Select each workflow and click **Edit Environment Variables** to enter your own credentials.

### `Assistant.nicias`

- `⌃P`: play / pause music
- `⌃K`: previous track
- `⌃L`: next track
- `⌃X`: read the currently selected text, normalize consecutive blank lines and CJK / Latin spacing with Rust `trim_txt`, then copy to the clipboard (a quick way to achieve "paste text only")
- No environment variables; Rust source is in `scripts/Trans_Trim.rs`

### `Capture and OCR.nicias`

- `⌃2`: region screenshot → Tencent Cloud OCR (`Accurate`) → copy result and show notification
- Keyword `oot`: region screenshot → Tencent Cloud OCR (`Fast`) → copy and notify
- Keyword `ooe`: region screenshot → Tencent Cloud OCR (`Sheets` tables) → copy and notify
- `⌃3`: region screenshot → local macOS Vision OCR → copy and notify
- Environment variables: `TC_SecretId`, `TC_SecretKey` (both empty; fill in your own Tencent Cloud keys)
- Rust sources are in `scripts/Trans_TencentOCR.rs` and `scripts/Trans_VisionOCR.rs`

### `DeepSeek Translation.nicias`

- Select text, then double-tap left `Option`: calls DeepSeek for translation and explanation, showing the result in the panel
- Environment variable: `DS_API` (empty; fill in your own DeepSeek API Key)
- Rust source is in `scripts/Trans_Deepseek.rs`

### `Mydict Translation.nicias`

- Keywords `en` / `de` / `la`: query Oxford Advanced Learner's English-Chinese, Duden-Oxford German-English, and SPQR Latin-English respectively; results are grouped in the panel
- `⌃Z`: opens a prefix-less input field; after a 0.5-second pause, queries all dictionaries; if there are no results, uses DeepSeek as a fallback explanation
- Environment variables: `HOST_ADDR` (MyDict server address), `MYDICT_KEY` (MyDict token), `DS_API` (DeepSeek fallback key); all three are empty
- Rust source is in `scripts/Trans_MyDict.rs`
- Note: to use this workflow, host the `poxenstuaio/mydict` service on your own server and import dictionaries such as Oxford English-Chinese and Duden German-English; this enables English-Chinese, German-English, and Latin-English translation.

### Rust Source Packages

The four bundled archives contain only workflow configuration, Rust source files, and a build manifest. Verify the source and choose **Trust and Compile** once per batch. The bottom bar shows progress and lets you cancel. Each package installs independently. If one fails to compile, previously installed workflows remain available. Extracting an archive alone never starts a build.

The manifest at `scripts/rust-build.json` maps each source file to one or more output names in `bin/`. The OCR workflow uses this mapping.

```json
{
  "Trans_VisionOCR.rs": ["local_ocr"],
  "Trans_TencentOCR.rs": ["tencent_ocr"]
}
```

- Use **Add Resources…** to place the manifest and source files in `scripts/`. A package can declare up to 32 outputs. Each source must compile independently with `rustc --edition 2021 -O`. Nicias runs no Cargo tasks, installation scripts, custom build commands, or newly built programs during compilation.
- Workflow commands keep their existing paths, such as `./bin/local_ocr`. Exports omit the generated `bin/` directory. If it contains undeclared files, Nicias stops the export and displays a warning. Packages without a manifest retain their original import and export behavior.
- To convert an older installation while keeping its local settings, extract the matching new archive, add its `rust-build.json` to the installed workflow with **Add Resources…**, then export it. Each new import creates a separate installation directory.

## Permissions & Privacy

Open **Settings → Permissions** to check the running version, app path, and authorization status. For screenshot shortcuts, expand **Screenshot Workflow Shortcuts** under **Settings → General → Global Shortcuts**.

- **Request Again** retries a missing permission. The first Screen Recording request uses ScreenCaptureKit without taking a screenshot or saving a window list. Retries use Core Graphics. Accessibility retries send a fresh system request. **Go to Settings** only opens the relevant pane.
- **Nicias missing from the list?** Click **Copy App Path**. In the Screen Recording or Accessibility pane, click **+**, press `⇧⌘G` in the file chooser, paste the path, and confirm. Then turn on access.
- **Automation → Music** lets you request control directly. Clicking **Request Access** opens Music if needed without playing or skipping a track.
- **A Screen Recording prompt** means the shortcut worked. If the switch is already on, quit all copies of Nicias and reopen the current version. If access still fails, remove the old entry under **System Settings → Privacy & Security → Screen & System Audio Recording**. Add the current app with **+**, enable access, and restart Nicias.
- **Unregistered shortcuts** may conflict with macOS or another app. Resolve the conflict and retry registration. Each key combination appears once, with a count of duplicate triggers. Workflow order determines priority.
- **Testing Capture and OCR** is safe to cancel with `Esc` when the crosshair appears. Confirming a selection runs OCR. The `⌃2` workflow sends the selected region to Tencent Cloud.

### Stored Data

- App preferences include shortcuts, search URL templates, feature toggles, automatic pasting, and login settings. Nicias does not store API keys in app preferences or use Keychain. Keep secrets out of search URLs.
- Each installed workflow stores its environment variables in `workflow.json`. Review **Export Value** for each variable before sharing a package.
- The music index stays in memory and creates no cache or database files.
- Toggle **Launch at Login** in **Settings → General**. The login item lives at `~/Library/LaunchAgents/local.nicias.Nicias.login.plist`.

## Repository Layout

```
Nicias/
├── README.md
├── LICENSE
├── .gitignore
├── VERSION
├── scripts/               # Build and release scripts
├── NiciasSource/          # App source
│   ├── Sources/           # Swift sources
│   ├── Artwork/           # Icon previews and design notes
│   ├── Tools/             # Icon generation scripts
│   ├── build.command
│   └── Info.plist
└── Add_on/                # Bundled workflow packages
    ├── Assistant.nicias
    ├── Capture and OCR.nicias
    ├── DeepSeek Translation.nicias
    └── Mydict Translation.nicias
```

## License

MIT License — see [LICENSE](LICENSE).

---
