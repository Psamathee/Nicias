# Nicias

原生 macOS 菜单栏效率启动器 + 节点图 workflow 工作台。名字取自尼基阿斯（Nicias）。[图标](Artwork/IconPreview.png)将卷轴和羽毛笔合成字母 N，右下角盖一枚朱红回纹印。菜单栏使用随系统外观变色的单色版本。

- 应用：`../release/Nicias.app`（双击运行，无 Dock 图标，常驻菜单栏图标）
- 源码：`NiciasSource/`
- 构建：在 `NiciasSource/` 下执行 `./build.command`
- 自测：`../release/Nicias.app/Contents/MacOS/Nicias --self-test`。发布脚本会自动在临时目录运行离线自测，在线服务需单独验证。

构建需要 Swift 6.2 或更高版本。应用使用 Swift 6 语言模式和完整并发检查，部署目标为 macOS 13。自测使用模拟剪贴板和图标，避免依赖用户的桌面会话。

## 首次使用

1. 双击 `Nicias.app`。首次启动是干净的：不会自动生成 workflow，也不会自动导入任何东西。工作台是空的，需要你在工作台「导入…」里逐个导入 `.nicias` 资源包，或在「新建」里从零搭建。
2. 按 `⌥Space` 唤出主面板。空面板只显示输入对话框和「打开工作台」；普通搜索按「设置 → 默认结果」的顺序显示，输入合法算式时最上方还会出现计算器结果；`↑↓` 选择，`↵` 执行。
3. 面板输入 `wb` / `workbench` / `工作台`，或菜单栏图标 →「工作台…」/ 主菜单 `⌘E`，打开节点图画布。
4. 第一次使用工作流里的截图动作卡片时授予「屏幕录制」权限；使用选中文字输入 / 双击修饰键 / 自动粘贴时授予「辅助功能」权限。可在 设置… → 权限 里授权。第一次播放音乐库歌曲或运行「Apple Music」动作卡片时，系统会询问是否允许 Nicias 控制「音乐」，请到 系统设置 → 隐私与安全性 → 自动化 里允许。
5. API 密钥、服务地址等全部在各 workflow 的「固定环境变量」里自行添加（工作台 → 编辑环境变量），脚本用 `$KEY` 读取；应用本身不再保存任何翻译 / OCR 密钥，也没有钥匙串配置。

## 主面板基础行为

- **空面板**：只有输入框和一条「打开工作台」，不再显示快捷动作 / 设置等任何条目（设置仍在菜单栏图标菜单里）。
- **任意输入**：未命中命令或工作流时，初始设置提供以下结果。
  1. **Bing 搜索「输入」**：回车用系统默认浏览器打开，已运行的浏览器会新建标签页；
  2. **Google 搜索「输入」**：同上；
  3. **在 Mac 上查找「输入」**：高亮时按 `⇧`（或回车）让这一条的圆角矩形向下展开，内部列出本地文件子条目；再按 `⇧` 收起。
- **本地文件展开**：文件条目直接嵌在本地文件行展开后的圆角矩形里，面板随子条目数量向下长高（受屏幕高度限制，超出后可用滚轮 / 方向键滚动，选中子条目会自动滚进可视区）；`↑↓` 在子条目间移动，回车或鼠标单击文件即可在 Finder 中显示。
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

开启计算器时，算式结果显示在最上方，下方按设置列出启用的默认结果。

