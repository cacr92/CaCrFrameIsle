<p align="center">
  <img src="CaCrFrameIsle/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="CaCrFrameIsle" width="128">
</p>

# CaCrFrameIsle

一款用 Swift 和 SwiftUI 编写的原生 macOS 图片与视频浏览工具。可在同一窗口查看本地照片和视频，原文件保持不变。

## 开始浏览

按 ⌘O 选择一个或多个媒体文件。打开多个文件后，可以点击工具栏箭头，也可以用 ⌘← 和 ⌘→ 切换。

- 图片按窗口大小显示，底部列出文件名、原图尺寸和文件大小。预览图的长边最多为 4096 像素。
- 视频使用系统播放器，可暂停、跳转和全屏播放。底部显示文件名、时长和文件大小。
- 文件通过 macOS 沙盒的用户选择权限只读打开。当前版本不建立持久图库，也不修改原文件。

图片解码使用 ImageIO，视频播放使用 AVKit。支持的格式取决于当前系统的解码能力。

## 本地开发

需要 macOS 14 或更高版本和支持 Swift 6 的 Xcode。项目只依赖 Apple 系统框架。

打开 `CaCrFrameIsle.xcodeproj`，选择 `CaCrFrameIsle` 方案，按 ⌘R 运行或 ⌘U 测试。工程默认使用本机临时签名。

也可以在仓库根目录运行以下命令。

```sh
./script/build_and_run.sh --verify
```

仓库包含生成好的 Xcode 工程。若需要修改目标或构建配置，编辑 `project.yml` 后运行 `xcodegen generate`，将生成的工程与配置一起提交。

## 许可证

CaCrFrameIsle 使用 [GNU General Public License v3.0](LICENSE)。
