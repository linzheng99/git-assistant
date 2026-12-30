<div align="center">
  <img src="Docs/Preview/Logo.png" width="128" height="128" alt="Git Assistant 松鼠图标">
  <h1>Git Assistant</h1>
  <p>在 Mac 菜单栏查看最近提交，在主窗口管理多个 Git 仓库、预览分支、导出周报。</p>
  <p><strong><a href="https://github.com/linzheng99/git-assistant/releases/download/v1.8.5/Git-Assistant-1.8.5-arm64.dmg">↓ 直接下载 Git Assistant 1.8.5（DMG）</a></strong></p>
  <p>Apple 芯片 · macOS 13 及以上 · <a href="https://github.com/linzheng99/git-assistant/releases/tag/v1.8.5">更新说明与 SHA-256 校验值</a> · <a href="Docs/Guide.md">使用指南</a></p>
</div>

<p align="center">
  <img src="Docs/Preview/21-Terminal.png" width="1000" alt="主窗口中各仓库的分支和未提交文件数，以及当前项目的提交趋势和时间线">
</p>

## 安装与使用

1. 打开下载的 DMG，将 **Git Assistant** 拖入「应用程序」。如果是升级，请先退出旧版。
2. 启动应用，把一个或多个本地仓库拖进窗口，也可以按 **⌘O** 选择文件夹。
3. 在侧栏选中项目，按 **⌘B** 预览分支，按 **⌘2** 查看提交统计。

安装包使用本地临时签名，未经 Apple 公证。应用调用系统 Git，如果 macOS 提示缺少命令行工具，请按提示安装。

## 在菜单栏查看最近提交

在终端或编辑器里按 **⌃⌥G**（Control + Option + G），或单击菜单栏的小松鼠，就能查看多个仓库的最近提交。再按一次快捷键即可收起，主窗口可以一直关闭。

- **筛选项目和作者**　搜索并勾选仓库，切换「仅自己」或「所有人」。面板会单独记住选择，主窗口的筛选条件保持不变。
- **复制提交**　单击一条记录，复制完整提交 ID、标题和正文。按住 **⌥** 单击只复制 ID。
- **导出 Excel**　把面板中的记录按时间顺序保存，所有项目合计最多 10 条。

<p align="center">
  <img src="Docs/Preview/26-Recent.png" width="320" alt="菜单栏中按时间排列的跨项目最近提交">
  <img src="Docs/Preview/27-RecentPicker.png" width="320" alt="在菜单栏面板中搜索和勾选项目">
</p>

## 在主窗口管理项目

- **查看仓库状态**　侧栏显示各项目的当前分支和未提交文件数。窗口可见时，当前仓库的新提交会自动出现，按 **⌘R** 可立即刷新。
- **预览分支**　搜索本地分支和远程跟踪分支，预览提交记录时保留当前工作区。确认切换前，应用会检查本地改动。
- **汇总周报**　在「全部项目统计」中勾选仓库，选择「周」和「仅自己」，按各仓库的 Git 邮箱汇总本周提交。也可以按日、月或自选日期查看。
- **导出完整记录**　按所选项目、日期和作者导出全部匹配记录，支持 Excel 和 TXT。Excel 包含汇总表和各项目的明细表，可从汇总跳转到明细。
- **打开常用工具**　按 **⌘T** 在项目根目录打开终端，按 **⌘E** 打开编辑器。应用会记住你选择的终端和编辑器。
- **自定义外观与快捷键**　默认跟随系统外观，也可以固定为浅色或深色。设置中提供六种强调色，还能修改菜单栏和主窗口的快捷键。

应用只读取本机已有的提交历史，不会自动执行 `git fetch` 或 `git push`。从侧栏移除项目会保留磁盘上的仓库。

[查看导出示例](Docs/Guide.md#查看与导出提交) · [了解统计口径](Docs/Guide.md#统计口径) · [切换外观](Docs/Guide.md#外观) · [自定义快捷键](Docs/Guide.md#自定义快捷键)