- **触发**：输入包含数字和数学符号的表达式（如 `1+2*3`、`(1+2)*3`、`sqrt(16)`、`2^10`、`50%`、`2pi`）；也可以用 `=` 前缀强制计算（如 `=42`、`= 2*3`）。普通单词和裸数字（`hello`、`42`）不会抢占 workflow / 搜索。
- **运算支持**：`+ - * /`（也识别 `× ÷ −`）、幂 `^` / `**`、括号、一元正负号、隐式乘法（`2(3+4)`、`2pi`、`2sin(pi/2)`）、后缀 `%` 与阶乘 `!`、二元 `%` 取模（后面跟操作数时，如 `10 % 3`）。
- **常量与函数**：`pi` / `π`、`e`、`tau`；`sqrt`、`cbrt`、`abs`、`sin`、`cos`、`tan`、`asin`、`acos`、`atan`、`atan2`、`sinh`、`cosh`、`tanh`、`ln`、`log`（可传底数：`log(8, 2)`）、`log10`、`log2`、`exp`、`floor`、`ceil`、`round`（可传小数位）、`trunc`、`sign`、`pow`、`hypot`、`mod`、`min`、`max`。
- **结果行为**：`↵` 复制结果（设置里开启自动粘贴时会同时粘贴）；`⇧↵` 预览算式；`⌘↵` 朗读结果；非法输入、除零和定义域错误不会显示计算条目。
- **优先级**：保留命令（`settings` / `wb` / `find`）和 workflow 关键词触发优先；在输入过程中出现不完整算式（如 `1+`）时会留在默认搜索项，不会误触发默认回退 workflow。已安装默认回退查词 flow 时，完整算式仍由计算器接管。
- **格式化**：整数与接近整数的结果不带 `.0`；浮点误差会收敛（`0.1+0.2` → `0.3`），普通范围显示最多 12 位有效数字，过大/过小使用科学计数法。

## 音乐库（默认 ⌃⌘↩）

默认按 `⌃⌘↩`（Control + Command + Return）打开内置 Apple Music 音乐库，菜单栏图标菜单里也有「音乐库」入口。

- **专辑 → 歌曲层级**：主条目是专辑，展开后的子条目是具体歌曲。空搜索列出全部专辑（折叠，底部显示共多少张专辑 / 多少首歌）。
- **搜索语义**：
  - **命中艺人**：列出该艺人的全部专辑条目（折叠），在专辑条目上按 `⇧` 展开该专辑的全部歌曲；再按 `⇧` 收起。
  - **命中具体歌曲**：自动展开命中的专辑，只显示命中的歌曲子条目（专辑行高亮，`↓` / `↵` 进入歌曲）。
  - **只命中专辑**：专辑条目保持折叠，`⇧` 或 `↵` 展开该专辑全部歌曲。
  - **跨字段关键词**（例如 `delain frozen`）：按艺人 + 专辑或歌曲字段联合匹配，歌曲命中时同样展开对应专辑。
  - 同一专辑目录里的合唱 / feat. 曲目（艺人标签不同）会归入同一张专辑，不会拆成重复专辑。
- **播放与操作**：`↑↓` 选择专辑或歌曲；专辑上 `↵` 进入歌曲（折叠专辑会先展开并选中第一首），歌曲上 `↵` 用系统「音乐」App 播放；`Esc` 关闭。
- **多碟排序** 按碟号、碟内曲号排列，支持 `1-03`、`2-01` 文件名和 `CD1`、`Disc 2` 目录。缺少编号时尝试读取音频标签。子行显示碟号，右侧预览按当前碟显示曲序，搜索只命中单曲时仍使用整张专辑。
- **按专辑顺序播放** 先核对并复用 Nicias 标记的播放列表。换专辑时按专辑名批量匹配，再按本地文件路径确认顺序。不会清理没有标记的同名列表。新队列创建时会关闭随机播放。
- **切歌** 使用 Assistant 工作流的上一首和下一首时，根据当前歌曲定位相邻曲目，支持跨碟，首尾会提示。若 Music 无法建立完整列表，Nicias 会提示并保留内存队列，此时可用 Nicias 快捷键切换，系统自动连播取决于 Music 的队列状态。
- **专辑 / 歌曲层级配色**：展开专辑时，专辑标题行使用接近面板底色的低调表面和细描边；歌曲子条目使用稍亮的独立圆角背景，不再是一整块蓝色；选中的歌曲子条目才显示强调色。
- **右侧预览**：高亮专辑时显示大专辑封面、专辑名、艺人、总时长、歌曲数量、平均时长和格式；高亮歌曲时显示歌曲封面、歌名、艺人、专辑、时长、曲目（第几首 / 专辑总曲目）、专辑曲目数和格式。没有内嵌封面的专辑会显示按专辑配色生成的渐变占位图。
- **本地索引与性能** 首次打开时扫描 Music 和旧版 iTunes 的本地媒体目录，最多同时读取 8 个文件的元数据。专辑分组与顺序在内存中复用。
- **封面缓存** 选中时在后台解码最长边 768 像素的缩略图，内存缓存限制为 24 张、64 MiB，关闭面板时清空。Nicias 不另存索引或封面。
- **播放权限**：播放通过 AppleScript 调用 Music 的 `play` 命令，不会把已在媒体库里的文件重复导入；首次需要允许 Nicias 控制「音乐」（自动化权限）。如果拒绝过，运行时提示会告知去 系统设置 → 隐私与安全性 → 自动化 重新打开。

