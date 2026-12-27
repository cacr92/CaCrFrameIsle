<p align="center">
  <img src="CaCrFrameIsle/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="CaCrFrameIsle 白底应用图标" width="120">
</p>

<h1 align="center">CaCrFrameIsle</h1>

<p align="center">
  在同一个窗口翻看图片和视频，原文件保持不变。<br>
  macOS 14 及以上 · Apple 芯片与 Intel · Swift 6 · GPL-3.0
</p>

<p align="center">
  <a href="#本机安装">本机安装</a> ·
  <a href="#浏览与快捷键">浏览与快捷键</a> ·
  <a href="#开发与测试">开发与测试</a> ·
  <a href="#常见问题">常见问题</a> ·
  <a href="CHANGELOG.md">变更记录</a>
</p>

## 本机安装

已有本机生成的 `CaCrFrameIsle-<版本>.dmg` 时，双击挂载，把 **CaCrFrameIsle** 拖到「应用程序」，弹出磁盘映像后从「应用程序」启动。更新前先退出旧版。

### 从源码构建

在装有完整 Xcode 和 Homebrew 的 Mac 上，进入仓库根目录执行以下命令。开发工具需要支持 Swift 6、Swift Testing、测试枚举和 `xcresulttool get test-results`。

```sh
make setup           # 安装 Brewfile 里的开发工具
macos-test-vm status # 查看本机共享测试机的状态
make check           # 静态检查、全部测试和通用 Release 构建
make setup-signing   # 首次打包时创建本项目的本机签名身份
make install         # 生成 DMG，从镜像安装并验证
```

只需要安装包时，最后一步改用 `make package`。两个命令都会生成以下文件。

| 文件 | 用途 |
| --- | --- |
| `dist/CaCrFrameIsle-<版本>.dmg` | 内含已签名应用和指向「应用程序」的快捷方式 |
| `dist/CaCrFrameIsle-<版本>.dmg.sha256` | 用于核对同名镜像的文件内容 |

```sh
(cd dist && shasum -a 256 -c "CaCrFrameIsle-$(../script/version.sh).dmg.sha256")
make verify-installed
```

默认安装到 `/Applications`。也可以在已有且可写的目录中安装，例如 `make install INSTALL_DIR="$HOME/Applications"`，复核时给 `make verify-installed` 传入相同目录。安装脚本会检查旧版的签名和标识，拒绝覆盖符号链接或正在运行的目标应用。

### 签名范围

日常开发、测试和 `make release` 使用 Xcode 临时签名，不需要创建证书。打包时只对 Release 副本重新签名，使用登录钥匙串中的 `CaCrFrameIsle Self-Signed`。再次运行 `make setup-signing` 会复用已有身份。脚本清理临时密钥和导入文件，不更改系统信任设置。

本机自签名包未做 Apple 公证。面向其他 Mac 公开分发前，请按 [Apple 的分发与公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/) 单独处理 Developer ID 签名和公证。

## 浏览与快捷键

第一次使用可以打开仓库的 [Fixtures](Fixtures) 文件夹，依次切到图片、视频，再切回图片。点「文件信息」可查看大小、尺寸、修改时间、视频时长或图片拍摄参数。图像格式来自原文件内容。若主图提供了相应信息，还会显示每通道位深、颜色模型、色彩描述文件和 Alpha 通道。

| 操作 | 快捷键 |
| --- | --- |
| 打开单个或多个文件 / 打开文件夹 | ⌘O / ⇧⌘O |
| 上一个 / 下一个 | ⌘← / ⌘→ |
| 缩小 / 放大图片 | ⌘− / ⌘= |
| 适应窗口 / 向右旋转图片 | ⌘0 / ⌘R |
| 展开或收起文件信息 | ⌘I |
| 新建独立窗口 | ⌘N |
| 关闭当前窗口 | ⌘W |

