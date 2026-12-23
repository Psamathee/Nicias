# Nicias

原生 macOS 菜单栏效率启动器 + 节点图 workflow 工作台。名字取自尼基阿斯（Nicias）。图标采用扁平矢量风格：应用图标为深蓝底羊皮纸卷轴 + 羽毛笔，`.nicias` 归档图标为深青底卷轴 + 工作流节点图。

- 应用：`../Nicias.app`（双击运行，无 Dock 图标，常驻菜单栏图标）
- 源码：`NiciasSource/`
- 构建：在 `NiciasSource/` 下执行 `./build.command`
- 自测：`../Nicias.app/Contents/MacOS/Nicias --self-test`（加 `--online` 同时验证在线接口）

## 首次使用

1. 双击 `Nicias.app`。首次启动是干净的：不会自动生成 workflow，也不会自动导入任何东西。工作台是空的，需要你在工作台「导入…」里逐个导入 `.nicias` 资源包，或在「新建」里从零搭建。
2. 按 `⌥Space` 唤出主面板。空面板只显示输入对话框和「打开工作台」；输入任意内容会给出 Bing 搜索、Google 搜索、本地文件搜索三个默认选项，输入合法算式时最上方还会出现计算器结果；`↑↓` 选择，`↵` 执行。
3. 面板输入 `wb` / `workbench` / `工作台`，或菜单栏图标 →「工作台…」/ 主菜单 `⌘E`，打开节点图画布。
4. 第一次使用工作流里的截图动作卡片时授予「屏幕录制」权限；使用选中文字输入 / 双击修饰键 / 自动粘贴时授予「辅助功能」权限。可在 设置… → 权限 里授权。第一次播放音乐库歌曲或运行「Apple Music」动作卡片时，系统会询问是否允许 Nicias 控制「音乐」，请到 系统设置 → 隐私与安全性 → 自动化 里允许。
5. API 密钥、服务地址等全部在各 workflow 的「固定环境变量」里自行添加（工作台 → 编辑环境变量），脚本用 `$KEY` 读取；应用本身不再保存任何翻译 / OCR 密钥，也没有钥匙串配置。

## 主面板基础行为

- **空面板**：只有输入框和一条「打开工作台」，不再显示快捷动作 / 设置等任何条目（设置仍在菜单栏图标菜单里）。
- **任意输入**：只要不是保留命令（`settings` / `wb`）或已启用 workflow 的关键字，就显示三条默认结果：
  1. **Bing 搜索「输入」**：回车用系统默认浏览器打开，已运行的浏览器会新建标签页；
  2. **Google 搜索「输入」**：同上；
  3. **在 Mac 上查找「输入」**：高亮时按 `⇧`（或回车）让这一条的圆角矩形向下展开，内部列出本地文件子条目；再按 `⇧` 收起。
- **本地文件展开**：文件条目直接嵌在第三项展开后的圆角矩形里，面板随子条目数量向下长高（受屏幕高度限制，超出后可用滚轮 / 方向键滚动，选中子条目会自动滚进可视区）；`↑↓` 在子条目间移动，回车或鼠标单击文件即可在 Finder 中显示。
- **文件选中**：`↑↓` 选中文件后回车，或直接用鼠标单击文件条目，都会在 Finder 中打开所在目录并选中该文件（`activateFileViewerSelecting`）。
- **`find` 前缀**：`find 关键词` 直接进入本地文件搜索；`find`（无参数）显示用法提示。多个关键词按 AND 匹配文件名/显示名。
- **文件搜索范围**：通过 macOS Spotlight（`mdfind`）的家目录 + `/Applications` + `/System/Applications` 范围搜索 `kMDItemFSName` / `kMDItemDisplayName`，结果按精确/前缀匹配、路径深度、修改时间排序，最多返回 60 条。
- **文件访问权限**：macOS 的 Spotlight 查询会继承应用自己的「文件与文件夹」权限；首次做本地文件搜索时，Nicias 会主动请求访问「文稿 / 桌面 / 下载」文件夹，请点允许（或者在 系统设置 → 隐私与安全性 → 文件与文件夹 中给 Nicias 勾选这些文件夹，或开启「完全磁盘访问权限」）。否则 Spotlight 会静默过滤掉这些受保护目录里的文件。
- workflow 关键字 / 默认回退触发仍然优先于这三个默认项；面板不再响应已删除 workflow 的旧内置关键字（如 `yd`）。

## 开机自启动

设置… → 通用 →「开机自启动（登录 macOS 时自动启动 Nicias）」开关，立即生效，无需点击保存。

- 通过 `~/Library/LaunchAgents/local.nicias.Nicias.login.plist` 用户登录项实现（`RunAtLoad` + `Aqua` 会话 + `AssociatedBundleIdentifiers`），即使 Nicias.app 不在 `/Applications` 也能用。
- 打开时写入当前 `Nicias.app/Contents/MacOS/Nicias` 的真实路径；如果之后移动了 app，下次手动打开 Nicias 会自动把登录项路径更新到新位置。
- 关闭时删除该 plist；可在 系统设置 → 通用 → 登录项 中看到对应的后台/登录项。

## 内置计算器

主面板直接输入算式即可计算，结果条目固定出现在最上方，下方仍保留 Bing / Google / 本地文件搜索选项。

