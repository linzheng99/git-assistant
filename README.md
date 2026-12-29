<div align="center">
  <img src="Docs/Preview/Logo.png" width="152" height="152" alt="Git Assistant 金橙色折纸松鼠图标">
  <h1>Git Assistant</h1>
  <p><b>Mac 菜单栏里的 Git 助手，查分支、看改动，把多个仓库的提交整理成一份 Excel 报表。</b></p>
  <p><strong><a href="https://github.com/linzheng99/git-assistant/releases/download/v1.7.1/Git-Assistant-1.7.1-arm64.dmg">↓ 下载 Git Assistant 1.7.1</a></strong> · Apple 芯片 · macOS 13+ · DMG 约 3 MB</p>
  <p><a href="#快速开始">快速开始</a> · <a href="#跨项目导出">跨项目导出</a> · <a href="#设置">设置</a> · <a href="#快捷键">快捷键</a> · <a href="Docs/Guide.md">使用指南</a></p>
  <a href="https://github.com/linzheng99/git-assistant/releases/tag/v1.7.1"><img src="https://img.shields.io/badge/version-1.7.1-0969da?style=flat-square" alt="查看 1.7.1 更新说明"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/macOS-13%2B-24292f?style=flat-square&amp;logo=apple" alt="macOS 13+"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-5.9%2B-f05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Swift 5.9+"></a>
  <a href="https://github.com/linzheng99/git-assistant/stargazers"><img src="https://img.shields.io/github/stars/linzheng99/git-assistant?style=flat-square" alt="GitHub Stars"></a>
</div>

<p align="center">
  <img src="Docs/Preview/21-Terminal.png" alt="Git Assistant 项目侧栏、分支、提交趋势和时间线" width="1000">
</p>