- 点窗口左上角的红色关闭按钮或按 ⌘W，其他窗口会继续保留。关闭最后一个窗口时，CaCrFrameIsle 自动退出。最小化窗口不会退出应用。
- 打开文件夹时，侧栏按系统自然顺序排列当前层级的媒体，跳过隐藏文件、子目录和符号链接。多选文件时保留传入顺序，重复路径只显示一次。
- 点工具栏的「刷新文件夹」重新读取当前目录。保留筛选与仍然存在的选中项。若选中项已移除，优先选择原列表中后面的文件，其次选择前面的文件。目录为空或读取失败时保留原列表。
- 文件名搜索和「图片 / 视频」筛选可以叠加。只要原文件仍在结果里，就保持选中。清空筛选可回到完整列表。每个窗口的列表和选择相互独立。
- 小图默认不放大。双击图片或使用触控板智能缩放，可在适应窗口与预览像素比例之间切换。放大时尽量保持指向的细节位置。也可用触控板捏合或工具栏缩放，旋转只影响预览。视频由系统播放器提供暂停、跳转和全屏控制。
- 在「打开」菜单中可开启「自动刷新当前文件夹」。默认关闭，只监听已打开文件夹这一层的目录变化，短时间的连续变化会合并。切换目录后自动关闭。原地修改文件内容、网络卷等场景可能没有目录事件，仍可手动刷新。
- 侧栏优先使用 Quick Look。同一窗口会合并本地文件的重复缩略图请求，在内存中保留最近使用的小图，最多 96 张、像素数据合计不超过 8 MiB。应用不另建磁盘缓存，云端项目每次重新核对状态。视频没有可用的缩略图时，会尝试从视频中提取小尺寸画面。若回退取到的画面接近全黑，会再尝试一个较晚的时刻，总共最多取三帧。无法取帧时保留视频图标。
- 对系统标为尚未下载的 iCloud 文件，列表会显示云朵标识，跳过缩略图与预览。请在访达中下载后刷新文件夹，单独打开的文件请重新打开。本机副本过期时会显示提示。已知 iCloud 项目无法确认下载状态时暂停内容读取，请稍后刷新或重新打开。
- 图片带有 Alpha 通道时，可在工具栏中开启「透明区域棋盘格」。默认关闭，只改变当前图片预览的背景，不改动原文件。
- 在侧栏右键点选「在访达中显示」，或使用信息面板里的同名按钮，可以定位原文件。

### 文件与隐私

应用在沙盒内只读访问你选择的文件和文件夹，不维护持久图库，不改写、移动或删除原文件。Release 的[权限清单](Config/CaCrFrameIsle.entitlements)只包含应用沙盒与用户所选文件只读权限。浏览本地文件无需辅助功能、输入监控、录屏或照片图库权限。

## 开发与测试

应用运行时只依赖 Apple 系统框架。测试统一使用 [Makefile](Makefile)。本项目的 Swift Testing 目标会启动应用，因此连模型测试也会在后台的共享 macOS 测试机上运行。本机可以继续使用鼠标、键盘和剪贴板。

| 命令 | 用途 |
| --- | --- |
| `make run` | 构建并启动当前工作树中的 Debug 应用 |
| `make generate` | 用 XcodeGen 根据 [project.yml](project.yml) 生成工程和共享 Scheme |
| `make format` / `make lint` | 格式化 Swift 源码，或检查格式、SwiftLint、ShellCheck、actionlint、plist 和工程一致性 |
| `make unit` / `make ui` | 分别运行模型与预览测试、进程内界面组件测试 |
| `make test` | 运行全部测试，核对用例清单，检查应用行覆盖率至少为 80% |
| `make tsan` / `make asan` | 分别检查数据竞争、内存访问错误，两个命令顺序执行 |
| `make test-all` | 在一次排队中顺序执行模型、组件、全量覆盖率、ASan、TSan 检查 |
| `make release` | 校验 arm64 和 x86_64 的实际签名权限、强化运行时、应用标识、图标和版本 |
| `make check` | 依次执行 `lint`、`test` 和 `release`，不安装应用 |

### 共享测试环境

所有本地测试入口共用 `macos-test-vm`，项目标识为 `cacrframeisle`。工作机 `macos-test-runner` 按项目排队，基础镜像 `macos-xcode-27.3-base` 仅用于克隆。开发机已统一安装调度工具，其他机器需先配置同一工具并执行 `macos-test-vm setup`。SwiftLint、工程检查及 Release 构建留在本机，版本 CI 使用 GitHub 托管的独立 macOS 测试机。