- **触发**：输入包含数字和数学符号的表达式（如 `1+2*3`、`(1+2)*3`、`sqrt(16)`、`2^10`、`50%`、`2pi`）；也可以用 `=` 前缀强制计算（如 `=42`、`= 2*3`）。普通单词和裸数字（`hello`、`42`）不会抢占 workflow / 搜索。
- **运算支持**：`+ - * /`（也识别 `× ÷ −`）、幂 `^` / `**`、括号、一元正负号、隐式乘法（`2(3+4)`、`2pi`、`2sin(pi/2)`）、后缀 `%` 与阶乘 `!`、二元 `%` 取模（后面跟操作数时，如 `10 % 3`）。
- **常量与函数**：`pi` / `π`、`e`、`tau`；`sqrt`、`cbrt`、`abs`、`sin`、`cos`、`tan`、`asin`、`acos`、`atan`、`atan2`、`sinh`、`cosh`、`tanh`、`ln`、`log`（可传底数：`log(8, 2)`）、`log10`、`log2`、`exp`、`floor`、`ceil`、`round`（可传小数位）、`trunc`、`sign`、`pow`、`hypot`、`mod`、`min`、`max`。
- **结果行为**：`↵` 复制结果（设置里开启自动粘贴时会同时粘贴）；`⇧↵` 预览算式；`⌘↵` 朗读结果；非法输入、除零和定义域错误不会显示计算条目。
- **优先级**：保留命令（`settings` / `wb` / `find`）和 workflow 关键词触发优先；在输入过程中出现不完整算式（如 `1+`）时会留在默认搜索项，不会误触发默认回退 workflow。已安装默认回退查词 flow 时，完整算式仍由计算器接管。
- **格式化**：整数与接近整数的结果不带 `.0`；浮点误差会收敛（`0.1+0.2` → `0.3`），普通范围显示最多 12 位有效数字，过大/过小使用科学计数法。

## 音乐库（⌃⌘↩）

按 `⌃⌘↩`（Control + Command + Return）打开内置 Apple Music 音乐库，菜单栏图标菜单里也有「音乐库」入口。

- **专辑 → 歌曲层级**：主条目是专辑，展开后的子条目是具体歌曲。空搜索列出全部专辑（折叠，底部显示共多少张专辑 / 多少首歌）。
- **搜索语义**：
  - **命中艺人**：列出该艺人的全部专辑条目（折叠），在专辑条目上按 `⇧` 展开该专辑的全部歌曲；再按 `⇧` 收起。
  - **命中具体歌曲**：自动展开命中的专辑，只显示命中的歌曲子条目（专辑行高亮，`↓` / `↵` 进入歌曲）。
  - **只命中专辑**：专辑条目保持折叠，`⇧` 或 `↵` 展开该专辑全部歌曲。
  - **跨字段关键词**（例如 `delain frozen`）：按艺人 + 专辑或歌曲字段联合匹配，歌曲命中时同样展开对应专辑。
  - 同一专辑目录里的合唱 / feat. 曲目（艺人标签不同）会归入同一张专辑，不会拆成重复专辑。
- **播放与操作**：`↑↓` 选择专辑或歌曲；专辑上 `↵` 进入歌曲（折叠专辑会先展开并选中第一首），歌曲上 `↵` 用系统「音乐」App 播放；`Esc` 关闭。
- **按专辑顺序播放**：播放某首歌时，Nicias 会在 Music 里重建一个临时用户播放列表 `Nicias Queue`（按当前专辑的曲目顺序排好、关闭随机播放），再从选中的歌曲开始播放。这样 Music 的下一首 / 上一首，以及工作台里的「Apple Music · 下一首 / 上一首」动作卡片都会沿着当前专辑顺序切换。
- **专辑 / 歌曲层级配色**：展开专辑时，专辑标题行使用接近面板底色的低调表面和细描边；歌曲子条目使用稍亮的独立圆角背景，不再是一整块蓝色；选中的歌曲子条目才显示强调色。
- **右侧预览**：高亮专辑时显示大专辑封面、专辑名、艺人、总时长、歌曲数量、平均时长和格式；高亮歌曲时显示歌曲封面、歌名、艺人、专辑、时长、曲目（第几首 / 专辑总曲目）、专辑曲目数和格式。没有内嵌封面的专辑会显示按专辑配色生成的渐变占位图。
- **本地索引与性能**：首次打开时扫描 `~/Music/Music/Media.localized/Music`（以及非 localized / 旧 iTunes Media 目录，如果存在）里的音频文件，用 AVFoundation 读取标签元数据（歌名、艺人、专辑、时长），并发 8 路，实测约 2362 首 / 198 张专辑约 1–2 秒；结果只保存在内存（约 1MB 以内）。
- **硬盘损耗**：不会重写或移动音乐文件，也不会生成数据库 / 缓存文件；只在首次打开时读取每个文件的标签头（几 KB 级别），之后封面只在选中专辑 / 歌曲时按需读取内嵌封面，并放入最多 24 张封面的内存缓存（上限约 64MB，关闭音乐库即清空）。67GB 的音频本体不会被扫描读取。相比落盘缓存，内存索引避免了额外写入和缓存过期问题，更适合长期使用。
- **播放权限**：播放通过 AppleScript 调用 Music 的 `play` 命令，不会把已在媒体库里的文件重复导入；首次需要允许 Nicias 控制「音乐」（自动化权限）。如果拒绝过，运行时提示会告知去 系统设置 → 隐私与安全性 → 自动化 重新打开。

## 工作台：节点图画布

打开工作台后是三栏布局：