## 工作台：节点图画布

打开工作台后是三栏布局：

- **左侧**：workflow 列表（启用开关、新建、复制、导入/导出、上移/下移、删除）
- **中间**：节点画布 + 工具栏（添加卡片、添加资源…、复制 / 粘贴 / 创建副本 / 删除）+ 左下角缩放控件（`−` / 当前百分比 / `+`，快捷键 `⌘-`、`⌘+`、`⌘0`，缩放范围 40%–200%）
- **右侧**：选中多张卡片时显示多选面板（批量复制/剪切/副本/粘贴/删除）；选中一张卡片时显示卡片参数和连线；点击空白处显示 workflow 基本设置、自定义图标、资源包内容和搭建提示
- **底部**：状态、测试输入、测试运行、保存并生效

工作流配置和包内脚本文本在停止编辑 0.55 秒后一起保存。切换工作流时，尚未写入的脚本按工作流 ID 和文件路径分别保留。测试运行、导出、关闭工作台或退出应用前，Nicias 会先提交待保存的修改。

保存失败时，工作台会尝试恢复本批已写入的文件，保留内存草稿并在底部显示错误。修复问题后点击「保存并生效」即可重试。在成功保存前请勿强制退出应用。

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
- **分叉与汇合** 按连线顺序逐个走完分支。多条路径汇合时，卡片只接收最先到达的输入，每次运行只执行一次。后到的连线会跳过，也不会再读取选区或剪贴板。
- **输入快照** 分叉时，各分支继承上游已经读取的选区、剪贴板内容和连线参数。在一条分支上重新读取输入，只会更新这条路径的快照。若路径上没有剪贴板快照，脚本和引用 `{clipboard}` 的模板会读取当时的系统剪贴板。
- **多触发器共用**：多个触发卡片可以连到同一个下游卡片，例如默认「智能翻译」里 4 个触发卡片共用同一个「智能翻译」卡片
- **断开连线**：选中卡片，在右侧「连线」里点对应条目的 ×；或在卡片右键菜单选「断开所有连线」/「删除卡片」
- **环路保护**：不能连出环，也不能重复连同一对卡片
- **跳过卡片**：卡片「启用」开关关掉后，载荷会原样传给下游；整个 workflow 停用后所有触发失效

### 多选、复制与跨 flow 粘贴

- **点选**：单击卡片选中；按住 `⌘` 或 `⇧` 再点卡片可追加/取消选中
- **框选**：在画布空白处按住拖动拉出选框，框内（与选框相交）的卡片全部选中；按住 `⇧`/`⌘` 框选则追加到已有选择
- **移动多张**：拖动任意一张已选卡片，所有已选卡片一起移动，到达画布边界时保持彼此的间距。位置保存在 `workflow.json`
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
- **未匹配输入回退**：这是可选的兜底触发卡片：当面板输入不是保留命令、也没有匹配任何关键词时，才由它接管整段输入。它不需要关键词，但会优先于设置中的默认结果；普通流程一般不需要添加。如果希望这个兜底流程在面板里先显示自定义条目，同样可设置 Title / Subtitle1 / Subtitle2 / 图标。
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
- **连续输入** 普通网页建议、计算结果和关键词提示直接显示。文件搜索等待 180 毫秒，关键词或默认回退触发的面板工作流等待 220 毫秒。独立输入框沿用触发卡片设置的延迟。输入改变、切换模式或关闭面板后，上一条查询的结果和错误都不会覆盖新内容。
- **本地文件搜索** 每个 Spotlight 搜索目录最多等待 10 秒。候选达到上限或查询取消时会终止对应的搜索进程。
- **右侧富文本预览窗**：词典词条按 `⇧` 打开右侧 WebKit 预览（保留原词典 HTML 结构、图片与排版），统一注入深色半透明底 + 白字样式，与面板 HUD 风格一致；打开时左侧列表自动缩窄到 500pt、预览区 520pt，面板按预览内容向下扩展（上限 780pt，超出在预览窗内滚动）；左栏缩窄后标题 / 副标题仍按两行 + 省略号截断。

