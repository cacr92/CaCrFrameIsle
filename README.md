<p align="center">
  <img src="CaCrFrameIsle/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="CaCrFrameIsle" width="128">
</p>

# CaCrFrameIsle

原生 macOS 图片与视频浏览工具。用 Swift 6 和 SwiftUI 开发，支持 macOS 14 及以上版本。

## 浏览媒体

从欢迎窗口选择文件或文件夹。左侧显示图片和视频缩略图，可以搜索文件名、筛选类型。右侧可以缩放或旋转图片、播放视频、查看文件信息，也可以在访达中定位原文件。

| 快捷键 | 操作 |
| --- | --- |
| ⌘O / ⇧⌘O | 打开文件或文件夹 |
| ⌘← / ⌘→ | 上一个或下一个文件 |
| ⌘− / ⌘= | 缩小或放大图片 |
| ⌘0 / ⌘R | 适应窗口或向右旋转 |
| ⌘I | 显示或收起文件信息 |
| ⌘N | 新建独立窗口 |

图片默认按窗口缩小，小图不会自动放大。预览长边最多 4096 像素，信息面板显示原图尺寸和可读取的拍摄参数。视频使用系统播放器，支持暂停、跳转和全屏。格式支持取决于系统解码器。

应用使用只读沙盒权限，旋转仅改变预览。打开文件夹只列出当前层级，忽略隐藏文件、子目录和符号链接。当前版本不建持久图库，不改写或删除文件。

## 构建和测试

应用只依赖 Apple 系统框架。用支持 Swift 6 的 Xcode 打开 `CaCrFrameIsle.xcodeproj`，选择 `CaCrFrameIsle`，按 ⌘R 运行或 ⌘U 测试。工程默认使用本机临时签名。

在已安装 Xcode 和 Homebrew 的 Mac 上，首次开发可运行以下命令。

```sh
make setup
make check
```

| 命令 | 作用 |
| --- | --- |
| `make run` | 构建并启动本地 Debug 应用 |
| `make generate` | 根据 project.yml 重新生成 Xcode 工程 |
| `make format` | 用 Xcode 自带的 swift-format 格式化 Swift 代码 |
| `make lint` | 检查格式、SwiftLint、ShellCheck、actionlint、工程配置与共享 Scheme |
| `make unit` / `make ui` | 分别运行单元测试与进程内界面组件测试 |
| `make test` | 运行全部测试并检查应用行覆盖率至少为 80% |
| `make asan` / `make tsan` | 单独运行地址或线程消毒器检查 |
| `make release` | 构建并验证 arm64 和 x86_64 通用应用 |
| `make check` | 顺序运行 lint、test、release |

所有自动化测试都在单元测试目标内运行。界面组件测试使用隐藏视图和专用样本，不模拟键鼠，不需要授权输入法、辅助功能、屏幕录制或个人图库访问。

报告位于 `.build/reports/`。修改目录结构或目标配置后，请把 `project.yml` 和重新生成的工程一起提交。

Debug 和 Release 共用 [Config/Version.xcconfig](Config/Version.xcconfig) 中的 `MARKETING_VERSION`。调整应用版本只需修改这个值，无需重新生成工程。普通推送和 PR 不启动 GitHub Actions。`main` 上的版本文件发生变更时，工作流比较整次推送前后的版本号，只有值变化才运行 `make check`。

## GitHub 项目调研

下表链接指向本次查阅的源文件。四个项目作为交互与实现思路的参考，没有复制源码、资源或引入它们的二进制文件。

| 项目 | 可借鉴的做法 | 在本项目里的选择 |
| --- | --- | --- |
| [FlowVision](https://github.com/netdcy/FlowVision/blob/f3daa97b63847defa23d4319936b9a356fbc801d/FlowVision/Sources/Views/LargeImageView.swift) · GPL-3.0 | 同一浏览区域容纳图片和视频，提供缩放和方向控制 | 保留左侧文件列表，在右侧切换图片与系统播放器 |
| [SimplePhotoViewer](https://github.com/sonpython/SimplePhotoViewer/blob/4d8edc9feea22153ed876a07882ccc191a82db2c/SimplePhotoViewer/ThumbnailIconView.swift) · MIT | 原生 SwiftUI 侧栏用 Quick Look 请求媒体缩略图 | 复用系统缩略图服务，每个窗口独立保存选中项，只扫描用户打开的当前目录 |
| [qView](https://github.com/jurplel/qView/blob/b8b993a5e0433ba7fa066e68d2346cc7dd1a7a8c/src/actionmanager.cpp) · GPL-3.0 | 通过键盘快速切换、缩放、旋转 | 在 SwiftUI 工具栏中绑定快捷键，缩放滚动交给 AppKit |
| [IINA](https://github.com/iina/iina/blob/8f92756a1ed274c526946eb67c11ecfe75ed970a/iina/ThumbnailCache.swift) · GPL-3.0 | 独立管理视频缩略图与播放 | 用短视频样本验证混合浏览。缩略图交给系统，播放用 AVKit，暂不引入独立的帧缓存和额外解码器 |

本地媒体优先复用 Quick Look、ImageIO、NSScrollView 和 AVKit。也评估了 [Nuke](https://github.com/kean/Nuke)，目前的本地缩略图和预览需求由系统框架覆盖。

[项目规则与 Skills](AGENTS.md) · [GNU GPL v3.0](LICENSE)