- **左侧**：workflow 列表（启用开关、新建、复制、导入/导出、上移/下移、删除）
- **中间**：节点画布 + 工具栏（添加卡片、添加资源…、复制 / 粘贴 / 创建副本 / 删除）+ 左下角缩放控件（`−` / 当前百分比 / `+`，快捷键 `⌘-`、`⌘+`、`⌘0`，缩放范围 40%–200%）
- **右侧**：选中多张卡片时显示多选面板（批量复制/剪切/副本/粘贴/删除）；选中一张卡片时显示卡片参数和连线；点击空白处显示 workflow 基本设置、自定义图标、资源包内容和搭建提示
- **底部**：状态、测试输入、测试运行、保存并生效

修改停止约 0.5 秒后自动保存到资源包、重新注册热键并立即生效。

### 新建卡片

- 顶部工具栏「添加卡片」菜单
- 画布右下角悬浮 **+** 按钮
- **在画布空白处右键 → 新建卡片 → 选择类别和卡片**，新卡片会直接出现在右键位置
- 类别为五个大类：热键触发、关键词触发、脚本执行、动作、结果（每类下再分小类，不再出现「处理」或遗留翻译类卡片）

### 卡片与连线

- 每张卡片左侧是**输入口**，右侧是**输出口**（触发卡片只有右侧输出口；「结果输出到面板」只有左侧输入口）
- **拖动卡片**：按住卡片拖动，位置保存在 `workflow.json` 的 `x/y`
- **连线**：从一张卡片右侧圆点按住拖动，到另一张卡片左侧圆点松开；拖到合法输入口时目标卡片显示绿色描边
- **选中 / 删除连线**：直接点击连线曲线（不只是中间的编辑按钮）即可选中；选中后按 `Delete/⌫` 删除，右侧会打开连线设置；也可以右键画布选择「删除已选连线」，或点连线设置里的垃圾桶
- **分叉**：一张卡片的输出可以拉多条线到不同分支；同一张卡片在一次运行里只执行一次
- **多触发器共用**：多个触发卡片可以连到同一个下游卡片，例如默认「智能翻译」里 4 个触发卡片共用同一个「智能翻译」卡片
- **断开连线**：选中卡片，在右侧「连线」里点对应条目的 ×；或在卡片右键菜单选「断开所有连线」/「删除卡片」
- **环路保护**：不能连出环，也不能重复连同一对卡片
- **跳过卡片**：卡片「启用」开关关掉后，载荷会原样传给下游；整个 workflow 停用后所有触发失效

### 多选、复制与跨 flow 粘贴

- **点选**：单击卡片选中；按住 `⌘` 或 `⇧` 再点卡片可追加/取消选中
- **框选**：在画布空白处按住拖动拉出选框，框内（与选框相交）的卡片全部选中；按住 `⇧`/`⌘` 框选则追加到已有选择
- **移动多张**：拖动任意一张已选卡片，所有已选卡片一起移动，位置同样保存到 `workflow.json`
- **复制 / 剪切 / 粘贴**：`⌘C` / `⌘X` / `⌘V`，或用工具栏按钮、卡片右键菜单、右侧多选面板。只复制已选卡片以及**它们之间的内部连线**；连向未选卡片的线不会带走
- **粘贴到其他 flow**：复制后切换到左侧另一个 workflow，在画布空白处右键「粘贴」，或直接 `⌘V` / 工具栏「粘贴 N」。新卡片会重新生成节点和连线 UUID，落在当前空白区域或鼠标/右键位置，并自动选中
- **创建副本**：`⌘D` / 右键菜单，在当前 flow 里把已选卡片原地向右下偏移复制一份
- **全选 / 删除**：`⌘A` 全选当前 flow 的卡片；`⌫` 或 `⌦` 删除已选卡片并清理与它们相连的连线；右键可「断开已选所有连线」
- **资源随卡片走**：卡片引用的 workflow 包内 `scripts/`、`resources/`、`bin/` 文件在跨 flow 粘贴时会一并复制到目标 workflow 包中（内容相同直接复用；同名但内容不同会自动保存为 `name-2.ext` 并重写新卡片路径）；连线的传入来源与键值参数会随内部连线一起复制
- **快捷键焦点**：光标正在输入框里打字时，`⌘C/⌘V` 等仍是普通文本编辑，不会误触发卡片操作

### 卡片大类与新建卡片

新建卡片菜单只有五个大类，所有旧版翻译 / OCR / MyDict / 模板 / 正则等内置卡片和旧环境变量设置都已彻底移除：

| 大类 | 小类 |
|---|---|
| **热键触发** | 全局快捷键、双击修饰键（右/左/任意 Option、Command、Control、Shift） |
| **关键词触发** | 关键词（可自定义面板条目外观）、未匹配输入回退 |
| **脚本执行** | 内联 Shell 脚本、包内脚本 / 可执行文件 |
| **动作** | 截图（调起框选截图，输出临时 PNG 文件路径）、Apple Music（子菜单：播放 / 暂停、播放、暂停、下一首、上一首、音量增大 / 减小、静音 / 取消静音、音量最大、停止播放） |
| **结果** | 显示到面板（JSON 自动展开）、复制到剪贴板、显示通知、打开链接、系统朗读 |

- **关键词触发的面板条目**：在面板里输入关键词时，会生成一条可选条目；选中该触发卡片后可以编辑：
  - **Title**：上方「卡片名称 / 面板条目 Title」，支持 `**粗体**`、`*斜体*`、`` `代码` ``、`{icon:sf.symbol}` 等富文本标记；留空时使用默认标题
  - **Subtitle1**：右侧检查器里的 `Subtitle1`（左下，留空自动生成触发说明）
  - **Subtitle2**：右侧检查器里的 `Subtitle2`（右下，可选）
  - **图标**：上方「卡片 / 面板条目图标」，留空时回退到 workflow 图标
  - 文本中可用 `{keyword}`、`{workflow}`、`{summary}` 占位符