一条流是否打开面板由卡片图决定：

- 流里（从触发的可达路径上）有启用的「结果输出到面板」→ 触发后在面板中显示结果
- 没有「结果输出到面板」但有复制/通知/朗读/打开链接 → 后台静默执行相应动作
- 两者都没有 → 运行时报错提示没有输出

## Terminal 日志盘与 Debug

工作台底部是 Terminal 调试日志盘（可点右侧箭头收起/展开），记录：

- 工作流开始和完成、触发卡片、面板结果数量（INFO）
- 失败原因、权限问题、配置/快捷键提示（ERROR / WARN）
- 开启 **Debug** 后还会显示执行卡片、输入来源、参数个数、输入和透传输出摘要、延迟与工作目录（DEBUG）。摘要可能含有选中文本或剪贴板内容。
- 应用只在内存中保留最近 600 条日志，可点「清空」。日志同时输出到标准错误流（stderr）。Nicias 本身不创建日志文件。如果自行将 stderr 重定向到文件，请另行配置文件轮替。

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
- 源码包在 `scripts/rust-build.json` 中声明输入和输出，例如 `{"Trans_Trim.rs":["trim_txt"]}`。导入时由用户确认来源，用本机 rustc 在后台编译，全部目标通过后安装该包。工作台支持取消。源码包导出不含生成的 bin 目录。普通包维持原有行为。
- 只有在确认删除后才立即删除本机已安装的包及其配置。删除工作流不会移除外部的 .nicias 归档。
- 批量替换工作流的命令行入口 `--import-nicias` 只在明确提供 `--trust-rust` 时编译已核实的源码。这个入口会替换工作流库并备份旧库，日常追加导入请用工作台。
- 「导出…」生成单文件 ZIP 归档，扩展名为 `.nicias`。未勾选「导出值」的变量只在导出副本中清空。
- 「导入…」为单文件归档分配新 ID，在工作流目录内解压一次，验证后将整个目录移到最终位置。已安装的目录是执行脚本的工作目录，临时输入目录只存放传给脚本的文本或图片。导入旧版文件夹和主动复制工作流时才创建独立的资源副本。
- 当前正在使用的 workflow 仍以内部资源包文件夹（`Workflows/<UUID>.nicias/`）存放；只有「导出…」给你拿到外面的 `.nicias` 是单文件包
- **专属文件图标**使用暖白底、墨灰卷轴和浅色羽毛笔，小尺寸下简化羽毛切口。应用通过 `CFBundleTypeIconFile` 和 `UTTypeIconFile` 为 `local.nicias.workflow` 注册 `NiciasWorkflow.icns`。
- **拖放导入**：从访达拖一个或多个本地 .nicias 到工作台。按拖入顺序排队，同一批次忽略重复路径及无关格式。每批源码包只确认一次，原文件留在原处。
- **双击打开归档**：`.nicias` 已注册为默认由 Nicias 打开；在 Finder 双击或选中多个文件右键「打开方式 → Nicias」时，会自动导入这些包（分配新 ID、解压安装）、保存到当前 workflow 列表，并打开工作台直接选中最后导入的 workflow。应用刚启动时收到的打开事件会先排队，初始化完成后再处理
- **右键用系统归档实用工具解压**：`.nicias` 的 UTI 现在声明遵循 `public.zip-archive`（MIME `application/zip`），因此在 Finder 右键「打开方式」里也会出现 macOS 自带的 **归档实用工具（Archive Utility）**；默认打开方式仍是 Nicias
- **导出时写入文件图标**。导出时，`NSWorkspace.setIcon` 会把图标写入归档文件的 Finder 元数据。旧归档如果保留着先前的自定义图标，重新导出即可使用新版图标。
- 如果 Finder 仍显示缓存的旧图标，启动新版 Nicias 后重新打开文件夹窗口。
- **解压 `.nicias`**：菜单栏 →「解压 .nicias 归档…」，或工作台左侧「解压…」按钮；选择单文件 `.nicias` 后会解压到源文件旁的同名文件夹（自动展平内部 `<UUID>.nicias/` 包装层，直接得到 `workflow.json + icon.png + scripts/ + resources/ + bin/`），同名目录已存在时自动使用 `-2 / -3` 后缀并在 Finder 中显示

