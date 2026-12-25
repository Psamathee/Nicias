# Nicias 图标

![左侧为应用，右侧为工作流归档](IconPreview.png)

应用图标中字母 N 的两端取自卷轴的卷边，斜笔中留出一支羽毛笔。右下角的小印刻有希腊回纹。墨灰（`#29353A`）和纸白（`#F6EFDF`）在应用与文件上互换，朱红（`#B55743`）只用于印章。

[Monogram.swift](../Tools/Monogram.swift) 中的贝塞尔曲线是字标的源文件。16 和 32 点版本加粗竖笔，简化卷边、羽毛和印章。菜单栏复用小尺寸字标，去掉印章，交给 macOS 着色。

[工作流归档图标](../Tools/make_workflow_icon.swift) 在纸白底上绘制墨灰卷轴。羽毛笔斜穿卷轴，右下角留一枚朱印。小尺寸只保留羽毛轮廓和笔杆。

从仓库根目录运行 `./scripts/build.sh` 即可生成全套图标并打包。构建过程只需要 Swift、Core Graphics 和 Image I/O，预览图不参与构建。