- **未匹配输入回退**：这是可选的兜底触发卡片：当面板输入不是保留命令、也没有匹配任何关键词时，才由它接管整段输入。它不需要关键词，但会优先于默认 Bing / Google / 本地文件搜索；普通流程一般不需要添加。如果希望这个兜底流程在面板里先显示自定义条目，同样可设置 Title / Subtitle1 / Subtitle2 / 图标。
- **动作 · 截图**：调起系统框选截图（需要屏幕录制权限），把截图保存为临时 PNG 文件（`~/.../T/NiciasScreenshots/screenshot-*.png`，自动清理 24 小时前的旧图），输出的是这个文件路径字符串，而不是内嵌图片。后面接 Shell 卡片时用 `./bin/tencent_ocr $A $K` 即可直接拿到路径。
- **动作 · Apple Music**：在新建卡片 → 动作 → Apple Music 的子菜单里直接选择具体子动作（播放 / 暂停、播放、暂停、下一首、上一首、音量增大 / 减小、静音 / 取消静音、音量最大、停止播放），也可以选中卡片后在右侧检查器用「子动作」下拉切换。卡片不会改写上游内容，连线键值参数也会原样透传，可以连续串联多个动作或接通知卡片；执行后标记为已产生副作用，单独作为热键流程末端时不会报「没有输出」。首次使用需要授予 Nicias「自动化 → 音乐」权限。
- **复制到剪贴板与透传开关**：复制卡片会把**实际复制出的文本**（应用了「复制内容模板」后的结果）作为 output 继续传给下一张卡片；可以直接从它右侧输出口连到「显示通知」，通知内容模板留空或写 `{input}` 就能显示刚才复制的内容，连线键值参数同样会继续透传。右侧检查器新增「透传 output」开关（默认开启）：关闭后复制完成即停止这条分支，不再执行后面的卡片。如果复制卡片本来就是末端没有连线，透传不会有额外开销。
- **通知板尺寸**：右上角 HUD 通知板横向固定最大 360pt，不会随内容撑宽；标题单行超出用 `…`，内容最多显示 2 行，放不下的部分在第二行末尾用 `…` 截断。

- 每张卡片都可以单独设置 **icon**：选中卡片 → 右侧检查器「选择图标…」，支持搜索并选择 SF Symbol（`iconSymbol` 存在 `workflow.json`）。触发卡片的 icon 会显示在它唤出的面板输入框前面。
- 触发卡片支持输入来源（无 / 剪贴板 / macOS 选中文字 / 面板输入框）与延迟 / 输入防抖；面板输入会打开无前缀输入框。
- **脚本执行卡片就是命令行**：在 workflow 包根目录用 `/bin/zsh -lc` 执行，可以写：
  - `python3 ./scripts/foo.py $A`（上一条线没有键值对时）
  - `python3 ./scripts/foo.py $A $K`（有键值对时）
  - `go run ./scripts/main.go $A $K` / `./bin/my-go-tool $A $K` / `./bin/my-rust-tool $A $K`
  - 也可以直接用 `.scriptFile` 卡片选择包内脚本 / 可执行文件（`.py` 用 python3、`.sh` 用 zsh、可执行文件直接跑）
- 命令行简写（zsh 中不加引号也会作为单个参数传入，文本里有空格/换行也不会拆分）：
  - `$A`：上一张卡片传进来的内容。文本 / JSON 就是文本本身；如果是剪贴板图片，就是临时 `input.png` 的路径
  - `$K`：上一条线（及沿路径累积）的键值对组成的 JSON 字典字符串，例如 `{"API_KEY":"sk-x"}`；没有键值对时不写 `$K` 即可（`$K` 仍为 `{}`）
- 其他保留变量（脚本也可以直接读环境）：
  - `NICIAS_INPUT`：上游文本 / JSON；`NICIAS_QUERY`：触发关键词后的输入；`NICIAS_SELECTION`：选中文字；`NICIAS_CLIPBOARD`：剪贴板文本
  - `NICIAS_INPUT_FILE`：输入内容的临时文件路径（文本 `.txt`、图片 `.png`；脚本结束后自动清理）；`NICIAS_INPUT_TYPE`：`text` / `image` / `empty`
  - `NICIAS_WORKFLOW`、`NICIAS_BUNDLE`（workflow 包根目录绝对路径）、`NICIAS_PARAMS`（与 `$K` 相同的 JSON）
  - workflow 固定环境变量和连线键值参数直接作为 `$KEY` 注入（如 `$API_KEY`）

### DeepSeek 翻译脚本（Trans_Deepseek.rs）

源码在附带的 `DeepSeek Translation.nicias` 包内 `scripts/Trans_Deepseek.rs`，编译为 `bin/trans_deepseek`。

- **思考模式**：默认模型 `deepseek-flash`，请求体固定发送 `"thinking":{"type":"disabled"}`、`stream:false`、`temperature:0.3`、`max_tokens:800`，属于**无思考模式**，不会产生 reasoning/thinking tokens（可通过环境变量 `DEEPSEEK_MODEL` 覆盖模型，但 thinking 仍固定关闭）。
- **Token 用量**：解析 API 返回的 `usage.prompt_tokens` / `usage.completion_tokens`，写入首条译文结果的 `subtitle2`（例如 `↑ 123 · ↓ 45 tokens`）。
- **重新编译**：在 workflow 包根目录执行 `rustc --edition 2021 -O ./scripts/Trans_Deepseek.rs -o ./bin/trans_deepseek`（需要 Rust 工具链）。
- **调用方式**：Shell 卡片写 `./bin/trans_deepseek $A`（或带键值字典 `$K`）；API Key 从 workflow 固定环境变量 `DS_API` 读取。