> 💡 点一下菜单栏的小松鼠展开窗口，再点一下收起。右键点松鼠可选「设置」，也可以在应用内按 <kbd>⌘,</kbd> [打开设置](#设置)。

## 功能

- **多项目管理**　把仓库拖进窗口，在侧栏查看各项目的当前分支和未提交文件数。
- **本地刷新**　窗口打开时，在终端完成的提交会自动出现在当前仓库。也可以点「刷新」或按 <kbd>⌘R</kbd> [立即读取新提交](Docs/Guide.md#刷新提交记录)（源码版 1.7.2）。
- **分支预览**　搜索本地和远程跟踪分支，先看提交再决定是否切换。切换前自动检查本地改动。
- **提交回顾**　按日、周、月或自选日期查看提交。点复制图标即可复制完整提交 ID、标题和多行正文，按住 **⌥** 点击只复制 ID。
- **跨项目统计**　默认统计全部项目，也能只勾选几个仓库，按各项目的 Git 邮箱筛选自己的提交。
- **Excel 导出**　先看汇总，再按项目查看明细。工作簿支持表头冻结、列筛选和表间跳转，也可导出 TXT。
- **终端与编辑器**　直接在项目根目录打开 iTerm2、系统终端、VS Code 或 Cursor，应用会记住你的选择。

## 快速开始

1. 在搭载 Apple 芯片的 Mac 上[下载 1.7.1 安装包](https://github.com/linzheng99/git-assistant/releases/download/v1.7.1/Git-Assistant-1.7.1-arm64.dmg)，需要 macOS 13 或更高版本。
2. 打开 DMG，将 **Git Assistant** 拖入「应用程序」。升级前请先退出旧版本。
3. 打开应用，按 **⌘O** 选择本地仓库，或把多个项目文件夹拖进窗口。按 **⌘B** 预览分支，按 **⌘2** 查看统计。

应用调用系统 Git，若 macOS 提示缺少命令行工具，请按提示安装。安装包使用本地临时签名，未经 Apple 公证。[查看更新说明和 SHA-256 校验值](https://github.com/linzheng99/git-assistant/releases/tag/v1.7.1)

<details>
<summary><strong>从源码运行或自行制作安装包</strong></summary>

需要 macOS 13 或更高版本及包含 Swift 5.9 或更高版本的 Xcode 命令行工具。Git Assistant 使用 Swift 和 AppKit 构建，调用系统自带的 Git 和 zip，无第三方包依赖。

```bash
git clone https://github.com/linzheng99/git-assistant.git
cd git-assistant
./Scripts/package.sh
open "dist/Git Assistant.app"
```

如需生成 DMG，在同一项目目录中运行以下命令。

```bash
./Scripts/make-dmg.sh
open "dist/Git Assistant-1.7.2.dmg"
```

构建产物保存在 `dist/`。

</details>

## 跨项目导出

写周报时，选「周」就能查看周一到周日的全部提交。如果一次迭代跨了几周，可以自选日期。以商户后台和订单接口为例，三个步骤就能把两个仓库的提交合并到一份 Excel 工作簿里。

1. 打开 **全部项目统计**，点 **统计项目**，只勾选 `merchant-portal` 和 `order-api`，点 **应用**。
2. 选择 **仅自己**，点 **自选**，把日期设为 12 月 1 日至 29 日，点 **查看**。图表和下方列表都包含首尾两天的提交。
3. 点 **导出**，在汇总里双击项目行核对明细，再点 **导出** 保存为 `.xlsx`。列表中收起的项目也会导出。

| 选择参与统计的项目 | 预览 Excel 汇总 |
| --- | --- |
| [![勾选商户后台和订单接口](Docs/Preview/18-ProjectPicker.png)](Docs/Preview/18-ProjectPicker.png) | [![汇总表和工作表入口](Docs/Preview/20-ExportPreview.png)](Docs/Preview/20-ExportPreview.png) |

这次选中的两个仓库各有一次提交，工作簿里有三张表。

```text
所选项目_2026-12-01_2026-12-29.xlsx
├── 汇总               各项目的提交次数、最近提交时间和明细链接
├── merchant-portal    商户后台的提交记录
└── order-api          订单接口的提交记录
```

[查看项目明细表](Docs/Preview/22-Worksheet.png) · [自选日期范围](Docs/Preview/14-RangePicker.png) · [更多导出选项](Docs/Guide.md#查看与导出提交)

## 统计口径

| 场景 | 统计范围 |
| --- | --- |
| 单个项目 | 当前查看的分支，预览其他分支时统计随之切换 |
| 全部项目 | 每个所选仓库的所有本地分支和分离的 HEAD，同一仓库内共享的提交只计一次 |
| 仅自己 | 用各仓库生效的 `user.email` 匹配提交作者邮箱，跨项目统计会提示跳过缺少邮箱的仓库 |
| 日期范围 | 按 Git 提交者时间和 Mac 当前时区计算。周从周一开始，月覆盖整个自然月 |

应用读取本机已有的 Git 历史，不会自动执行 `git fetch` 或 `git push`。预览分支会保留当前工作区，确认切换时才执行 `git switch`。从侧栏移除项目会保留磁盘上的仓库。[了解分支切换与本地数据](Docs/Guide.md#对项目的影响)

## 设置

点左下角的齿轮，就能在同一页配置开机启动、默认应用和快捷键。还没添加项目也可以先设置。

- **开机自动启动**　开启后，每次登录当前 Mac 账户时都会启动 Git Assistant。需要系统批准时，点「管理登录项」[查看或更改授权](Docs/Guide.md#菜单栏和开机自动启动)。
- **默认应用**　例如，选好 iTerm2 和 VS Code 后，按 <kbd>⌘T</kbd> 就能在项目根目录打开 iTerm2，按 <kbd>⌘E</kbd> 用 VS Code 打开项目。所有项目共用这两项偏好。

<p align="center">
  <a href="Docs/Preview/13-Settings.png"><img src="Docs/Preview/13-Settings.png" width="760" alt="Git Assistant 设置页，可管理登录项、选择默认终端和编辑器、修改 12 个快捷键"></a>
</p>

## 快捷键

下方 12 个快捷键都能修改，只在 Git Assistant 内生效。比如想用 <kbd>⇧⌘K</kbd> 搜索项目，在「常用快捷键」里点「搜索项目」右侧的 <kbd>⌘F</kbd>，再按 <kbd>⇧⌘K</kbd>。新组合会自动保存，菜单和按钮提示也会一起更新。

按 <kbd>Esc</kbd> 可以取消录入。遇到[快捷键冲突](Docs/Preview/23-Shortcut.png)时，原组合会保留。点「恢复默认」可重置全部快捷键，也可以[撤销这次恢复](Docs/Guide.md#自定义快捷键)。

| 默认按键 | 操作 | 默认按键 | 操作 |
| --- | --- | --- | --- |
| **⌘O** | 添加项目 | **⌘F** | 搜索项目 |
| **⌘[** | 上一个项目 | **⌘]** | 下一个项目 |
| **⌘B** | 选择分支 | **⌘R** | 刷新项目 |
| **⌘1** | 提交记录 | **⌘2** | 提交统计 |
| **⌘T** | 在终端打开 | **⌘E** | 在编辑器打开 |
| **⌘,** | 设置 | **⌘Q** | 退出应用 |

## 开发与验证

[GitCore](Sources/GitCore) 负责 Git 读取、分支切换、提交索引和报告生成。[GitAssistant](Sources/GitAssistant) 负责菜单栏与 AppKit 界面。收起或最小化窗口时会暂停后台读取，再次打开时增量更新索引。

```bash
swift test                                 # 使用临时仓库运行核心测试
./Scripts/verify-ui.sh                     # 验证界面交互、导出文件并生成截图
GA_SETTINGS_ONLY=1 ./Scripts/verify-ui.sh  # 只验证设置页
```

界面测试需要已登录的 Mac 图形会话和 `/usr/bin/python3`。本文截图来自测试脚本生成的示例项目。[查看界面复测说明](Docs/Guide.md#界面复测)
