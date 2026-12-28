# Git Assistant

一款常驻 macOS 菜单栏的本地 Git 客户端。点一下松鼠图标，就能查看多个仓库的分支和未提交文件，按日期回顾自己的提交，或把一周的工作按项目导出为 TXT。

**macOS 13+** · **Swift / AppKit** · **系统 Git** · **无第三方包依赖**

[构建与安装](#构建与安装) · [使用指南](Docs/Guide.md) · [统计口径](Docs/Guide.md#统计口径) · [对项目的影响](Docs/Guide.md#对项目的影响)

![Git Assistant 主窗口，展示项目侧栏、分支选择、提交统计和 iTerm2 入口](Docs/Preview/21-Terminal.png)

## 用它整理一周的提交

1. 按 **⌘O** 添加本地仓库，也可以把多个项目文件夹拖进窗口。
2. 打开侧栏的 **全部项目统计**。默认包含所有项目，点 **统计项目** 可以只勾选这次需要的仓库。
3. 选 **仅自己** 和 **周**，查看从周一到周日的全部提交。要跨周或跨月时，选 **自选** 并指定起止日期，首尾两天都计入。
4. 点 **导出** 核对预览，再选保存位置。UTF-8 文本按项目分组，包含各项目小计、总计以及每条提交的时间、作者、邮箱、完整 ID 和标题。收起的项目也会导出。

| 勾选本次统计的项目 | 保存前预览 TXT |
| --- | --- |
| ![项目选择弹窗](Docs/Preview/18-ProjectPicker.png) | ![按项目分组的导出预览](Docs/Preview/20-ExportPreview.png) |

**统计范围**　单个项目按正在查看的分支统计。全部项目统计覆盖各仓库的所有本地分支和分离的 HEAD，同一仓库内共享的提交只计一次。「仅自己」按各仓库的 `user.email` 匹配作者，日期按 Mac 当前时区和 Git 提交者时间计算。详见[统计口径](Docs/Guide.md#统计口径)。

## 日常操作

| 想做什么 | 操作 |
| --- | --- |
| 查看项目状态 | 按 **⌘F** 搜索项目，点未提交数量查看暂存、未暂存和未跟踪的文件 |
| 查看其他分支 | 按 **⌘B** 搜索和预览分支，预览时保留当前工作区。正式切换前会检查本地变更 |
| 切换记录与统计 | **⌘1** 查看提交记录，**⌘2** 按日、周、月或自选范围统计，图表和列表使用相同的时间范围 |
| 打开项目目录 | **⌘T** 用所选终端打开，**⌘E** 用所选编辑器打开。下拉菜单可选择已安装的 iTerm2、VS Code、Cursor 等应用 |
| 显示或收起窗口 | 单击菜单栏松鼠图标。按 **⌘,** 设置登录时自动启动，按 **⌘Q** 退出 |

应用使用 `/usr/bin/git` 读取本机已有的历史，不主动执行 fetch 或 push。正式切换分支会执行 `git switch`。从侧栏移除项目只会删除应用中的记录，磁盘上的仓库会保留。

## 构建与安装

在 macOS 13 或更高版本上准备支持 Swift 5.9 或更高版本的 Xcode 开发工具，并确认 `/usr/bin/git` 可用。在终端中执行以下命令。

```sh
git clone https://github.com/linzheng99/git-assistant.git
cd git-assistant
./Scripts/package.sh
./Scripts/make-dmg.sh
open "dist/Git Assistant-1.5.0.dmg"
```

把磁盘映像中的 **Git Assistant** 拖入「应用程序」即可安装。只想本地试用时，执行完 `package.sh` 后可直接运行 `open "dist/Git Assistant.app"`。脚本使用本地临时签名，未做 Apple 公证。应用和安装包生成在 `dist/`，由本机构建。

## 开发与验证

| 目录 | 内容 |
| --- | --- |
| [Sources/GitCore](Sources/GitCore) | Git 命令、工作区状态、分支切换检查、提交统计与文本导出 |
| [Sources/GitAssistant](Sources/GitAssistant) | AppKit 窗口、菜单栏、统计图表和应用偏好 |
| [Tests/GitCoreTests](Tests/GitCoreTests) | 使用临时仓库的核心测试 |
| [Scripts](Scripts) | 图标与应用打包、DMG 制作、界面测试和示例数据 |

```sh
swift test
./Scripts/verify-ui.sh
```

界面测试需要已登录的 Mac 图形会话和 `/usr/bin/python3`。脚本使用隔离的项目列表和临时仓库，模拟登录项和外部应用调用。完成后会打印截图与日志所在目录。本文截图来自这些示例项目，详见[界面复测说明](Docs/Guide.md#界面复测)。