### 腾讯 OCR 脚本（Trans_TencentOCR.rs）

源码在附带的 `Capture and OCR.nicias` 包内 `scripts/Trans_TencentOCR.rs`，编译为 `bin/tencent_ocr`。

- **调用方式**：Shell 卡片写 `./bin/tencent_ocr $A $K`（或只有图片路径时 `./bin/tencent_ocr $A`）。
- **自动选择接口**：根据 `$K` 里的 `OCR_TYPE` 选择腾讯云 Action（不区分大小写）：
  - `Accurate` → `GeneralAccurateOCR`
  - `Fast` → `GeneralFastOCR`
  - `General` → `GeneralBasicOCR`
  - `Sheets` / `Table` → `RecognizeTableOCR`
  - 未填写时默认 `Accurate`；其他值直接报错，不会静默回退
- **密钥**：只从 workflow 环境变量读取 `TC_SecretId` / `TC_SecretKey`。
- **其它环境变量**：`TC_Region`（可选，默认 `ap-shanghai`）。
- **图片处理**：支持 PNG / JPEG 路径；超过 3MB 时会自动调用系统 `sips` 压缩为 JPEG 再上传（多档尺寸/质量尝试），避免大截图直接失败。
- **排版还原**：通用识别会按检测框的左右边界 Delta 变化自动分段（移植自 `tencent_ocr.py` V3.0 / `OCRLayout.swift`），英文行之间会智能补空格；表格识别按行列输出 TSV 文本。
- **签名**：内置纯 Rust 的 SHA-256 / HMAC-SHA256 / TC3-HMAC-SHA256 和 Base64 编码，只通过 `/usr/bin/curl` 发请求，无第三方依赖。
- **重新编译**：`rustc --edition 2021 -O ./scripts/Trans_TencentOCR.rs -o ./bin/tencent_ocr`

### MyDict 查词脚本（Trans_MyDict.rs）

源码在附带的 `Mydict Translation.nicias` 包内 `scripts/Trans_MyDict.rs`，并编译/复制为三个可执行文件：

- `bin/mydict_sect`：关键词 `en` / `de` / `la` 使用，`$K` 里读取 `DictID=1/2/3/4`，查询指定词典
- `bin/maydict_all`：`⌃Z` 唤出对话框后使用，查询全部四本词典；stdout 输出**两行**：
  - 第一行：结果 JSON（面板可直接渲染）
  - 第二行：`true` / `false`，表示本次是否有结果
- `bin/backstop_deepseek`：接收 `maydict_all` 的两行输出；`true` 时把第一行 JSON 原样透传给结果页面；`false` 时读取 `NICIAS_QUERY` 并调用 DeepSeek 生成兜底解释

环境变量（当前 MyDict workflow 已配置）：

- `HOST_ADDR`：MyDict 服务地址
- `MYDICT_KEY`：MyDict Bearer Token
- `DS_API`：词典无结果时 DeepSeek 兜底使用（从 DeepSeek flow 复制，未勾选导出值）

结果页面组织：

- 每本有结果的词典是一个顶层分组：只保留最顶部一个小字号灰色标题（无图标、无 subtitle/副标题），带各自淡色底（OALD 蓝 / Duden 紫 / SPQR 橙 / 汉英绿）；**没有结果的词典不再列出**
- 每个词典内的词条作为子条目直接展开显示：子条目使用 `children_style = large` 大号展示（无图标、字体更大、行高 54pt 上下更宽松），`↑↓` 在词典和子条目之间移动，`↵` 复制释义
- 子条目携带定义 HTML（`preview_html` + `preview_base_url`）；选中子条目按 `⇧` 在右侧深色白字预览窗用原词典 CSS / 图片渲染富文本释义，再按 `⇧` 收起
- JSON 新增展示字段：`header_style: "minimal"`（极简小灰标题父分组）、`children_style: "large"`（放大且无图标的子条目）
- 无结果时 DeepSeek 兜底同样以极简标题分组 + 大号子条目的形式显示，并带排版后的富文本预览

### 本地 Vision OCR 脚本（Trans_VisionOCR.rs）

源码在附带的 `Capture and OCR.nicias` 包内 `scripts/Trans_VisionOCR.rs`，编译为 `bin/local_ocr`。

- **纯 Rust + macOS 系统 Vision 框架**：无 Python、无 pip、无模型下载、无网络请求
- **截图/剪贴板图片路径输入**：Shell 卡片写 `./bin/local_ocr $A`（兼容多传一个 `$K`，会被忽略）
- **识别配置**：固定使用 Vision 高精度级别 + 语言纠正，识别语言按 `zh-Hans` / `zh-Hant` / `en-US` 设置
- **输出**：按从上到下、从左到右排序后的纯文本，一行一个 Vision 文本行
- **重新编译**：`rustc --edition 2021 -O ./scripts/Trans_VisionOCR.rs -o ./bin/local_ocr`
- 适合普通印刷体中英文截图、快速离线识别；复杂表格 / 手写 / 低质量图片仍可用腾讯云 OCR 兜底

### 整理文本脚本（Trans_Trim.rs）

源码在附带的 `Assistant.nicias` 包内 `scripts/Trans_Trim.rs`，编译为 `bin/trim_txt`，对应 Shell 卡片命令 `./bin/trim_txt $A`。

