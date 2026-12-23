<p align="center">
  <a href="#zh">中文</a> | <a href="#en">English</a>
</p>

<a name="zh"></a>

# Nicias

Nicias 是一个用 Swift / AppKit 编写的原生 macOS 效率启动器与节点图 workflow 工作台。

它受 Alfred 的快捷面板与 workflow 理念启发，但这是一个完全独立实现的项目（靠指使AI干活儿)。

- 菜单栏常驻（无 Dock 图标），`⌥Space` 唤出主面板
- 原生输入框 + 可扩展结果列表 + 右侧预览区
- 内置 Bing / Google / 本地文件搜索
- 内置计算器
- 内置 Apple Music 音乐库（`⌃⌘↩`）
- 可视化节点图工作台：热键触发、关键词触发、Shell / 包内脚本、截图 / Apple Music 动作、剪贴板 / 通知 / 朗读 / 打开链接 / 面板结果
- `.nicias` 单文件 workflow 包：双击打开、内置解压、自定义文件图标
- 应用与 `.nicias` 归档均使用扁平矢量风格图标

## 环境与构建

- macOS 13 或更高版本
- Apple Silicon（构建脚本目标为 `arm64-apple-macos13.0`；Intel 机器可自行修改 `NiciasSource/build.command` 的目标架构）
- Xcode Command Line Tools（`swiftc`、`iconutil`、`codesign`）
- 重新编译 Rust 脚本需要 Rust 工具链，但运行已编译好的二进制不需要安装 Rust

```bash
cd NiciasSource
./build.command
```

构建产物为上一级目录的 `Nicias.app`（`../Nicias.app`）。当前使用 ad-hoc 签名：每次重新构建后，macOS 可能要求重新授予「辅助功能 / 屏幕录制 / 自动化」权限。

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
- **默认搜索**：任意输入会显示 Bing、Google、本地文件三个选项；本地文件使用 Spotlight 搜索，选中第三项按 `⇧` 展开文件子条目，`↵` 在 Finder 中显示。
- **`find 关键词`**：直接搜索本地文件。
- **内置计算器**：输入 `1+2*3`、`(1+2)^2`、`sqrt(16)`、`50%`、`log(8, 2)` 等表达式，结果置顶显示，`↵` 复制，`⇧↵` 预览；也支持 `=42` 强制计算。
- **音乐库 `⌃⌘↩`**：
  - 本地音乐库按「专辑 → 歌曲」层级展示；
  - 命中艺人列出该艺人全部专辑（折叠，`⇧` 展开全部歌曲）；命中歌曲自动展开对应专辑并显示匹配歌曲；只命中专辑时保持折叠；
  - 右侧显示大封面、艺人、专辑、时长、曲目、专辑曲目数、格式等信息；
  - `↵` 播放时按当前专辑顺序建立临时播放列表，Music 的下一首 / 上一首会沿专辑顺序切换；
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
- 「导出…」会生成单个 `.nicias` 文件（zip 格式），并把自定义图标写入文件。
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

## 权限与隐私

- 应用本体不保存任何 API 密钥，也不使用钥匙串；设置只保存主面板快捷键、自动粘贴、开机自启动等偏好。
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

Nicias is a native macOS productivity launcher and node-graph workflow workbench written in Swift / AppKit.

It is inspired by Alfred's quick panel and workflow philosophy, but it is a completely independent implementation (built by bossing AI around).

- Menu-bar app (no Dock icon); press `⌥Space` to open the main panel
- Native search field + expandable result list + right-hand preview pane
- Built-in Bing / Google / local file search
- Built-in calculator
- Built-in Apple Music library (`⌃⌘↩`)
- Visual node-graph workbench: hotkey triggers, keyword triggers, shell / bundled scripts, screenshot / Apple Music actions, clipboard / notification / speech / open URL / palette output
- `.nicias` single-file workflow packages: double-click to open, built-in extraction, custom document icon
- Flat vector icons for both the app and `.nicias` archives

## Requirements & Build

- macOS 13 or later
- Apple Silicon (the build script targets `arm64-apple-macos13.0`; Intel users can change the target architecture in `NiciasSource/build.command`)
- Xcode Command Line Tools (`swiftc`, `iconutil`, `codesign`)
- A Rust toolchain is only required to rebuild the Rust scripts; the prebuilt binaries run without Rust installed

```bash
cd NiciasSource
./build.command
```

The build output is `../Nicias.app` (one level above `NiciasSource`). The app is ad-hoc signed: after each rebuild, macOS may ask you to re-grant Accessibility / Screen Recording / Automation permissions.

## First Run

