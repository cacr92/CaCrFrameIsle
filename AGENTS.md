# CaCrFrameIsle 项目规则

本文件是唯一维护的项目规则。其他助手入口只写一行 `@AGENTS.md`。协作、文档、提交说明和面向用户的提示使用简体中文，产品名固定为 CaCrFrameIsle。保留已确认的白底图标和 GPL-3.0 许可。应用版本唯一来源是 [Config/Version.xcconfig](Config/Version.xcconfig) 中的 `MARKETING_VERSION`，按用户指示调整。

## 支持平台

- CaCrFrameIsle 仅支持搭载 Apple 芯片（ARM64）的 Mac，最低系统版本为 macOS 14。开发、静态分析、测试、性能验收、CI 和发布均以原生 `arm64` 为准。
- 不支持 Intel Mac（x86-64）。无需构建、验证、维护或发布 `x86_64` Release，也无需制作通用安装包。缺少 Intel 架构不算测试遗漏或发布阻碍。
- [工程配置](project.yml)将应用和测试目标的 `ARCHS` 固定为 `arm64`。Release 构建、归档和 DMG 内的主程序及视频动态库只包含 `arm64`。上游依赖可采用通用发行包，保留原始摘要与签名校验，按 ARM64 验收。

## 开始工作

1. 先查 Git 状态、分支、远端和 worktree。并行任务使用隔离工作树。保留用户及其他任务的改动，提交前逐项核对差异，使用中文提交信息。
2. 仅在仓库根目录已有 `.codegraph/` 时，先用 `codegraph_explore` 或 `codegraph explore` 定位源码和调用链，再读文件或搜索。没有索引时直接查源码，不主动建索引。
3. 查下方 Skills 表，按当前任务选用最相关的技能。先读对应的 SKILL.md。技能缺失时使用项目现有工具和官方文档，不在公开仓库写入本机目录、令牌、账号或用户样本。
4. 先找 Apple 系统框架和项目已有实现。引入依赖前核对维护状况、最低系统要求、沙盒行为、许可证和必要性。类似产品的交互参考见 [README](README.md)，借鉴前核对原始项目，不直接搬运其代码和素材。

## 共享 macOS 测试机与零权限测试

- 通过 `macos-test-vm` 把 `cacrframeisle` 与快捷回复 `cacrquickreply` 调度到 `macos-test-runner`，共用 `run.lock`。配方组和鸿蒙配方使用 `macos-test-runner-2` 与 `run-2.lock`。同组串行，两组可并行。两机在用户数据目录 `~/Library/Application Support/macOS-TestVM` 下复用 `macos-xcode-27.3-base`，基础镜像只用于克隆。先查该目录的 `AGENTS.md`、`README.md` 和 `macos-test-vm status --project cacrframeisle`。禁止更换标识、重复下载、绕过队列或接管、停止其他任务。
- 本项目用 `cacrframeisle` 作为任务标识。通过 `make unit`、`make ui`、`make test`、`make asan`、`make tsan`、`make ubsan`、`make malloc`、`make test-all` 或 `make profile` 调度。所有这些模式都使用应用作为 `TEST_HOST`。即使用例只创建隐藏窗口，直接在宿主机测试也可能启动应用并切走焦点。不得在用户桌面运行 ⌘U、直接执行 `xcodebuild test`、运行应用代替测试或用桌面自动化补验。
- 本机只运行不启动应用的静态检查、构建和调度。脚本校验项目标识、虚拟机型号和任务目录，Xcode 测试目标也有独立构建保护。版本 CI 在 GitHub 托管的独立 macOS 虚拟机中执行。环境变量不能代替硬件检查。环境故障由代理自行修复并重跑，禁止回退到用户桌面。
- `script/check.sh` 通过 `cacr-build` 在宿主机取当前源码和测试样本，用 `script/prepare-tests.sh` 生成测试宿主、测试包、运行清单和 `tests.sha256`。宿主机构建名额最多等待 3 小时，超时不投递。释放构建锁后才进入测试机队列。宿主机与客户机各校验一次摘要，保留传输包的 `source.sha256`。客户机只运行 `test-without-building`，不安装依赖。不要将等待测试机的命令整体包入构建锁。每次独立工作目录，按项目和运行编号保存结果。不要挂载宿主机目录，不复制签名、钥匙串、私钥、真实媒体库或 Git 历史。共享测试机仅运行可信代码，不读取、删除其他项目的数据。