- 复刻 `trim.py` 的能力：拼接所有命令行参数；把连续 2 个及以上换行合并为一个；逐行按空白分词后重组，英文 / 数字 / Latin-1 结尾的词后保留一个空格，中文 / 非 Latin-1 结尾的词后不加空格，并去掉行尾空格；空行和大段空白的处理与 `trim.py` 一致。
- 额外把 Windows `\r\n` 先统一成 `\n`，所以 CRLF 文本里的连续空行也会被合并（`trim.py` 对 CRLF 不会合并空行）。
- 输出到 stdout，不带多余末尾换行。
- **重新编译**：`MACOSX_DEPLOYMENT_TARGET=13.0 rustc -O -C strip=symbols ./scripts/Trans_Trim.rs -o ./bin/trim_txt`
- **运行依赖**：编译产物是原生 arm64 可执行文件，只动态链接 macOS 自带的 `libSystem`，目标 Mac 不需要安装 Rust；Rust 工具链只在重新编译源码时需要。当前二进制按 Apple Silicon（arm64）+ macOS 13+ 编译，Intel Mac 需要另编译 `x86_64-apple-darwin` 目标。

### 连线编辑：传入来源与键值参数

每条连线中间都有一个 **+ / 结按钮**（已配置时显示滑杆图标）；点击后右侧打开「连线设置」（也可以选中连线按 `Delete` 删除）：

- **传入下一张卡片的内容**：
  - 上个卡片生成的内容（默认；包含触发器关键词 / 面板输入框内容、脚本 stdout / JSON 等）
  - 剪贴板文本 / 自动识别图片
  - 剪贴板图片（强制读图片，写成临时 PNG，通过 `$NICIAS_INPUT_FILE` 给脚本）
  - macOS 选中文字（需要辅助功能权限）
  - 固定文本
  - 空内容
- **键值参数**：可以自由增加任意多个 `KEY = VALUE`。沿这条线往下走时，脚本里直接用 `$KEY` 或 `$K` 读取（例如 `OCR_TYPE` → `$OCR_TYPE`），不同路径互不污染，后一条线的同名键覆盖前面的值。
- **穿透性传参**：参数会沿路径一直向后传递；截图、读取剪贴板 / 选中文字等只替换内容载荷的卡片不会丢弃它们。例如在「触发 → 截图」的连线上设置 `OCR_TYPE=Accurate`，到「截图 → 脚本」的连线上不写任何参数，脚本依然能收到 `OCR_TYPE=Accurate`。
- 优先级：**连线键值参数 > workflow 固定环境变量 > 系统环境变量**；`NICIAS_*` 保留变量始终最高。

### Workflow 固定环境变量（整个 flow 通用）

每个 workflow 仍然有一组固定的 `KEY = VALUE` 环境变量，工作台底部 Terminal 栏的「编辑环境变量」或右侧 Workflow 设置里都可以编辑：

- 这一整套 flow 内部所有脚本卡片都能读取（`$KEY`）
- 每行右侧有「导出值」开关：不勾选时导出 `.nicias` 包只保留变量名、值清空；本机值不变
- 保存在当前 workflow 的 `workflow.json` 的 `env` 字段，仅本机明文
- 适合放整套流程共用的 API Key / Base URL；单条线临时覆盖请用连线键值参数

### 面板结果条目的排版

- **宽度**：面板会以 0.2 秒缓动自动横向拉宽，尽量把条目显示完整；最大只比基础宽度（760pt）宽 **20%**（即最多 912pt），不会被超长内容无限撑开。
- **换行与两行截断**：标题和左右两个副标题都允许自动换行；未展开时最多显示 **2 行**，超出部分在最后一行用 `…` 截断，条目高度随内容自动增加。
- **Shift 展开**：高亮某一条时单独按一下 `⇧`，该条目圆角矩形会向下拉高，完整渲染标题和副标题（不限制行数）；再按一次 `⇧` 收起。
- **左右副标题**：条目左下角是 `subtitle`（`subtitle1`），右下角是 `subtitle2`（右对齐）；两者同时存在时按 **65% : 10%（空档）: 25%** 分割，各自最多两行，展开后完整显示。`subtitle1` 换成多行时，`subtitle2` 采用底部对齐，最后一行与 `subtitle1` 最后一行对齐。
- **Token 消耗**：脚本输出 JSON 时可写 `prompt_tokens` / `completion_tokens`（或 `input_tokens` / `output_tokens`，也支持嵌套在 `usage` 对象里），应用会自动在 `subtitle2` 显示 `↑ 输入 · ↓ 输出 tokens`；如果同时给了显式 `subtitle2`，以显式值为准。
- **富标题**：支持字体族、粗细、斜体、标题前/内嵌 SF Symbol 小图标，以及行内 Markdown 标记：
  - `**粗体**`、`*斜体*`、`` `等宽代码` ``、`~~删除线~~`、`{icon:sf.symbol.name}` 内嵌 SF Symbol；反斜杠可转义标记字符。
  - 脚本输出 JSON 时可直接在对象里写：`title`、`subtitle`、`subtitle2`（也兼容 `subtitle_2` / `subtitle_right` / `caption`）、`font` / `font_family` / `title_font`、`weight` / `font_weight` / `title_weight`（`regular` / `medium` / `semibold` / `bold` / `heavy` / `black` 等）、`italic`（布尔或 `true`/`1`）、`title_icon` / `heading_icon`（SF Symbol 名称）。
  - 分组 / 富文本扩展字段：`tint`（`blue` / `purple` / `orange` / `green` / `indigo` / `pink` / `teal` / `gray` 等，给整行和图标染色）、`children`（子条目数组，直接内联展开并支持方向键进入）、`preview_html`（富文本 HTML 预览内容）、`preview_base_url`（预览 HTML 的 baseURL，用于加载相对 CSS/图片）、`valid`（`false` 时显示为弱化不可执行条目）。
  - 示例：
    ```json
    [
      {
        "title": "**gospel** *noun*",
        "subtitle": "福音 · 好消息",
        "subtitle2": "/ˈɡɒspəl/ · noun",
        "weight": "bold",
        "title_icon": "book.fill",
        "arg": "福音"
      }
    ]
    ```
