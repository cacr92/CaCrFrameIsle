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
  <a href="#软件更新">软件更新</a> ·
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

本机和发布用的自签名证书均没有 Apple Team ID。为加载 Sparkle，打包脚本仅在自签名副本上加入[关闭动态库验证的例外](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation)。这会放宽该副本加载第三方动态库的限制。脚本从内向外签名并核对框架、下载服务、安装服务和辅助程序，保留强化运行时和只读沙盒。工程的原始权限和 Xcode 归档不含这条例外。

当前 GitHub 发布包与本机包使用不同的自签名证书，均未做 Apple 公证。首次打开时 macOS 可能拦截。需要 Apple 认可的签名时，请按 [Apple 的分发与公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/) 单独处理 Developer ID 签名和公证。

## 软件更新

从应用菜单选择「CaCrFrameIsle → 检查更新…」即可手动检查。打开「设置…」（⌘,）或点欢迎页右下角的「软件更新」，可以查看当前版本、上次检查时间和 [GitHub 发布记录](https://github.com/cacr92/CaCrFrameIsle/releases)。

- 应用运行时默认每天检查一次。发现新版本后，可安装并重新启动、稍后提醒或跳过这个版本。手动检查可以重新查看跳过的版本。
- 「自动下载并安装更新」默认关闭。启用后，Sparkle 可在后台准备更新，退出应用时完成安装。关闭自动检查也会暂停自动下载，仍可手动检查。
- 首次使用需要安装包含更新功能的版本，并从可写的应用目录启动。旧版无法自行添加这个功能。网络不可用时可稍后重试。

更新源为 GitHub 标记的[最新正式版清单](https://github.com/cacr92/CaCrFrameIsle/releases/latest/download/appcast.xml)。应用验证清单签名和应用标识，下载后在解包前验证 DMG 签名。清单内嵌纯文本说明，下载地址固定到对应版本的标签。更新不会上传媒体文件、目录路径或书签。

## 浏览与快捷键

点「添加文件夹」可以一次选择多个目录，也可以直接从访达打开文件夹。第一次使用可以试试仓库里的 [Fixtures](Fixtures)。单独打开图片或视频时，应用不会记住它所在的目录。

- **切换文件夹**。左侧栏只列出文件夹，目录多时可在整栏滚动。同名目录会显示上级路径。点目录名称单独浏览，点「全部文件夹」合并浏览。一次添加多个目录会直接进入合并视图，按目录分组排列，每个目录内按文件名自然排序。
- **浏览缩略图**。右侧预览下方列出当前范围内的图片和视频。横向滚动可查看更多，点缩略图切换预览。用「上一个」「下一个」翻页时，缩略图会跟随选中项。点序号旁的箭头可收起或展开缩略图。收起文件夹侧栏后仍可搜索文件名、筛选类型和切换文件。
- **继续浏览**。下次启动时会自动打开上次选中的目录或「全部文件夹」。打开指定文件时优先显示该文件。磁盘离线或目录暂时不可用时保留入口，先显示能打开的目录。磁盘重新连接后，点原来的目录即可重试。若授权失效，可重新添加该目录。
- **移除文件夹**。将指针移到目录上，点「…」或右键选择「从列表移除」，清除对应的本机记录。磁盘上的文件保持不变。已在其他窗口打开的内容可继续查看。
- **无边框查看**。点工具栏的双箭头或按 ⇧⌘F，收起标题栏、侧栏、缩略图和文件信息。指针静止约 2.5 秒后，悬浮控件淡出。移动指针可以唤回控件，拖动窗口顶部空白处可移动窗口。按 Esc、⇧⌘F 或点退出按钮返回。
- **查看细节**。点「文件信息」可查看文件名、来源目录、尺寸、大小和修改时间。图片按色彩和拍摄信息分组，视频可查看时长和轨道信息。图像格式来自原文件内容。若主图提供了相应信息，还会显示每通道位深、颜色模型、色彩描述文件和 Alpha 通道。

| 操作 | 快捷键 |
| --- | --- |
| 打开文件 / 添加一个或多个文件夹 | ⌘O / ⇧⌘O |
| 切换无边框查看 / 退出无边框查看 | ⇧⌘F / Esc |
| 上一个 / 下一个 | ⌘← / ⌘→ |
| 缩小 / 放大图片 | ⌘− / ⌘= |
| 适应窗口 / 向右旋转图片 | ⌘0 / ⌘R |
| 展开或收起文件信息 | ⌘I |
| 新建独立窗口 | ⌘N |
| 关闭当前窗口 | ⌘W |

- 点窗口左上角的红色关闭按钮或按 ⌘W，其他窗口会继续保留。关闭最后一个窗口时，CaCrFrameIsle 自动退出。最小化窗口不会退出应用。
- 打开文件夹时，缩略图按文件名的系统自然顺序排列，只显示当前层级的媒体，跳过隐藏文件、子目录和符号链接。多选文件时保留传入顺序，重复路径只显示一次。
- 点工具栏的「刷新文件夹」重新读取当前目录。保留筛选与仍然存在的选中项。若选中项已移除，优先选择原列表中后面的文件，其次选择前面的文件。目录为空或读取失败时保留原列表。
- 文件名搜索和「图片 / 视频」筛选可以叠加。点搜索框内的清除按钮只清空文件名，同时启用两种筛选时，点「重置」可返回完整列表。只要原文件仍在结果里，就保持选中。每个窗口的列表和选择相互独立。
- 小图默认不放大。双击图片或使用触控板智能缩放，可在适应窗口与预览像素比例之间切换。放大时尽量保持指向的细节位置。点悬浮工具条的百分比可选择适应窗口或五档固定比例，100% 表示预览图的一个像素对应屏幕的一个像素。也可用触控板捏合或点加减按钮缩放。旋转只影响预览。视频由系统播放器提供暂停、跳转和全屏控制。
- 单独浏览一个目录时，在「打开」菜单中可开启「自动刷新当前文件夹」。合并浏览时可手动刷新全部目录。默认关闭，只监听已打开文件夹这一层的目录变化，短时间的连续变化会合并。切换目录后自动关闭。原地修改文件内容、网络卷等场景可能没有目录事件，仍可手动刷新。
- 缩略图优先使用 Quick Look。同一窗口会合并本地文件的重复缩略图请求，在内存中保留最近使用的小图，最多 96 张、像素数据合计不超过 8 MiB。应用不另建磁盘缓存，云端项目每次重新核对状态。视频没有可用的缩略图时，会尝试从视频中提取小尺寸画面。若回退取到的画面接近全黑，会再尝试一个较晚的时刻，总共最多取三帧。无法取帧时保留视频图标。
- 对系统标为尚未下载的 iCloud 文件，列表会显示云朵标识，跳过缩略图与预览。请在访达中下载后刷新文件夹，单独打开的文件请重新打开。本机副本过期时会显示提示。已知 iCloud 项目无法确认下载状态时暂停内容读取，请稍后刷新或重新打开。
- 图片带有 Alpha 通道时，可在悬浮工具条中开启「透明区域棋盘格」。默认关闭，只改变当前图片预览的背景，不改动原文件。
- 右键点按缩略图并选择「在访达中显示」，或使用信息面板里的同名按钮，可以定位原文件。

### 文件与隐私

应用在沙盒内只读访问你选择的文件和文件夹。为便于下次打开，在本机偏好设置中保存目录标识、路径、[只读安全书签](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)和上次选择的目录范围。路径仅用于显示和去重，恢复时通过系统书签取得授权。应用不会复制媒体、建立持久缩略图库、扫描未选择的父目录，也不会改写、移动或删除原文件。旧版未保存过的文件夹需要在新版选择一次。

[权限清单](Config/CaCrFrameIsle.entitlements)包含应用沙盒、用户所选文件只读权限和应用范围书签权限。主应用没有通用出站网络权限。按照 [Sparkle 沙盒接入说明](https://sparkle-project.org/documentation/sandboxing/)，更新由独立下载和安装服务处理，主应用只为本应用标识下的两个更新服务添加通信例外。浏览本地文件无需辅助功能、输入监控、录屏或照片图库权限。

## 开发与测试

媒体浏览使用 Apple 系统框架，软件更新通过 Swift Package Manager 引入 [Sparkle](https://github.com/sparkle-project/Sparkle)。[包清单](Config/Sparkle/Package.swift) 固定官方二进制版本和 SHA-256，应用内附[第三方许可](CaCrFrameIsle/Resources/Sparkle-LICENSE.txt)。首次构建需下载依赖。共享测试机直接使用入队前已校验的同一份二进制包。测试统一使用 [Makefile](Makefile)。本项目的 Swift Testing 目标会启动应用，因此连模型测试也会在后台的共享 macOS 测试机上运行。本机可以继续使用鼠标、键盘和剪贴板。

| 命令 | 用途 |
| --- | --- |
| `make debug` | 只构建当前架构的 Debug 应用，检查警告与错误，不启动应用 |
| `make run` | 构建并启动当前工作树中的 Debug 应用 |
| `make generate` | 用 XcodeGen 根据 [project.yml](project.yml) 生成工程和共享 Scheme |
| `make format` / `make lint` | 格式化 Swift 源码，或检查格式、SwiftLint、ShellCheck、actionlint、plist、工程一致性、构建配置和混淆样本 |
| `make unit` / `make ui` | 分别运行模型与预览测试、进程内界面组件测试 |
| `make test` | 运行全部测试，核对用例清单，检查应用行覆盖率至少为 80% |
| `make tsan` / `make asan` | 分别检查数据竞争、内存访问错误，两个命令顺序执行 |
| `make test-all` | 在一次排队中顺序执行模型、组件、全量覆盖率、ASan、TSan 检查 |
| `make release` | 构建通用应用，逐架构校验签名权限、强化运行时、符号剥离和混淆结果，并核对资源、标识、图标和版本 |
| `make check` | 依次执行 `lint`、`debug`、`test` 和 `release`，不安装应用 |
| `make update` | 在签名机器上重建自签名 DMG，生成 GitHub Release 附件，不上传 |
| `make verify-update` | 仅用公钥复核本版本发布目录的清单和 DMG，并比对 SHA-256 文件 |

Debug 和 Release 构建遇到警告或错误时会停止，完整日志分别保存在 `.build/reports/debug.log` 和 `.build/reports/release.log`。测试构建同时核对 `xcresult` 的构建诊断和日志中的 App Intents 元数据警告。仅 TSan 模式直接链接应用，避免线程检测运行库和调试动态库启动器重复添加 `@executable_path`。

### Release 构建与打包

在 Xcode 中使用 Release 配置构建或归档，会自动应用 [Release.xcconfig](Config/Release.xcconfig)。命令行运行 `make release`、`make check` 的发布阶段、`make package` 和 `make install` 走同一条构建路径。无需传入额外配置或手动改名。

- **代码与资源**　Swift 采用全模块编译和 `-Osize`，链接时删除无用代码。资源目录以节省空间为目标，开启 PNG 压缩和文本信息清理。DMG 继续使用 UDZO 压缩。
- **调试隔离**　Release 排除 `#if DEBUG` 分支，关闭测试支持、调试动态库、预览、覆盖率和断言，移除调试信息并剥离符号。编译前检查 `CLANG_COVERAGE_MAPPING` 和 `SWIFT_SERIALIZE_DEBUGGING_OPTIONS` 均为 `NO`。调试输出应放在 `#if DEBUG` 内。
- **测试覆盖率**　共享 Scheme 全局启用覆盖率会覆盖普通 Release 构建的设置。工程仅在 Debug 配置启用覆盖率映射，由测试脚本显式传入 `-enableCodeCoverage YES`。Debug 和测试保留原始源码、类型名、调试符号和调试选项。
- **类型名混淆**　[生成脚本](script/prepare-release.sh) 使用 Xcode 工具链自带的 SwiftParser 和 SwiftSyntax 解析应用源码，在派生目录为符合条件的内部及私有非泛型类型改名，保留同作用域的编译期别名，并替换源文件标识。Swift 通过虚拟文件系统映射读取副本。每次 Release 都重新检查输入，副本内容变化会触发重新编译。仓库源码和应用运行时依赖保持不变。

混淆保留入口、公开类型和带 `@objc` 等特性的类型，不处理字符串、方法名或所有运行时元数据。新增依赖类型名的反射、归档或跨语言调用时，需在 [混淆工具](script/ReleaseSources.swift) 中排除相关声明，并在 [回归检查](script/verify-release-sources.sh) 中补样本。

应用和测试均未使用 App Intents。Debug 在 [project.yml](project.yml) 中跳过元数据提取，Release 在 [Release.xcconfig](Config/Release.xcconfig) 中单独设置。接入 App Intents 时，删除两处 `LM_SKIP_METADATA_EXTRACTION`，重新评估[测试宿主](CaCrFrameIsleTests/TestApplication.swift)的注册逻辑，同步更新[构建检查](script/verify-release-sources.sh)，再运行 `make generate` 和 `make check`。

生成失败或关键优化开关被覆盖会中断构建。`make lint` 分别检查普通构建、归档和测试目标的生效设置。`make release` 还核对本轮生成阶段、Swift 编译参数和[应用内的实际内容](script/verify-release.sh)。打包脚本先执行本轮构建与检查，再签名并复查只读挂载的镜像。遇到警告或错误时，查看 `.build/reports/release.log`，不要复用旧包。

### 准备 GitHub 更新

1. 修改 [版本文件](Config/Version.xcconfig) 中的 `MARKETING_VERSION`，使用未发布过的更高版本号，并更新 [变更记录](CHANGELOG.md)。应用版本、构建号和标签均来自这一项。发布说明优先取同版本的小节，没有时取“未发布”。
2. 将改动推送到 `main`。[工作流](.github/workflows/ci.yml) 比较整次推送前后的版本值。只改注释、空白或同一次推送中先改再还原，均不会触发构建、签名和发布。版本回退也会触发检查，已有版本的标签和附件不会被覆盖。
3. `make check` 全部通过后，发布任务在独立的 macOS 运行器上构建通用应用，签署内嵌服务、框架、应用和 DMG。随后用 Sparkle 签署 DMG 和更新清单，再用应用内公钥独立验签。
4. [发布脚本](script/publish-release.sh) 为通过检查的提交创建草稿，上传 `appcast.xml`、`CaCrFrameIsle-<版本>.dmg` 和同名 `.dmg.sha256`。逐项核对 GitHub 返回的文件名、上传状态、大小和 SHA-256，确认主分支仍为待发布版本后，将草稿发布为最新正式版并核对标签和附件。上传失败只清理本次创建的草稿。

发布任务串行执行。其他任务使用只读权限，仅发布任务获准写入仓库内容。在仓库的 `release` 环境中将部署分支限制为 `main`，配置以下 GitHub Actions 密钥。

| 环境密钥 | 用途 |
| --- | --- |
| `RELEASE_CERTIFICATE_P12` | 包含私钥的加密 PKCS#12 文件，编码为单行 Base64。证书名称为 `CaCrFrameIsle Release`。 |
| `RELEASE_CERTIFICATE_PASSWORD` | 解密发布证书。发布任务仅在临时钥匙串中导入身份，退出时删除。 |
| `SPARKLE_PRIVATE_KEY` | 对应应用内 `SUPublicEDKey` 的 Sparkle 私钥，按官方工具导出的单行文本原样保存。 |

应用签名和更新签名分别使用独立密钥。发布机须妥善保管原密钥，换机时按 [Sparkle 密钥说明](https://sparkle-project.org/documentation/#3-segue-for-security-concerns) 恢复。不要将私钥、证书包、密码或令牌写入仓库、共享测试机、日志或发布附件。密钥缺失、签名不符时停止发布。

本机 `make package` 和 `make update` 继续使用本机自签名身份，后者使用登录钥匙串中账户为 `com.cacr.frameisle` 的 Sparkle 密钥生成附件。两者都不向 GitHub 上传文件。`make verify-update` 可以在没有私钥的情况下复核 `dist/updates/v<版本>/` 中的附件。

### 共享测试环境

所有本地测试入口共用 `macos-test-vm`，项目标识为 `cacrframeisle`。工作机 `macos-test-runner` 按项目排队，基础镜像 `macos-xcode-27.3-base` 仅用于克隆。开发机已统一安装调度工具，其他机器需先配置同一工具并执行 `macos-test-vm setup`。SwiftLint、工程检查及 Release 构建留在本机，版本 CI 使用 GitHub 托管的独立 macOS 测试机。

测试脚本会在排队前固定当前工作区的构建输入和样本，不共享宿主机目录和剪贴板。即使用例只操作不可见窗口，直接在 Xcode 按 ⌘U 也会尝试启动应用。为防止抢占焦点，测试目标会拒绝普通工作区的直接测试。遇到环境故障时先排查本次日志，不回退到用户桌面。

AppKit 在创建应用单例时会向 `com.apple.linkd.autoShortcut` 自动注册。测试使用临时签名，缺少该服务要求的 Team ID。仅隔离测试命令启用 `FRAMEISLE_TEST_HOST`，由测试专用的 `NSApplication` 子类接管 AppKit 的非公开注册入口，再启动原有 SwiftUI 应用。普通 Debug 保留默认入口，Release 排除该文件。升级系统后须复核此行为。测试执行与清单枚举的输出原样保留，任何模式再次出现该连接或 ImageIO 缩略图尺寸越界都会失败。

### 测试分工

| 范围 | 对应测试 |
| --- | --- |
| 目录扫描、同名文件、多窗口筛选与导航、取消、过期请求、目录访问对象释放 | [BrowserTests](CaCrFrameIsleTests/BrowserTests.swift) |
| 多选目录、只读书签、重启恢复、离线回退、授权更新与移除 | [FolderCatalogTests](CaCrFrameIsleTests/FolderCatalogTests.swift) |
| 更新偏好持久化、版本比较、沙盒服务与签名校验 | [SoftwareUpdatesTests](CaCrFrameIsleTests/SoftwareUpdatesTests.swift)、[更新签名样本](script/update.sh) |
| 文件夹与缩略图独立滚动、标题栏恢复、隐藏控件、切换无边框时保留缩放和播放器 | [ViewingChromeTests](CaCrFrameIsleTests/ViewingChromeTests.swift) |
| 图片方向、原图尺寸、大图降采样、拍摄参数、损坏媒体 | [MediaFileTests](CaCrFrameIsleTests/MediaFileTests.swift) |
| 视频轨尺寸与时长、缩放边界、旋转前后原文件字节 | [PreviewTests](CaCrFrameIsleTests/PreviewTests.swift) |
| 关闭最后一个窗口时的退出策略、欢迎页布局、图片与视频切换、信息面板、播放器绑定与解绑 | [ViewerTests](CaCrFrameIsleTests/ViewerTests.swift) |

所有用例都在 Swift Testing 单元测试目标内运行。组件测试直接操作进程内视图和隐藏窗口，只读取测试样本与临时文件，不模拟键鼠、切换输入法或操作剪贴板。自动化报告会区分组件验证与系统文件面板、真实快捷键、触控板手势、访达联动和全屏播放等系统边界。测试无需用户配合，也不申请任何系统权限。

[检查脚本](script/check.sh)将日志、`.xcresult`、测试清单、用例结果和覆盖率写入本机的 `.build/reports/cacrframeisle/<运行编号>/artifacts/`。同一运行目录还包含输入快照摘要和虚拟机日志。GitHub Actions 中报告仍位于 `.build/reports/`。遇到失败可先查看对应的 `<模式>.log`，再用 Xcode 打开同名 `.xcresult`。清单与实际完成的用例不一致、范围内有禁用或跳过的用例、参数化用例失败时，检查都会报错。

### 工程与版本

- [App](CaCrFrameIsle/App) 管理窗口和菜单，[Models](CaCrFrameIsle/Models) 管理目录、选中项与媒体读取，[Views](CaCrFrameIsle/Views) 负责侧栏、预览和信息面板。
- 修改目标、目录或构建配置后运行 `make generate`，核对并同步提交工程、共享 Scheme 的变更。
- Debug、Release 和 DMG 文件名都取自 [Config/Version.xcconfig](Config/Version.xcconfig) 的 `MARKETING_VERSION`。只改版本无需重新生成工程。[变更记录](CHANGELOG.md) 独立维护。
- [GitHub Actions](.github/workflows/ci.yml) 只监听 `main` 上版本文件的推送。只有版本值变化且 `make check` 通过后才签名并发布。普通推送、PR 和标签不会触发工作流。

## 常见问题

**为什么打开文件夹后仍显示原来的列表？**

当前层级没有可读媒体或读取失败时，应用保留原列表。可直接打开包含图片或视频的子目录。若预览区提示没有匹配结果，点「清除筛选」。

**为什么预览比原图小，或没有拍摄信息？**

图片按方向解码，首张预览根据窗口大小和显示倍率分档加载。快速连续翻图时先显示长边最多 1024 像素的预览，停留后按窗口需求提高清晰度。放大后也会按需升级，长边最多 4096 像素。信息面板显示原图按方向换算后的尺寸。文件没有可读拍摄参数时，面板会隐藏对应分组。视频能否播放取决于系统解码器。

**钥匙串里有证书，为什么仍然不能打包？**

签名需要对应的私钥。在「钥匙串访问」中检查登录钥匙串里的「我的证书」，确认本项目身份唯一、未过期且包含私钥。只有同名证书时脚本会停止，避免覆盖原有身份。

## 界面设计

欢迎页的海岛插画延续白底图标里的落日、山脊和海面。文字和打开按钮靠左排列，右下角保留版本与更新入口。浏览页沿用 [Mac「照片」的底部缩略图导航](https://support.apple.com/zh-hans/guide/photos/pht8b9ba4aa9/12.0/mac/27)，参考 [Pixea](https://www.imagetasks.com/pixea/) 集中放置查看控件的做法。

侧栏、工具栏和检查器使用 SwiftUI 的原生布局。文件名搜索需要跟随缩略图栏，直接使用 AppKit 的 [NSSearchField](https://developer.apple.com/documentation/appkit/nssearchfield)，由系统提供搜索图标、焦点和清空按钮。macOS 26 及以上按 [Apple 的 Liquid Glass 指引](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) 对相关操作分组，较早系统使用标准材质。普通图片预览从缩小的图像采样背景色，开启降低透明度或增强对比度时关闭染色。无边框查看使用纯黑背景。

## GitHub 项目调研

下表链接指向本次查阅的源文件。四个项目作为交互与实现思路的参考，没有复制源码、资源或引入它们的二进制文件。

| 项目 | 可借鉴的做法 | 在本项目里的选择 |
| --- | --- | --- |
| [FlowVision](https://github.com/netdcy/FlowVision/blob/f3daa97b63847defa23d4319936b9a356fbc801d/FlowVision/Sources/Views/LargeImageView.swift) · GPL-3.0 | 同一浏览区域容纳图片和视频，提供缩放和方向控制 | 左侧列出文件夹，在右侧切换图片与系统播放器 |
| [SimplePhotoViewer](https://github.com/sonpython/SimplePhotoViewer/blob/4d8edc9feea22153ed876a07882ccc191a82db2c/SimplePhotoViewer/ThumbnailIconView.swift) · MIT | 原生 SwiftUI 侧栏用 Quick Look 请求媒体缩略图 | 复用系统缩略图服务，每个窗口独立保存选中项，只扫描用户打开的当前目录 |
| [qView](https://github.com/jurplel/qView/blob/b8b993a5e0433ba7fa066e68d2346cc7dd1a7a8c/src/actionmanager.cpp) · GPL-3.0 | 通过键盘快速切换、缩放、旋转 | 在 SwiftUI 工具栏中绑定快捷键，缩放滚动交给 AppKit |
| [IINA](https://github.com/iina/iina/blob/8f92756a1ed274c526946eb67c11ecfe75ed970a/iina/ThumbnailCache.swift) · GPL-3.0 | 独立管理视频缩略图与播放 | 用短视频样本验证混合浏览。缩略图交给系统，播放用 AVKit，暂不引入独立的帧缓存和额外解码器 |

本地媒体优先复用 Quick Look、ImageIO、NSScrollView 和 AVKit。也评估了 [Nuke](https://github.com/kean/Nuke)，目前的本地缩略图和预览需求由系统框架覆盖。

[项目规则与 Skills](AGENTS.md) · [GNU GPL v3.0](LICENSE)