- 曾有界面测试模拟快捷键和文本输入，运行时出现 testmanagerd 请求启用第三方输入法的弹窗。测试通过也可能打扰用户。禁止将此类测试重新接入本地、Xcode Scheme、脚本或 CI。
- 只用 Swift Testing 单元测试目标。界面测试用 NSHostingView 与不可见、非主窗口的 NSWindow，直接调用模型和控件接口。参见 [ViewerTests](CaCrFrameIsleTests/ViewerTests.swift)。测试后解除视图关联，确认窗口未显示、未取得键盘焦点。
- 不启动跨进程 UI 测试 Runner，不模拟键鼠输入，不切换输入法，不操作剪贴板、屏幕、系统设置或授权弹窗。测试不得请求输入监控、辅助功能、录屏、相册、文件夹、麦克风、摄像头等系统权限。遇到弹窗停止触发路径，检查测试日志并修正测试，不代点允许、不关闭系统保护、不重置用户权限。
- 只读取测试包的 Fixtures 和本次测试创建的临时文件，结束后清理。用模型输入覆盖筛选、导航、错误和取消。系统文件面板、真实快捷键、触控板手势等系统边界单独说明覆盖范围。由代理自动验证可控路径，禁止让用户手动验收或把组件测试当作系统交互通过的证据。
- 目录访问、播放器、视图等资源要覆盖持有与释放两个阶段。用弱引用验证最后一个使用者离开后访问对象能释放，用视图切换验证旧播放器已解绑。测试入口和对应文件见 [测试分工](README.md#测试分工)。

## 媒体浏览经验

- 高清预览的离屏测试先确认窗口关联、内容尺寸和首轮像素请求已经就绪，再旋转、缩放到明确比例。不要把控件出现在视图树中当作布局已经完成。分别核对请求档位、解码像素、旋转、缩放比例和滚动位置，在 ASan、TSan 下也要保留这些断言。
- 每个窗口独立管理选中项、过滤条件和异步请求。按 URL 保持选中项，处理零结果、首尾边界、同名不同路径和过期任务。打开空目录或失败时保留原列表。单次枚举只读取当前目录，由 FolderTree 递归扫描用户授权范围内的普通子目录。跳过隐藏项目、符号链接和应用等包目录，保留包含媒体的分支。每层的媒体文件和子目录分别按系统自然顺序排列。
- 沙盒只读取用户明确选择的文件和目录。目录授权覆盖扫描、缩略图与预览生命周期，视频授权持续到播放器释放。按成功获取的次数配对释放。不要为修复文件不可读而扩大权限。
- 缩略图用 Quick Look。图片预览用 ImageIO 按方向降采样，尺寸来自原图，预览长边上限见 MediaFile。小图默认不放大，适应窗口和捏合用 NSScrollView。旋转只改显示，验证源文件字节不变。没有拍摄参数时隐藏空分组。
- 在本机曾遇到 SwiftUI 视频组件初始化崩溃，崩溃栈进入 AVKit 的 SwiftUI 适配层。保留直接引用 AVPlayerView 的窄桥接，检查可播放性、视频轨、旋转尺寸和有限时长。原生章节视频在绑定前识别，使用现有 AVPlayerLayer，避免 AVKit 在控件已隐藏时额外生成章节插图。退出画中画保留内嵌画面，切换内核和关闭时必须解绑。切换或关闭时暂停并解绑播放器。改动这里须覆盖图片到视频再回图片、损坏文件和快速切换。
- 保持 Swift 6 并发检查，视图与窗口状态由主执行器维护。目录扫描和图片解码放在界面更新路径之外。仅在任务未取消且请求仍有效时更新视图。

## 验证与交付

- 凡涉及视觉验收，最终回复必须按界面或场景成对直接展示「修改前」「修改后」的实际渲染图片，并简述可见变化。不能只给文字、文件路径、下载链接或测试报告。使用相同的样本、窗口尺寸、外观和浏览位置，新增模式用旧版最接近的界面作对照并标明差异。
- 开始界面修改前保留基线图，缺少基线时从修改前的源码在隔离工作树中补取。通过共享测试机的不可见窗口离屏渲染，只用测试样本，不截取用户桌面，不用设计稿代替实测图。缺少任一侧图片时说明原因，不能宣称视觉验收完成。
- 工程由 XcodeGen 生成。改动目标、目录或构建配置后运行 `make generate`，核对并同步提交 project.yml、工程和共享 Scheme。不要只改生成文件。缺工具时用 `make setup`，具体命令见 Makefile。
- 修复缺陷时补回归样本。模型先跑 `make unit`，组件先跑 `make ui`，交付前跑 `make check`。并发与内存相关改动分开跑 `make tsan` 和 `make asan`。以本轮日志、xcresult 和 xccov 为准。检查没有漏跑、失败或跳过，应用行覆盖率门槛由 script/check.sh 维护，不能通过删测试或降低门槛掩盖问题。
- 改动调度、测试目标或验证规则时执行 `cacr-build run -- make lint` 和 `make test-all`。`script/verify-isolation.sh` 用替身检查全部入口在调度失败时会停止，并验证伪造客户机环境和普通工作区构建均被拒绝。`make test-all` 在一次排队中顺序执行 unit、ui、test、asan、tsan、ubsan、malloc 七种模式，汇总所有失败。查看调度器返回的本轮结果目录下的 `artifacts/`。不得用其他运行的报告填补漏跑用例。
- 测试完成后按同一组参数枚举 Xcode 测试清单，对照 xcresult 的用例标识及参数结果。七组回归中只允许 `make unit` 和 `make ui` 排除各自范围外的用例。独立专项只枚举并验证指定的章节播放用例，不能计为全量回归。发生意外重启、漏跑或跳过时检查本轮报告，逐项列出失败、跳过和未执行。每组参数都必须通过，应用行覆盖率至少 80%。不要采信最后一条成功日志。
- 所有 CI/CD 工作流只监听 `main` 上版本文件的推送。普通推送、PR、标签、定时和手动事件都不启动工作流。比较整次推送前后的版本值，只有版本值增加才执行生产构建和发布，版本回退只比较版本并跳过发布；云端不运行测试或质量检查，相应验证须在推送版本前于本机完成。修改触发逻辑时用临时样本验证多提交推送、版本回退和仅改格式，不为测试改动实际版本或打标签。
- 如需推送，检查远端是否前进，只推本任务提交。核对本地与远端 SHA、工作区状态。普通推送确认无工作流运行，版本推送核对 GitHub Actions 结果。在报告中区分通过、未覆盖与受阻项，不以覆盖率或测试通过承诺零缺陷。

## 静态分析、运行时诊断与性能回归

- 日常交付用 `make check` 顺序完成 lint、Debug 构建、Clang 静态分析、全量普通测试和 Release 校验。完整诊断用 `make quality`，以七组测试替代其中的普通测试。版本 CI 不运行这些测试或质量检查，发布前须先在本机完成并保留结果。聚合命令和测试命令自行调度，禁止在外层持有构建锁等待测试机。
- 单独分析用 `cacr-build run -- make analyze`。逐个确认播放桥接层的 Objective-C 源文件已分析，核对本轮 `analyze.log`、`analyze.json` 和 xcresult 的错误、构建警告、分析警告均为零。保留 Swift 6 完整并发检查、警告视为错误、Debug 执行器和独占访问检查。禁止将测试入口、消毒器或诊断环境带进 Release。
- 并发和内存改动按上节分别验证 ASan、TSan。修改 Objective-C、C 接口、裸指针或帧缓冲区时另跑 `make ubsan` 检查未定义行为，涉及分配与释放时另跑 `make malloc` 检查内存填充和大块分配的保护页。四组独立运行。UBSan 只覆盖插桩的原生代码。预编译库内部、泄漏和资源释放须另取证，保留弱引用、解绑及取消断言。
- 核对每组 `<模式>-diagnostics.json` 的实际加载项、原始日志及 xcresult。检查器缺失或混用、主线程违规、消毒器报错、独占访问冲突、超时或运行时警告均需排查。诊断 JSON 顶层对应测试执行阶段，`enumeration` 对应再次启动宿主的枚举阶段。逐条检查 `threadEvents` 记录的原日志行号、等待符号、虚拟化路径、触发工作和项目栈。虚拟机等待可以由应用触发。未识别的栈须回查原文。必须查完整日志，分别列出执行和枚举阶段 Thread Performance Checker 等待提示的次数、栈顶模块及影响，结合完整调用栈检查业务路径，禁止静默忽略或只看摘要。
- 全量性能对比只用普通 `test` 组的同机同配置、同样本结果。核对万部视频的索引、复用、搜索与随机播放、两万次相邻查找、目录提交中位数、双内核 4K 首帧与定位耗时、前两秒帧数、CPU 时间和驻留峰值。门槛以 [诊断脚本](script/diagnostics.py) 为准，缺失、重复、非法或越界的测量必须排查，不能为通过检查放宽门槛。说明虚拟机、计量位置和进程峰值的局限，不能由一次结果推断最高性能。
- 在共享测试机用 `make profile` 运行[专项检查](README.md#播放专项检查)。在普通包内交替测量两条章节呈现路径，首对只预热，单列首帧和进程 CPU 时间中位数。该对照不能代替整版前后对比。Instruments 的 Time Profiler、Allocations、Leaks 及 Guard Malloc、Zombies 各用独立进程，不能与消毒器或普通性能数据混用。
- Instruments 仅使用 `--no-prompt` 和本次用例报告、可执行文件路径验证通过的 PID。禁止全机采样、按进程名附加、操作权限提示、提权或更改系统设置。核验本轮工作负载、目标进程和实际样本，检查 Leaks 扫描次数与泄漏记录。若 Xcode 只提供内存录制文件，保留原始数据并逐项标明取证来源。仅在现有开发模式、组权限和宿主调试权限都已核实后，用 `heap` 和 `leaks` 对同一 PID 作无内容快照。无有效样本或扫描时报告受阻，不能据此宣称无泄漏。Guard Malloc 查宿主动态库，Zombies 查 Foundation 运行时开关。任何一组失败仍须完成其余独立组，保留本轮证据。
- 从冻结输入到实参核对结束保持验证工作树的测试清单稳定，主线同步放在交付工作树。仅因主线前进不重复投递。若外层脚本报告清单变化，保留失败状态，用本包源码摘要、原始声明、用例树及设备摘要逐项复核并列出差异，分别报告命令状态与冻结输入的测试结果。禁止混用轮次或将新增用例计入原验证。
- 新增检查模式时同步构建、测试包摘要、模式筛选、实参核对、隔离替身、诊断回归样本和 [命令说明](README.md#共享测试环境)。验证失败保留本轮证据，各组单独列出通过、失败、跳过和未执行。

## 每次提交前先同步 main

1. 每次执行 `git commit` 前，先检查 `git worktree list` 和本地 `main` 所在工作树的状态，执行 `git fetch origin main` 获取远端最新提交。逐项修复时每次提交都要重新检查。
2. 在确认不会影响其他任务后，将本地 `main` 仅以快进方式同步到 `origin/main`，核对本地 `main`、`origin/main` 和远端 `refs/heads/main` 的 SHA 完全一致。若有未提交改动阻碍同步、历史分叉或远端不可用，先解决同步问题再提交。不得覆盖、暂存或清理其他任务的改动，不得强制修改分支指针。
3. 同步完成后，在隔离工作树将本任务对齐最新 `main`。基线有变动时重新验证，核对待提交差异和提交范围，再用中文提交。推送前若远端再次前进，重复同步、对齐和验证。推送后安全快进本地 `main`，复核两端 SHA 与工作树状态。

## Release 构建与打包

- [Release 配置](Config/Release.xcconfig) 仅挂在应用目标的 Release 上。Xcode 的 Release 构建、归档和所有打包入口必须执行全模块 `-Osize` 优化、无用代码删除、资源目录空间优化、PNG 压缩与文本清理、调试代码移除、符号剥离和类型名混淆。调试日志、测试入口和开发专用代码放在 `#if DEBUG` 内。禁止把 Release 设置或生成的源码带入 Debug、测试和消毒器构建。
- 在 [project.yml](project.yml) 保留 Release 的 `DEPLOYMENT_POSTPROCESSING` 和编译前生成阶段的联动。普通 Release 构建与 Archive 都要运行 [生成脚本](script/prepare-release.sh)。[混淆工具](script/ReleaseSources.swift) 只向派生目录写副本、映射和编译输入摘要。映射同时覆盖 Xcode 传入的路径和解析符号链接后的真实路径，回归检查须验证编译器实际读到混淆类型。禁止改写原文件、提交副本或在生成失败后退回普通源码。
- 新增按名称查找、反射、持久化或对外暴露的类型时，先排除需要固定名称的声明并补回归样本。引入 App Intents 时恢复元数据提取。
- 修改发布流程时用 `make lint` 检查两种配置和混淆样本，执行 `make test-all` 和 `make check`。另验一次从干净目录直接归档和只改生成工具后的增量构建。本机有签名身份时用 `make package` 复核只读挂载的 DMG。打包、安装和直接调用 [打包脚本](script/package.sh) 都必须先构建并校验当前 Release，遇到警告、错误、未混淆或调试与测试残留时停止交付。

## 本机签名与安装

- Debug、`make check` 和 CI 使用临时签名，不创建或导入证书。只有本机打包需要固定身份，首次用 `make setup-signing`。检查登录钥匙串中证书与私钥组成的身份，自签名身份可能不在 `security find-identity -v` 的列表中。缺失、重名或过期时停止打包，不降级签名、不调整系统信任。
- Release 关闭 Xcode 默认权限注入，同时用 [权限文件](Config/CaCrFrameIsle.entitlements) 显式保留沙盒和用户所选文件只读访问。仅关闭注入会连同沙盒一起移除。用 [校验脚本](script/verify-app.sh) 核对 ARM64 主程序及嵌入组件的签名和强化运行时，并验证主程序的实际沙盒权限、图标与版本。
- `make package` 只签名 Release 副本，核对只读挂载的 DMG 后输出安装包和校验文件。仅在用户要求安装时运行 `make install`。安装前检查已有应用的路径、进程与签名，安装后用 `make verify-installed` 复核。不提交构建产物、私钥、证书或本机配置。
- 更新说明记在 [变更记录](CHANGELOG.md) 的“未发布”下，不能据此改动版本。区分本机自签名、真实交互、跨机器验证、Developer ID 签名、公证与正式发布。

## Skills 索引

以下为本项目可用的任务入口。名称按本机技能目录记录，插件技能带前缀。使用前核对当前会话是否提供。按需选择，不要求安装或全量运行。技能自带的发布、系统授权或外部写入步骤不构成用户授权。

| 任务 | 优先匹配的 Skills |
| --- | --- |
| Swift 语言、值类型、并发与取消 | `write-swift`、`swift-concurrency` |
| SwiftUI 状态、布局、API 审阅 | `swiftui-specialist`、`swiftui-expert-skill`、`swiftui-pro` |
| 桌面场景、菜单、侧栏、检查器 | `build-macos-apps:swiftui-patterns`、`build-macos-apps:view-refactor` |
| AppKit 控件、播放器、滚动视图 | `build-macos-apps:appkit-interop` |
| 多窗口、窗口大小与恢复 | `build-macos-apps:window-management`、`app-resizability` |
| 原生设计、系统材质与新 SDK 兼容 | `macos-design-guidelines`、`apple-design`、`build-macos-apps:liquid-glass`、`swiftui-whats-new-27`。新 API 要保留最低系统版本回退 |
| 动态字号、对比度、VoiceOver 语义 | `accessibility-dynamic-type-specialist`、`accessibility-sufficient-contrast-specialist`、`accessibility-voiceover-specialist`。使用静态检查和进程内断言 |
| 启动调试与脱敏日志 | `build-macos-apps:build-run-debug`、`build-macos-apps:telemetry` |
| 测试设计、迁移与失败定位 | `swift-testing-pro`、`modernize-tests`、`tdd`、`build-macos-apps:test-triage`、`diagnosing-bugs` |
| 大目录、耗时、内存和卡顿 | `swiftui-performance-audit`、`xctrace`。仅分析本应用和专用样本，自动化不得发起提权或授权请求 |
| 签名、沙盒、归档、公证 | `build-macos-apps:signing-entitlements`、`build-macos-apps:packaging-notarization` |
| 独立 Swift Package 或工具模块 | `build-macos-apps:swiftpm-macos`。主应用仍使用 Xcode 工程 |
| 后续快捷指令与 App Intents | `app-intents-specialist`、`app-intents-whats-new-27`，仅在有该功能需求时使用 |
| 产品研究、交互设计、图标与原型 | `product-design:index`、`product-design:research`、`product-design:audit`、`product-design:ideate`、`prototype`、`imagegen` |
| 领域建模、架构、精简改动 | `domain-modeling`、`codebase-design`、`improve-codebase-architecture`、`andrej-karpathy-skills:karpathy-guidelines` |
| 代码审查、PR、CI 排错 | `code-review`、`github-pr-review`、`gh-address-comments`、`gh-fix-ci`、`pr`、`triage` |
| 权限设计、依赖告警和修复验证 | `security-threat-model`、`codex-security:assess-patch-risk`、`codex-security:propose-security-hardening`、`codex-security:resolve-dependency-alert`、`codex-security:verify-fix` |
| 提交、版本记录、中文文档与复盘 | `source-command-commit`、`changelog-generator`、`humanizer-cn`、`perfect-docs`、`retro`、`writing-for-agents` |