1. Open `Nicias.app` and press `⌥Space` to bring up the main panel.
2. Type `wb` / `工作台` to open the workbench; click "Import…" to import the bundled `.nicias` packages, or create a blank workflow and build your own.
3. Fill in your API keys / service addresses in the workflow's "Edit Environment Variables" panel (all secrets stay inside that workflow package).
4. Grant permissions as needed:
   - **Accessibility**: selected-text input, double-tap modifier triggers, auto-paste
   - **Screen Recording**: screenshot actions in workflows
   - **Automation → Music**: music library playback, Apple Music action cards

## Main Panel

- **Empty panel**: only the search field and an "Open Workbench" entry.
- **Default search**: any input shows Bing, Google, and local file search; local search uses Spotlight; highlight the third item and press `⇧` to expand file child rows, `↵` reveals the file in Finder.
- **`find keyword`**: search local files directly.
- **Built-in calculator**: enter expressions like `1+2*3`, `(1+2)^2`, `sqrt(16)`, `50%`, `log(8, 2)`; the result is pinned at the top, `↵` copies it, `⇧↵` previews it; `=42` forces evaluation.
- **Music library `⌃⌘↩`**:
  - Local library is organized as an Album → Song hierarchy;
  - An artist hit lists all albums by that artist (collapsed; `⇧` expands all songs); a song hit auto-expands the matching album and shows matching tracks; album-only hits stay collapsed;
  - The right pane shows large artwork, artist, album, duration, track number, album track count, format, etc.;
  - `↵` creates a temporary playback queue in current album order, so Music's next / previous commands follow the album order;
  - The index lives only in memory; no database or cache files are written, and audio bodies are never read.
- **Panel layout**: rows support Markdown rich titles, inline SF Symbols, a `subtitle1 / subtitle2 = 65 : 10 : 25` layout, two-line truncation, `⇧` to expand full content, and a dark translucent WebKit preview pane on the right.

## Workbench

- The node-graph canvas supports card dragging, port-to-port wiring, zooming (`⌘+ / ⌘- / ⌘0`), marquee / multi-selection, copy / cut / paste / duplicate, and automatically copies referenced package resources when pasting across workflows.
- Cards are grouped into five categories: **Hotkey Triggers** (global hotkey, double-tap modifier, prompt dialog, empty-panel quick action, unmatched-input fallback), **Keyword Triggers**, **Scripts** (inline Shell / bundled script), **Actions** (Screenshot, Apple Music), **Results** (show in palette, copy to clipboard, notification, speak, open URL).
- Each card can use a custom SF Symbol icon.
- Edges support configurable input sources (upstream output, clipboard text / image, macOS selected text, fixed text, empty) and arbitrary key-value parameters.
- Each workflow has isolated fixed environment variables; scripts read `$A` (upstream content), `$K` (edge key-value dict as JSON), and `$KEY`.
- The bottom-left Terminal log tray shows run logs and Debug details.

## `.nicias` Packages

- Each workflow is a directory package at `~/Library/Application Support/Nicias/Workflows/<UUID>.nicias/`, containing `workflow.json`, optional `icon.png`, `scripts/`, `resources/`, and `bin/`.
- "Export…" creates a single `.nicias` file (zip format) and writes the custom icon into the file.
- Double-clicking a `.nicias` file opens and imports it in Nicias; Finder's right-click "Open With" can also choose macOS's built-in Archive Utility to extract it.
- The menu bar item "Extract .nicias Archive…" or the workbench "Extract…" button unpacks a `.nicias` file into a same-named folder.
- On export, environment variables with "Export value" unchecked keep only their key, and their values are cleared.

## Bundled Workflows (`附录/`)

The following `.nicias` packages are bundled with this repository; import them to view, edit, and export them in the workbench. **All environment variable values in these packages are empty** — for first-time use, go to Workbench → the workflow → "Edit Environment Variables" and enter your own keys.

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

## Permissions & Privacy

- The app itself stores no API keys and does not use the Keychain; settings only keep the main panel hotkey, auto-paste, launch at login, and similar preferences.
- Workflow fixed environment variables are stored in `workflow.json` inside the corresponding `.nicias` package; check the "Export value" toggles before sharing exports so you do not leak keys.
- The music library index lives only in memory and creates no cache or database files.
- Launch at login is implemented via the `~/Library/LaunchAgents/local.nicias.Nicias.login.plist` login item, toggled in Settings… → General.

## Repository Layout

```
Nicias/
├── README.md
├── LICENSE
├── .gitignore
├── NiciasSource/          # App source
│   ├── Sources/           # Swift sources
│   ├── Tools/             # Icon generation scripts
│   ├── build.command
│   └── Info.plist
└── 附录/                  # Bundled workflow packages
    ├── Assistant.nicias
    ├── Capture and OCR.nicias
    ├── DeepSeek Translation.nicias
    └── Mydict Translation.nicias
```

## License

MIT License — see [LICENSE](LICENSE).

---

<p align="center">
  <a href="#zh">中文</a> | <a href="#en">English</a>
</p>
