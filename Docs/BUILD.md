# 编译与打包

## 工程与环境

工程使用 Swift 5 语言模式、SwiftUI 与 AppKit，部署目标 macOS 14.0。命令行构建使用系统 SDK、Swift、Clang、lipo、codesign、ditto 和 hdiutil，无需下载外部 Swift 包。SQLite、CryptoKit、WebKit、Core Text、Core Graphics、EventKit 和其他系统框架由 macOS 提供。

## Xcode

1. 解压源码，双击 `IdeaBox.xcodeproj`。
2. 选择共享方案 `IdeaBox` 和本机 Mac，按 ⌘R。工程中有主应用与分享扩展两个 target。默认签名为本地运行。
3. Xcode 可生成原生 App Intents 元数据。已有网址入口可以直接在快捷指令中使用。
4. 使用自己团队的 Developer ID 发布时，需为主程序和扩展配置团队签名、适用的权限、运行时设置和 Apple 公证。随附安装包采用 ad-hoc 签名。

本次构建环境安装了 Apple Command Line Tools，使用命令行编译并打包。已校验工程文件、方案 XML 和源码清单，未在完整 Xcode IDE 中实跑。

## 命令行

在源码目录执行：

```sh
./Scripts/test.sh
./Scripts/build.sh
./build/IdeaBox.app/Contents/MacOS/IdeaBox --self-test
./Scripts/package.sh
```

- `build.sh` 分别编译 arm64 和 x86_64，合并两个 Mach-O 切片，嵌入分享扩展与图标，并签名。产物在 `build/IdeaBox.app`。
- `package.sh` 会重新构建，然后生成带 Applications 快捷方式的只读 HFS 压缩磁盘映像和独立应用 ZIP，产物在 `dist/`。
- 可以用 `IDEABOX_BUILD_DIR` 和 `IDEABOX_OUTPUT_DIR` 指定构建和输出路径。请使用绝对路径。
- 如果新增源文件，可运行 `python3 Scripts/project.py` 刷新 Xcode 工程。该操作会重写项目和共享方案。

## 验证安装包

```sh
hdiutil verify dist/IdeaBox-1.0.dmg
codesign --verify --deep --strict build/IdeaBox.app
lipo -archs build/IdeaBox.app/Contents/MacOS/IdeaBox
lipo -archs build/IdeaBox.app/Contents/PlugIns/IdeaBoxShare.appex/Contents/MacOS/IdeaBoxShare
```

在具有图形登录会话的 Mac 上，开发者还可执行 `./build/IdeaBox.app/Contents/MacOS/IdeaBox --smoke-test`。该入口创建临时数据库，显示记录窗口、保存合成数据并切换主要工作页面。普通启动会打开个人工作台。

## 源码布局

| 路径 | 作用 |
| --- | --- |
| Sources/Application.swift、Capture.swift | 原生窗口、菜单栏、快捷键、录音、分享服务与草稿捕捉 |
| Sources/Workspace.swift、Domain.swift | 工作流、过滤、随机推荐、生命周期及记录模型 |
| Sources/Database.swift、Exchange.swift、Bridge.c | SQLite、加密、附件、备份、迁移、同步与安全解包 |
| Sources/MainView.swift、Detail.swift、Pages.swift、Graph.swift | 主导航、深度思考、仪表盘、图谱及项目 |
| Sources/Publishing.swift、PDFDocumentWriter.swift、RichSyntax.swift | 离线内容预览、导出与分页排版 |
| Sources/Settings.swift、SystemBridge.swift、Shortcuts.swift | 系统权限、日历提醒、Spotlight、钥匙串、AI 与快捷指令 |
| Share/ | 原生文字与网址分享扩展 |
| Tests/、Sources/Diagnostics.swift | 独立数据回归测试、应用内工作流测试 |