测试脚本会在排队前固定当前工作区的构建输入和样本，不共享宿主机目录和剪贴板。即使用例只操作不可见窗口，直接在 Xcode 按 ⌘U 也会尝试启动应用。为防止抢占焦点，测试目标会拒绝普通工作区的直接测试。遇到环境故障时先排查本次日志，不回退到用户桌面。

### 测试分工

| 范围 | 对应测试 |
| --- | --- |
| 目录扫描、同名文件、多窗口筛选与导航、取消、过期请求、目录访问对象释放 | [BrowserTests](CaCrFrameIsleTests/BrowserTests.swift) |
| 图片方向、原图尺寸、大图降采样、拍摄参数、损坏媒体 | [MediaFileTests](CaCrFrameIsleTests/MediaFileTests.swift) |
| 视频轨尺寸与时长、缩放边界、旋转前后原文件字节 | [PreviewTests](CaCrFrameIsleTests/PreviewTests.swift) |
| 关闭最后一个窗口时的退出策略、欢迎页布局、图片与视频切换、信息面板、播放器绑定与解绑 | [ViewerTests](CaCrFrameIsleTests/ViewerTests.swift) |

所有用例都在 Swift Testing 单元测试目标内运行。组件测试直接操作进程内视图和隐藏窗口，只读取测试样本与临时文件，不模拟键鼠、切换输入法或操作剪贴板。自动化报告会区分组件验证与系统文件面板、真实快捷键、触控板手势、访达联动和全屏播放等系统边界。测试无需用户配合，也不申请任何系统权限。

[检查脚本](script/check.sh)将日志、`.xcresult`、测试清单、用例结果和覆盖率写入本机的 `.build/reports/cacrframeisle/<运行编号>/artifacts/`。同一运行目录还包含输入快照摘要和虚拟机日志。GitHub Actions 中报告仍位于 `.build/reports/`。遇到失败可先查看对应的 `<模式>.log`，再用 Xcode 打开同名 `.xcresult`。清单与实际完成的用例不一致、范围内有禁用或跳过的用例、参数化用例失败时，检查都会报错。

### 工程与版本

- [App](CaCrFrameIsle/App) 管理窗口和菜单，[Models](CaCrFrameIsle/Models) 管理目录、选中项与媒体读取，[Views](CaCrFrameIsle/Views) 负责侧栏、预览和信息面板。
- 修改目标、目录或构建配置后运行 `make generate`，核对并同步提交工程、共享 Scheme 的变更。
- Debug、Release 和 DMG 文件名都取自 [Config/Version.xcconfig](Config/Version.xcconfig) 的 `MARKETING_VERSION`。只改版本无需重新生成工程。[变更记录](CHANGELOG.md) 独立维护。
- [GitHub Actions](.github/workflows/ci.yml) 只监听 `main` 上版本文件的推送。比较整次推送前后的版本值，只有值变化才运行 `make check`。普通推送、PR 和标签不会触发工作流。

## 常见问题

**为什么打开文件夹后仍显示原来的列表？**

当前层级没有可读媒体或读取失败时，应用保留原列表。可直接打开包含图片或视频的子目录。若侧栏提示没有匹配结果，点「清除筛选」。

**为什么预览比原图小，或没有拍摄信息？**

图片按方向解码，首张预览根据窗口大小和显示倍率分档加载。快速连续翻图时先显示长边最多 1024 像素的预览，停留后按窗口需求提高清晰度。放大后也会按需升级，长边最多 4096 像素。信息面板显示原图按方向换算后的尺寸。文件没有可读拍摄参数时，面板会隐藏对应分组。视频能否播放取决于系统解码器。

**钥匙串里有证书，为什么仍然不能打包？**

签名需要对应的私钥。在「钥匙串访问」中检查登录钥匙串里的「我的证书」，确认本项目身份唯一、未过期且包含私钥。只有同名证书时脚本会停止，避免覆盖原有身份。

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