命令行替换导入（把旧 workflow 目录整体备份为 `Workflows-backup-时间戳`，再只加载传入的 `.nicias`）：

```bash
/路径/Nicias.app/Contents/MacOS/Nicias --import-nicias A.nicias B.nicias …
```

导入时若快捷键触发卡片直接连到文本处理卡片且没有输入来源，会自动设为「面板输入 + 0.5 秒防抖」；其它触发保持原样。
- 启动时**不会自动生成默认 workflow**，也不会自动导入任何旧包或密钥

## 应用内置功能与配置

在面板输入 `设置` 或 `settings`，也可从菜单栏进入设置。原有主面板快捷键和自动粘贴偏好会保留。

- **通用** 可更改主面板和音乐库的全局快捷键，或用 Delete 清除。关闭音乐库会移除它的菜单入口并释放热键，保留原组合键供再次开启时使用。工作流里的 Apple Music 动作不受影响。
- **计算器与本地文件搜索** 可分别关闭。仅隐藏本地文件结果行时，`find 报告` 仍能搜索。关闭文件搜索功能后，`find` 可由同名工作流接管。
- **默认结果** 初始顺序为 Bing、Google、本地文件。可逐行开关、上移、下移，网页行可更名、更换预设、添加或移除。要让第一行使用百度，选第一行「预设 → 百度」，点击「保存」。恢复默认列表后也要保存才能生效。
- **自定义网页** 选择「添加搜索 → 自定义搜索」，输入名称及 HTTP 或 HTTPS 网址，如 `https://www.baidu.com/s?wd={query}`。占位符必须在域名之后。Nicias 只对输入文字编码，按回车才会打开网页。模板存放在本机偏好设置里，请勿填入密钥。
- **匹配顺序** 设置与工作台命令、启用的 `find` 前缀、工作流关键词、启用的计算器、工作流默认回退、默认结果。关闭全部结果行后仍可输入 `wb` 或 `设置`。
- **权限** 显示当前版本、应用路径和本进程的实际授权状态。回到设置窗口会重新检查。截图快捷键的注册情况可在「通用 → 全局快捷键 → 截图工作流快捷键」展开查看，同一组合键只显示一行，未注册的快捷键可以重试。开机启动开关即时生效，其他设置点击「保存」或按 `⌘S` 后生效。

### 快捷键、权限与退出