- 结果列表默认最多显示 7 条（文件子条目展开时随内容向下延伸），超过后列表区域可上下滚动选择；列表使用 8pt 统一内边距，高亮条不会被面板边缘或 footer 裁切。
- **右侧富文本预览窗**：词典词条按 `⇧` 打开右侧 WebKit 预览（保留原词典 HTML 结构、图片与排版），统一注入深色半透明底 + 白字样式，与面板 HUD 风格一致；打开时左侧列表自动缩窄到 500pt、预览区 520pt，面板按预览内容向下扩展（上限 780pt，超出在预览窗内滚动）；左栏缩窄后标题 / 副标题仍按两行 + 省略号截断。

一条流是否打开面板由卡片图决定：

- 流里（从触发的可达路径上）有启用的「结果输出到面板」→ 触发后在面板中显示结果
- 没有「结果输出到面板」但有复制/通知/朗读/打开链接 → 后台静默执行相应动作
- 两者都没有 → 运行时报错提示没有输出

## Terminal 日志盘与 Debug

工作台底部是 Terminal 调试日志盘（可点右侧箭头收起/展开），记录：

- workflow 运行开始/完成、触发卡片、输入/结果数量（INFO）
- 失败原因、权限问题、配置/快捷键提示（ERROR / WARN）
- 打开 **开启 Debug** 后额外记录每张卡片的输入输出、连线传入来源 / 键值参数、Shell 执行与包路径（DEBUG）
- 日志同步输出到 stderr，最多保留 600 条，可点「清空」

## Workflow 资源包（`.nicias`）

每个 workflow 是一个目录包，默认放在：

```
~/Library/Application Support/Nicias/Workflows/<UUID>.nicias/
├── workflow.json      # 元数据 + 卡片(nodes/icon) + 连线(edges/传入来源/键值参数) + env 固定环境变量
├── icon.png           # 可选，自定义图标（工作台里选图片后生成 256px PNG）
├── scripts/           # .sh / .zsh / .py / .rb / .js 等脚本
├── resources/         # 其他资源文件
└── bin/               # 可执行文件
```

- 在右侧 Workflow 设置里：`选择图标图片…` 设置/移除 `icon.png`；`添加资源…` 会自动把脚本放进 `scripts/`、可执行文件放进 `bin/`、其他文件放进 `resources/`；`显示包` 在 Finder 里打开资源包
- Shell 卡片填了包内路径时（例如 `scripts/foo.sh` 或 `bin/tool`）：可执行文件直接运行；`.sh/.zsh` 用 `/bin/zsh`，`.py` 用 `/usr/bin/python3`，`.rb` 用 `/usr/bin/ruby`；卡片里还能直接编辑包内脚本文本并写回文件
- `导出…` 会生成一个**单文件 `.nicias` 包**（本质是 zip 归档，内含 workflow.json、icon、scripts、resources、bin），；并按每个环境变量的「导出值」开关清理导出副本的 `workflow.json`；`导入…` 可以选择单文件 `.nicias` 包，也兼容之前导出的 `.nicias` 文件夹，导入会分配新 ID 并完整复制资源；`复制` workflow 会复制资源包和环境变量
- 当前正在使用的 workflow 仍以内部资源包文件夹（`Workflows/<UUID>.nicias/`）存放；只有「导出…」给你拿到外面的 `.nicias` 是单文件包
- **专属文件图标**：导出的 `.nicias` 使用单独的「横向羊皮纸卷轴 + 工作流节点图」扁平矢量文档图标（`NiciasWorkflow.icns`，与应用图标区分），通过 `CFBundleTypeIconFile` / `UTTypeIconFile` 注册到 `local.nicias.workflow` UTI
- **双击打开归档**：`.nicias` 已注册为默认由 Nicias 打开；在 Finder 双击或选中多个文件右键「打开方式 → Nicias」时，会自动导入这些包（分配新 ID、复制资源）、保存到当前 workflow 列表，并打开工作台直接选中最后导入的 workflow。应用刚启动时收到的打开事件会先排队，初始化完成后再处理
- **右键用系统归档实用工具解压**：`.nicias` 的 UTI 现在声明遵循 `public.zip-archive`（MIME `application/zip`），因此在 Finder 右键「打开方式」里也会出现 macOS 自带的 **归档实用工具（Archive Utility）**；默认打开方式仍是 Nicias
- **导出时写入文件图标**：`exportWorkflow` 会用 `NSWorkspace.setIcon` 把 `NiciasWorkflow.icns` 直接写到导出的 `.nicias` 上（`com.apple.FinderInfo` + 资源分支），即使同路径覆盖导出或 Finder 缓存未刷新也会立刻显示专属图标；已导出的旧文件也批量补写了图标
- 如果 Finder 仍缓存旧图标，重新打开一次文件夹窗口，或执行 `killall Finder` / `lsregister -f Nicias.app` 即可刷新
- **解压 `.nicias`**：菜单栏 →「解压 .nicias 归档…」，或工作台左侧「解压…」按钮；选择单文件 `.nicias` 后会解压到源文件旁的同名文件夹（自动展平内部 `<UUID>.nicias/` 包装层，直接得到 `workflow.json + icon.png + scripts/ + resources/ + bin/`），同名目录已存在时自动使用 `-2 / -3` 后缀并在 Finder 中显示

命令行替换导入（把旧 workflow 目录整体备份为 `Workflows-backup-时间戳`，再只加载传入的 `.nicias`）：

```bash
/路径/Nicias.app/Contents/MacOS/Nicias --import-nicias A.nicias B.nicias …
```

导入时若快捷键触发卡片直接连到文本处理卡片且没有输入来源，会自动设为「面板输入 + 0.5 秒防抖」；其它触发保持原样。
- 启动时**不会自动生成默认 workflow**，也不会自动导入任何旧包或密钥

## 应用内置功能与配置

- **配置存储**：只保存主面板快捷键与「复制后自动粘贴」等少量偏好，使用 `UserDefaults`，不再使用钥匙串，也不保存任何 API 密钥。
- **设置窗口**：只有「通用」（开机自启动、自动粘贴）、「主面板快捷键」、「权限」三块。
- **工作流**：没有任何内置默认 workflow；翻译、OCR、查词、trim 等能力都由你导入或新建的 `.nicias` 包提供（包内脚本通过 workflow 固定环境变量读取密钥）。
- **保留前缀**：`settings` / `设置`、`wb` / `workbench` / `工作台`、`find`；其余输入按已启用 workflow 的关键字 / 默认回退 → 计算器 → 默认三选（Bing / Google / 本地文件）的顺序解析。

## 自测与调试

```bash
# 构建
./build.command

# 离线自测：命令解析 / 计算器 / 文件搜索、节点图引擎（Shell/包内脚本/连线来源与参数/
# 每 workflow 环境变量隔离/截图与 Apple Music 动作/JSON 富结果/行布局）、音乐库搜索与播放队列、
# 资源包读写/导入导出/解压/文件图标、工作台模型与跨 flow 复制、开机自启动 plist 等
../Nicias.app/Contents/MacOS/Nicias --self-test

# 打开工作台 / 面板 / 设置 / 音乐库
../Nicias.app/Contents/MacOS/Nicias --show-workbench
../Nicias.app/Contents/MacOS/Nicias --show-palette '1+2*3'
../Nicias.app/Contents/MacOS/Nicias --show-settings
../Nicias.app/Contents/MacOS/Nicias --show-music
../Nicias.app/Contents/MacOS/Nicias --show-music delain

# 内存配置 + 临时 workflow 目录（开发测试，不碰真实配置和数据）
NICIAS_MEMORY_CONFIG=1 NICIAS_NO_PERMISSION_PROMPT=1 NICIAS_WORKFLOWS_DIR=/tmp/nicias-wf \
  ../Nicias.app/Contents/MacOS/Nicias --show-workbench
```

## 源码结构

- `Sources/Workflow.swift`：节点图模型（Workflow / WorkflowNode / WorkflowEdge / NodeKind）、连线与可达性逻辑
- `Sources/WorkflowStore.swift`：`.nicias` 资源包存储/导入导出/解压/图标/资源、节点图执行引擎、模板与脚本执行
- `Sources/WorkflowImportCLI.swift`：`--import-nicias` 命令行导入
- `Sources/DebugSupport.swift`：Terminal 调试日志 `NiciasLog`
- `Sources/WorkbenchController.swift`：节点图画布、卡片拖拽与端口连线、新建卡片、右侧检查器、资源面板、Terminal 日志盘、环境变量编辑、自动保存
- `Sources/Calculator.swift`：内置计算器（词法分析、递归下降解析、数学函数与结果格式化）
- `Sources/Models.swift`：配置、快捷键、结果条目、命令
- `Sources/Security.swift`：极简 `UserDefaults` 配置存储
- `Sources/LaunchAtLogin.swift`：开机自启动（`~/Library/LaunchAgents` 登录项）
- `Sources/HTMLTemplate.swift`：右栏预览的基础 HTML 模板
- `Sources/ImageTools.swift`：剪贴板图片读取与截图临时文件
- `Sources/QueryEngine.swift`：面板命令解析、默认三选（Bing/Google/本地文件）、节点图触发匹配、计算器
- `Sources/FileSearch.swift`：Spotlight `mdfind` 本地文件搜索与结果排序
- `Sources/SystemIntegration.swift`：动态热键注册、双击 Option、选中文本读取、自动粘贴、朗读、发音、HUD
- `Sources/PaletteController.swift`：主面板、音乐库模式、右侧预览与节点图执行展示
- `Sources/MusicLibrary.swift`：本地音乐库内存索引、搜索、封面缓存、Apple Music 预览视图与 AppleScript 动作控制
- `Sources/SettingsController.swift`：设置窗口（开机自启动、自动粘贴、主面板快捷键、权限）
- `Sources/AppDelegate.swift`：菜单栏、权限、触发分发、工作流热键、`.nicias` 打开 / 解压
- `Sources/SelfTest.swift`：离线自测
- `Tools/make_icon.swift`：应用图标绘制脚本（扁平矢量卷轴 + 羽毛笔）
- `Tools/make_workflow_icon.swift`：`.nicias` 归档文件图标绘制脚本（扁平矢量卷轴 + 工作流节点图）