- 工作台保存后只更新发生变化的快捷键。同一物理按键和修饰键即使显示名称不同也算冲突。修改主面板或音乐库快捷键时，应用先尝试注册所有新键，注册或保存失败会保留两处原键。
- 双击修饰键需要连续按下并松开同一个物理键。第一次松开到第二次按下的间隔须大于 10 毫秒且不超过 450 毫秒，第二次松开时触发。中途按下其他键会取消这次手势。
- 仅在有启用的双击触发器时，应用才会约每 2 秒检查一次辅助功能授权和监听状态。停用最后一个触发器会停止监听并移除计时器。回到应用时会刷新可见设置窗口内的权限状态。
- 快捷键、菜单和权限设置共享同一套授权流程。每次启动后首次需要录屏或辅助功能时，只发起系统请求，不叠加确认框或跳转。若系统没有弹窗，在「设置 → 权限」点对应行的「重新申请」。首次录屏走 ScreenCaptureKit，重试走 Core Graphics。「前往设置」仅打开权限页面。再次触发仍缺少权限的快捷键时，Nicias 只提供一个确认框。授权后请重新触发操作。
- 首次控制「音乐」时系统可能显示自动化授权提示。首次拒绝后不追加弹窗。也可在「自动化 · 音乐」中显式发起授权，必要时打开「音乐」，无需先播放歌曲。
- 退出前先保存工作台。若保存失败，选择「返回工作台」可继续编辑，快捷键和任务仍然有效。确认退出后应用会注销快捷键、移除监听、取消任务，并最多等待 3 秒清理后台任务。

## 自测与调试

```bash
# 构建
./build.command

# 离线自测：命令解析 / 计算器 / 文件搜索、节点图引擎（Shell/包内脚本/连线来源与参数/
# 每 workflow 环境变量隔离/截图与 Apple Music 动作/JSON 富结果/行布局）、音乐库搜索与播放队列、
# 资源包读写/导入导出/解压/文件图标、工作台模型与跨 flow 复制、开机自启动 plist、
# 模拟快捷键注册与权限变化、双击判定、退出清理等
../release/Nicias.app/Contents/MacOS/Nicias --self-test

# 打开工作台 / 面板 / 设置 / 音乐库
../release/Nicias.app/Contents/MacOS/Nicias --show-workbench
../release/Nicias.app/Contents/MacOS/Nicias --show-palette '1+2*3'
../release/Nicias.app/Contents/MacOS/Nicias --show-settings
../release/Nicias.app/Contents/MacOS/Nicias --show-music
../release/Nicias.app/Contents/MacOS/Nicias --show-music delain

# 内存配置 + 临时 workflow 目录（开发测试，不碰真实配置和数据）
NICIAS_MEMORY_CONFIG=1 NICIAS_NO_PERMISSION_PROMPT=1 NICIAS_WORKFLOWS_DIR=/tmp/nicias-wf \
  ../release/Nicias.app/Contents/MacOS/Nicias --show-workbench
```

## 源码结构

- `Sources/Workflow.swift`：节点图模型（Workflow / WorkflowNode / WorkflowEdge / NodeKind）、连线与可达性逻辑
- `Sources/WorkflowStore.swift` 负责工作流目录、增量保存与回滚。`WorkflowArchive.swift` 处理导入导出，`WorkflowResources.swift` 管理包内路径、图标和资源。
- `Sources/WorkflowEngine.swift` 按连线顺序遍历节点图，控制延迟、取消和结果汇总。`WorkflowInputs.swift` 负责触发输入和各条路径上的输入快照。
- `Sources/WorkflowNodeExecutor.swift` 执行单张卡片。`WorkflowTemplate.swift` 负责占位符和 URL 编码。
- `Sources/WorkflowScriptRunner.swift` 准备命令、环境变量和临时输入文件。`WorkflowProcess.swift` 管理进程启动、输出、超时和取消。
- `Sources/WorkflowResultParser.swift` 在主线程之外将纯文本或 JSON 转为面板条目。`WorkflowSelfTest.swift` 覆盖分支、解析、脚本和长链测试。
- `Sources/WorkflowImportCLI.swift`：`--import-nicias` 命令行导入
- `Sources/DebugSupport.swift`：Terminal 调试日志 `NiciasLog`
- `Sources/WorkbenchController.swift` 管理窗口和快捷键。`WorkbenchView.swift` 组合侧栏、工具栏和编辑区，`WorkbenchTerminal.swift` 显示日志。
- `Sources/WorkbenchModel.swift` 管理选择和编辑状态。`WorkbenchAutosave.swift` 合并待保存的修改，`WorkbenchPackages.swift` 处理资源包操作。
- `Sources/WorkbenchCanvas.swift` 绘制画布，`WorkbenchCanvasGeometry.swift` 计算连线和拖动边界，`WorkbenchNodeCard.swift` 处理卡片手势。
- `Sources/WorkbenchGraphEditing.swift` 修改卡片和连线，`WorkbenchClipboard.swift` 处理多选、剪切和跨工作流复制。
- `Sources/WorkbenchBindings.swift` 按 ID 绑定编辑目标。`WorkbenchInspector.swift` 和 `WorkbenchNodeInspector.swift` 管理右侧检查器，`WorkbenchEditors.swift` 负责脚本和环境变量编辑。
- `Sources/WorkbenchSelfTest.swift` 验证切换编辑目标、自动保存、回滚和画布定位。
- `Sources/Calculator.swift`：内置计算器（词法分析、递归下降解析、数学函数与结果格式化）
- `Sources/Models.swift`：配置、快捷键、结果条目、命令
- `Sources/Security.swift`：极简 `UserDefaults` 配置存储
- `Sources/LaunchAtLogin.swift`：开机自启动（`~/Library/LaunchAgents` 登录项）
- `Sources/HTMLTemplate.swift`：右栏预览的基础 HTML 模板
- `Sources/ImageTools.swift`：剪贴板图片读取与截图临时文件
- `Sources/QueryEngine.swift`：面板命令解析、可配置的默认搜索结果、节点图触发匹配、计算器
- `Sources/FileSearch.swift`：Spotlight `mdfind` 本地文件搜索与结果排序
- `Sources/SystemIntegration.swift` 处理选中文本读取、自动粘贴、朗读、发音和 HUD。
- `Sources/PaletteController.swift` 管理窗口和面板的显示、切换、清理。`PaletteSearch.swift` 处理输入和工作流执行，`PaletteRequest.swift` 取消旧请求并拦截迟到的结果或错误。
- `Sources/PaletteResults.swift` 管理结果列表与面板尺寸，`PaletteRowLayout.swift` 测量文字并缓存当前结果的布局，`PaletteResultCell.swift` 绘制主行和子项。
- `Sources/PaletteActions.swift` 处理键盘、点击和文件展开。`PalettePreview.swift` 按需创建和释放网页预览，`PaletteMusic.swift` 在后台筛选专辑与歌曲。
- `Sources/PaletteSelfTest.swift` 验证请求替换、触发器匹配、布局缓存、音乐库扫描取消和文件候选数量限制。
- `Sources/MusicLibrary.swift`：本地音乐库内存索引、搜索、封面缓存、Apple Music 预览视图与 AppleScript 动作控制
- `Sources/SettingsController.swift` 管理设置窗口。 `BuiltInSettings.swift` 定义内置功能与网址模板，`DefaultResultsSettings.swift` 编辑默认结果，`BuiltInSettingsSelfTest.swift` 检查偏好迁移与搜索行为。
- `Sources/AppDelegate.swift` 管理启动、打开归档、切回应用和退出。`AppTasks.swift` 负责跟踪任务和等待清理。
- `Sources/AppMenus.swift` 管理菜单与归档解压，`AppWindows.swift` 管理设置和工作台，`AppTriggers.swift` 分发命令与工作流。
- `Sources/AppHotKeys.swift` 规划快捷键并增量注册。`DoubleTapMonitor.swift` 识别双击，`AppPermissions.swift` 管理权限与监听状态，`AppAlerts.swift` 显示提示。
- `Sources/AppSelfTest.swift` 使用模拟快捷键和权限状态测试注册回退、手势识别、权限预检与任务清理。
- `Sources/SelfTest.swift`：离线自测
- `Tools/IconBuilder.swift` 使用 Image I/O 生成并校验应用和工作流的多尺寸 ICNS 图标。
- `Tools/Monogram.swift` 定义字标的矢量路径和配色。`Tools/make_icon.swift` 和 `Tools/make_workflow_icon.swift` 分别绘制应用字标底板和归档卷轴。
- `Tools/MenuIcon.swift` 单独绘制 18 和 36 像素的菜单栏模板图标。
