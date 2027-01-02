<h1 align="center">
  <img src="CaCrFrameIsle/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="CaCrFrameIsle 白底应用图标"><br>
  CaCrFrameIsle
</h1>

<p align="center">
  在同一个窗口翻看多个文件夹里的图片和视频。<br>
  <sub>macOS 14 及以上 · 仅支持 Apple 芯片（ARM64） · 只读访问 · <a href="LICENSE">GPL-3.0</a></sub>
</p>

<p align="center">
  <a href="https://github.com/cacr92/CaCrFrameIsle/releases/latest"><strong>下载正式版</strong></a> ·
  <a href="#浏览与快捷键">快捷键</a> ·
  <a href="#常见问题">常见问题</a> ·
  <a href="#开发与测试">开发</a> ·
  <a href="CHANGELOG.md">变更记录</a>
</p>

<p align="center">
  <a href="docs/images/browser.webp"><img src="docs/images/browser.webp" alt="合并浏览两个文件夹。左侧选中「全部文件夹」，右侧预览海岛日落，下方并排显示两张图片和一个视频，可按类型和文件名筛选。"></a><br>
  <sub>图为主分支的合并浏览界面。正式版布局可能不同。</sub>
</p>

## 本机安装

1. 在 [GitHub Releases](https://github.com/cacr92/CaCrFrameIsle/releases/latest) 的 **Assets** 中下载 `CaCrFrameIsle-<版本>-macOS-arm64.dmg`。新安装包仅适用于搭载 Apple 芯片（ARM64）的 Mac，不支持 Intel Mac（x86-64）。早期版本的文件名可能没有平台和架构后缀。
2. 退出正在运行的旧版，双击打开 DMG，把 **CaCrFrameIsle** 拖到「应用程序」。
3. 弹出磁盘映像，从「应用程序」启动。点「添加文件夹…」就能开始浏览，无需导入图库。

> **签名说明**　当前发布包使用自签名证书，未使用 Apple Developer ID 签名，也未经过 Apple 公证。macOS 可能会拦截首次打开。详见[签名范围](#签名范围)。

<details>
<summary>如何校验下载的安装包？</summary>

从同一发布页下载配套的 `.dmg.sha256` 文件。把它和 DMG 放进同一个空文件夹，在这个文件夹中打开终端并运行下列命令。

```sh
shasum -a 256 -c *.dmg.sha256
```

输出 `OK` 表示文件内容与发布的校验值一致。若校验失败，先确认两个文件来自同一版本，再重新下载。

</details>

### 软件更新

选择「CaCrFrameIsle → 检查更新…」可立即检查，包括之前跳过的版本。按 <kbd>⌘,</kbd> 或点欢迎页右下角的「软件更新」，即可查看版本、上次检查时间和[发布记录](https://github.com/cacr92/CaCrFrameIsle/releases)。

- **自动检查更新**默认开启。应用运行期间每天检查一次；手动检查发现更新后可选择安装并重启、稍后提醒或跳过该版本。
- **自动下载并安装更新**默认开启。开启后会在后台自动下载，准备好安装后询问是否立即重新启动；选择「稍后」时继续当前版本，并在下次正常退出应用后自动安装。关闭自动检查会暂停自动下载。

## 浏览与快捷键

打开文件夹后，直接按方向键就能切换预览。双击图片或按 <kbd>F</kbd> 进入系统全屏，侧栏和缩略图会收起。再次双击、按 <kbd>F</kbd> 或 <kbd>Esc</kbd> 返回，保留当前选中的文件。普通窗口、无边框查看和全屏使用同一套浏览快捷键。

| 操作 | 快捷键 |
| --- | --- |
| 打开文件 / 添加文件夹 | <kbd>⌘O</kbd> / <kbd>⇧⌘O</kbd> |
| 搜索文件名 / 保留筛选并返回浏览 | <kbd>⌘F</kbd> / <kbd>回车</kbd> |
| 上一个 | <kbd>←</kbd>、<kbd>↑</kbd>、<kbd>Page Up</kbd> 或 <kbd>⌘←</kbd> |
| 下一个 | <kbd>→</kbd>、<kbd>↓</kbd>、<kbd>Page Down</kbd> 或 <kbd>⌘→</kbd> |
| 第一项 / 最后一项 | <kbd>Home</kbd> / <kbd>End</kbd>，也可用 <kbd>⌘↑</kbd> / <kbd>⌘↓</kbd> |
| 查看图片时前进 / 后退一项 | <kbd>空格</kbd> / <kbd>⇧空格</kbd> |
| 缩小 / 放大图片 | <kbd>−</kbd> / <kbd>+</kbd> 或 <kbd>=</kbd>，也可按住 <kbd>⌘</kbd> 使用 |
| 适应窗口 / 100% 预览像素 | <kbd>0</kbd> / <kbd>1</kbd>，也可按住 <kbd>⌘</kbd> 使用 |
| 向右 / 向左旋转 90° | <kbd>R</kbd> / <kbd>⇧R</kbd>，也可按住 <kbd>⌘</kbd> 使用 |
| 显示或隐藏文件信息 | <kbd>I</kbd> 或 <kbd>⌘I</kbd> |
| 切换系统全屏 / 退出 | <kbd>F</kbd> 或 <kbd>⌃⌘F</kbd> / <kbd>Esc</kbd> |
| 切换无边框查看 / 退出 | <kbd>⇧⌘F</kbd> / <kbd>Esc</kbd> |
| 新建窗口 / 关闭窗口 | <kbd>⌘N</kbd> / <kbd>⌘W</kbd> |

翻页按当前文件夹和筛选结果的顺序进行，长按方向键可以连续浏览，到首尾时停下。「全部」会依次浏览图片和视频，只想看图片可先选「图片」。在搜索框编辑文字、操作视频滑块或打开文件面板时，方向键交给相应控件。全屏中按 <kbd>⌘F</kbd> 会展开缩略图栏，搜索后可用 <kbd>⇧⌘F</kbd> 再次收起。

### 打开与筛选

- **临时看几个文件**时，点「打开文件…」并多选。列表按传入顺序排列，同一路径只显示一次。应用不会记住它们所在的文件夹。
- **浏览子文件夹**时，只需添加上级文件夹。左侧树会自动展开有图片或视频的分支，右侧数字是该分支包含的媒体总数。点文件夹名可查看它和所有下级目录中的文件，点箭头或右键选择「展开子文件夹」「收起子文件夹」，可以单独折叠每一级。侧栏顶部的上下箭头菜单可全部展开或收起。折叠不改变正在浏览的文件，仍可见的上级会高亮，重新展开后高亮回到原子目录。点最上层文件夹可返回整个目录。
- **调整文件夹顺序**时，把左侧根文件夹右边的三横线拖到另一个根文件夹的位置，或右键选择「上移」「下移」。子目录跟着根目录一起移动，内部仍按名称自然排序。各窗口共享顺序，已保存访问权限的目录在下次启动时保持排序。拖动不会移动磁盘上的文件。
- **合并浏览**时，点「添加文件夹…」并多选。左侧可切换单个目录和「全部文件夹」。同名目录只显示足以区分它们的上级路径，停留在目录上可查看完整路径。先列出当前目录的文件，再依次列出各子目录的文件。同级目录和目录内的文件都按名称自然排序。父子目录同时添加时，同一路径只显示一次。缩略图、文件信息和无边框查看都会标出来源。
- **排序和切换布局**时，可在缩略图栏的选项菜单里切换胶片条、网格或瀑布流，按名称、修改时间或文件大小排序。选择「名称」会将当前范围内的文件一起按名称自然排序。选择「原始顺序」可恢复目录浏览顺序，单独打开的多个文件则恢复传入顺序。拖动缩略图栏顶部的把手可调整高度；胶片条上滚动滚轮或触控板可前后翻页。切换排序或筛选会尽量保留当前选中的文件。
- **按文件名搜索**时，还能选「图片」或「视频」缩小范围，也可在选项菜单里按最低评分、保留/淘汰和色标筛选，并与搜索、类型组合使用。清空搜索框会保留类型。同时使用多项筛选时，点搜索框旁的回转箭头可一并清除。没有匹配项时，点预览区的「清除筛选」即可恢复全部文件。点序号旁的箭头可收起缩略图，搜索和筛选仍可使用。
- 按 <kbd>⌘N</kbd> **新建窗口**，可以并排对照两个文件。各窗口共用文件夹列表，浏览范围、筛选和选中项彼此独立。关闭最后一个窗口会退出应用，最小化不会。

### 查看细节

图片在全屏时默认按比例适应可用空间。已手动放大或缩小时，切换全屏会保留倍率。用触控板智能缩放可在适应窗口与预览像素比例之间切换。按住 ⌘ 在图片上纵向滚动，可围绕指针所在位置缩放。也可以用触控板捏合，放大后拖动图片查看局部。点悬浮工具条上的百分比，可选 25%、50%、100%、200% 或 400%。同一菜单中的「翻页保持缩放」默认关闭。开启后，在当前窗口切换到尺寸和方向相同的相邻图片时，保留手动倍率和查看位置。适应窗口、旋转、切换视频或跨项跳转会停止沿用上张视口。带 Alpha 通道的图片还可开启「透明区域棋盘格」。旋转和棋盘格都只影响预览。

点图片工具条上的「固定图片对比」可固定当前本地静态图片，再翻到另一张查看并排对比；切到 4 图布局后最多可固定三张参考图。各格可联动缩放、旋转和视口中心，其他格会显示相对首张参考图的亮度偏差百分比。对比只保留缩小后的参考预览，退出、切换媒体范围或内存紧张时释放。

小型本地 GIF 默认显示首帧。点图片工具条上的「播放一次」即可播放，停止或播完后回到首帧，保留缩放和旋转。每边最多 1024 像素，文件不超过 16 MiB，最多 120 帧且总计不超过 6400 万像素。超出范围时保留静态预览。

按 <kbd>⌘I</kbd> 查看尺寸、大小和修改时间。图片还可显示色彩、相机、镜头、曝光参数，以及可选的 IPTC 关键词、说明和 GPS 坐标。展开「预览亮度分布」可查看当前 SDR 预览的 RGB 与亮度直方图、死黑和过曝比例，完全透明像素不参与统计。此图仅供预览参考，不能用于判断原片是否过曝。视频可显示时长、视频编码、标称帧率和首条视频轨的估算码率。有音轨时还可查看音轨数量，以及首条音轨的编码、声道数和采样率。点「在访达中显示」可定位原文件，也可以右键点按缩略图使用同一操作。

图片工具条的「过曝与死黑警示」和「焦点峰值」会在预览上标出剪切像素与高反差边缘，只影响显示，不修改原文件。信息面板的「评分与标记」可设置 0–5 星、红/黄/绿/蓝/紫色标以及保留或淘汰，并可逐步撤销。标记以 XMP 边车文件保存在应用容器中，不修改原图；当前按文件完整路径记录，移动或重命名文件后需要重新标记。缩略图栏的选项菜单可按这些标记筛选。

<details>
<summary>怎样在 RAW 和同名成片之间切换？</summary>

例如同一文件夹里有 `海岸.dng` 和 `海岸.jpg`。添加这个文件夹，选中 RAW，在文件信息面板点「查看对应 JPEG」。点「查看对应 RAW」即可返回。

两个文件各自保留。只有同一目录内的 RAW 与 JPEG、HEIC 或 HEIF 按主文件名一一对应、均可读取且目标在筛选结果中时，面板才会显示入口。在明确不区分大小写的卷上，主文件名中的英文字母允许大小写不同。卷规则未知或区分大小写时按原名匹配。单独打开文件时不配对。

</details>

按 <kbd>⇧⌘F</kbd> 进入无边框查看，标题栏、侧栏、缩略图和信息面板会收起。指针静止约 2.5 秒后控件淡出，移动指针即可唤回。拖动顶部空白处可移动窗口，按 <kbd>Esc</kbd> 返回。视频播放时，控制条隐藏后会把空间让给画面，暂停时仍可操作。

### 播放和管理视频

在访达中直接用 CaCrFrameIsle 打开视频会开始播放。打开整个文件夹、恢复上次浏览或翻到视频时，先显示暂停画面。单击画面可播放或暂停，双击切换全屏。把指针停在进度条上可预览相应时刻附近的画面。拖动时暂时停播，松开后定位并恢复拖动前的播放状态。

- **自动选择内核**。系统可以解码视频和首条音轨时，MP4、MOV 等文件优先使用 AVFoundation。MKV、AVI、WebM、FLV、WMV、M2TS 等文件直接使用内置 libmpv。系统内核准备或播放失败时自动尝试兼容内核。只对可回退的文件重试一次。在「播放 → 播放内核」可查看当前内核并切换，切换时保留位置、暂停状态、倍速和音量。
- **画中画**。点控制条上的画中画按钮或选「播放 → 进入画中画」。系统服务可用时，原生内核复用当前 AVPlayer，兼容内核复用已渲染的视频层。切换视频或内核会退出画中画。主窗口叠加的纯文本字幕不随系统小窗显示。
- **画面与音效**。打开「播放 → 画面与音效」，调节亮度、对比度、饱和度、伽马和色相。均衡器提供 32 Hz 到 16 kHz 十个频段，可选人声、低音、影院和平直预设。首次调节自动切到 libmpv，当前窗口后续视频沿用调节值。面板「重置」只恢复当前页，显式切回 AVFoundation 会重置全部调节并卸载特效字幕。原始文件始终保持不变。
- **选择播放范围**。先在侧栏选目录，也可以搜索文件名。点列表图标或使用「播放 → 视频播放列表」查看这个范围内可在本机读取的视频。点任一项开始播放，选「顺序播放」即可跳过图片和未下载的项目。默认播完停止，也可选择单片循环或列表循环。遇到损坏或不支持的视频会停在该项并提示重试。
- **随机播放**。从当前视频开始，在当前浏览范围或已点播的片单内随机播放一轮，播完停止。按 P 回到上一部，再按 N 会沿刚才的顺序前进。重新点播、变更范围或编辑片单后重新排队。
- **在列表内找片**。可按文件名或上一级文件夹查找，也可只看有书签的视频。普通列表还可以按文件名、修改时间或大小排列。「续播」和「看完」默认按最近观看顺序排列，右键可清除单条观看记录。列表里的查找和排序只用来找片，不会改变浏览范围或连播顺序。
- **自定义片单**。进入「视频播放列表 → 片单」，点加号创建，默认加入当前视频。点片单旁的「…」可重命名、删除、加入当前视频或批量加入当前范围。右键点按缩略图也可加入或移出已有片单。拖动片名前的手柄可排序，右键菜单提供上移和下移。从片单内点播后，上一部、下一部和连播按这个顺序执行。直接切换浏览项目或更改浏览范围后恢复普通顺序。
- **片单范围**。片单保存名称、顺序和文件版本摘要。未打开的文件夹、未下载的文件或不符合搜索条件的条目保留在片单中，播放时跳过。打开原文件夹并选择「全部文件夹」可重新匹配。移动、重命名或替换文件后需要重新添加。移出片单或删除片单不会删除原文件。
- **收藏和续播**。点星标，或右键点按视频缩略图选择「收藏视频」。列表里的「收藏」和「续播」用于在当前结果中找片，连播仍按当前目录和搜索结果排序。想跨目录找片可先选「全部文件夹」。缩略图标有时长、观看进度或看完标记。再次打开未看完的视频会定位到离开处，在「播放」菜单可选「从头播放」。
- **音轨和字幕**。在「播放」菜单或控制条的「…」中选择视频提供的音轨、字幕和章节。可另选一个已下载的 UTF-8 字幕文件（最多 4 MiB），每次提前或推迟 0.1 秒。SRT 和 WebVTT 按纯文本显示，ASS 和 SSA 使用 libmpv 内的 libass 处理定位、颜色和排版。切换视频时会卸载外挂字幕。
- **复看一段**。按一次 <kbd>B</kbd> 标记起点，至少向后播放 0.1 秒再按一次标记终点，第三次按下取消循环。拖到区间之外或者逐帧查看也会取消区间循环。
- **按时间定位**。点左侧时间或按 <kbd>G</kbd> 打开「定位与书签」。可输入秒数、分秒或时分秒，最多保留三位小数。输入 `1:23.500` 到达第 83.5 秒，输入 `+30` 前进 30 秒，输入 `-5` 后退 5 秒。点右侧时间可切换总时长和剩余时间。
- **书签和章节**。在喜欢的片段按 <kbd>S</kbd> 添加书签。按 <kbd>G</kbd> 可命名、删除或点选书签，也能按章节跳转。定位会保留原有的播放或暂停状态。时间轴上会标出章节和书签，悬停时可查看章节名称。
- **截帧导出**。在「播放」菜单或控制条的「…」中选择「截帧并导出 PNG」，只写入应用容器的 `Exports` 目录，不改动原视频或用户目录。完成后可直接分享最近截帧；重新切换视频或退出时会取消未完成导出并清除最近结果。

| 视频操作 | 快捷键 |
| --- | --- |
| 播放或暂停 | 空格 / K |
| 后退或前进 10 秒 | J / L |
| 上一部或下一部视频 | P / N |
| 上一章或下一章 | Y / U |
| 添加书签、打开定位与书签 | S / G |
| 上一帧或下一帧（系统支持时） | 逗号 / 句号 |
| 跳到开头或全片的 10% 至 90% | 0 至 9 |
| 降低或提高倍速（0.25× 至 3×） | [ / ] |
| 降低或提高音量、切换静音 | − / =、M |
| 标记起点、终点和取消循环 | B |

方向键仍可在图片和视频间翻页。搜索、文件面板、滑块等控件保留自己的按键行为。每个窗口独立管理播放模式、音量、静音和倍速。

### 刷新与恢复

下次启动时，应用会恢复上次浏览的根文件夹或「全部文件夹」。也可以直接从访达打开文件夹或指定文件。右键点按侧栏中的目录，选择「从列表移除」，即可清除本机记录，磁盘上的文件和其他窗口已打开的内容都会保留。

点工具栏的「刷新文件夹」会重新扫描当前添加的文件夹及其所有子目录。合并浏览时会刷新全部来源。刷新会保留筛选和仍在列表中的选中项。若文件已移除，优先选中它后面的文件，再尝试前一个。

单独浏览一个文件夹时，可在工具栏的「打开」菜单开启「自动刷新当前文件夹」。默认关闭，切换到其他根目录后需要重新开启。开启后也会监听子文件夹。短时间内的多次变化会合并处理。选中新加入的本地图片时，若文件为空或数据意外结束，应用会短暂检查写入状态，待文件稳定后自动重试一次。原地改写文件或使用网络卷时，系统可能没有发出目录变化通知，此时可手动刷新。

## 文件与隐私

CaCrFrameIsle 在沙盒内只读访问你选择的文件和文件夹。扫描会进入所选目录下的子文件夹，跳过隐藏项目、符号链接和应用等包目录。子文件夹沿用上级文件夹的授权，不单独保存书签。浏览不需要照片图库、辅助功能、输入监控或录屏权限。

- **保存在本机的记录**包括文件夹标识、路径、[只读安全书签](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)和上次浏览的目录范围。路径用于显示和去重，重新访问时通过书签取得授权。
- **观看记录、收藏与书签**保存在本机。以路径、文件大小和时间戳的摘要识别视频，记录不会新增文件访问权限。最近 200 条进度供各窗口共用，播放期间约每前进 15 秒更新一次，暂停和离开时也会保存。开头和结尾各 5%（最多 5 秒）不续播。关闭「记住播放位置」会清空观看记录并停止保存，收藏和主动添加的书签独立保留。每部视频可添加 100 个书签，合计最多 2000 个，名称限 64 个字符。改名、移动或替换文件后可能无法匹配先前的记录。
- **评分与标记**保存在应用容器的 XMP 边车文件中，不修改原图，也不增加文件访问权限。当前以完整路径关联文件；移动或重命名后标记不会自动跟随。清除应用容器数据会一并删除这些边车。
- **媒体留在原处**。应用不会复制、改写、移动或删除原文件，本地卷不建立磁盘缩略图库。每个窗口在内存中最多缓存 96 张本地缩略图，像素数据合计不超过 8 MiB。对不支持 FSEvents 或速度较慢的非本地卷，会把按文件版本和尺寸核对的派生缩略图缓存到应用缓存目录，总量上限 64 MiB；缓存不是访问授权，读取前仍重新核对文件版本。
- **联网检查更新**由 [Sparkle 的独立服务](https://sparkle-project.org/documentation/sandboxing/)处理。主应用的[权限清单](Config/CaCrFrameIsle.entitlements)没有通用出站网络权限，只为两个更新服务添加通信例外。更新不会上传媒体文件、目录路径或书签。

## 常见问题

<details>
<summary>添加文件夹后为什么仍显示原列表？</summary>

如果所选文件夹及其子文件夹中都没有可浏览的媒体，或所选文件夹无法读取，应用会保留原列表。部分子文件夹不可读时，侧栏会显示提示，其他可读分支仍可浏览。若预览区显示「没有匹配的文件」，点「清除筛选」。外接磁盘离线时，侧栏会保留入口。重新连接后点目录重试，授权失效时重新添加该文件夹。

</details>

<details>
<summary>iCloud 文件为什么没有缩略图或预览？</summary>

应用不会主动下载云端文件。看到「iCloud 未下载」时，点预览区的「在访达中显示」，在访达中下载文件后刷新文件夹。单独打开的文件需要重新打开。「iCloud 状态未知」时应用会暂停读取。「本地旧版」表示可以查看本机副本，但它可能还没同步到最新版本。

</details>

<details>
<summary>为什么选择 100% 后看不到原图的全部像素？</summary>

100% 表示预览图的一个像素对应屏幕的一个像素。普通窗口中小图默认不放大。连续快速翻图时，首轮预览长边最多 1024 像素，停留或放大后按需提高到最多 4096 像素。文件信息显示的是原图按方向换算后的尺寸。没有可读拍摄参数时，面板会隐藏该分组。

</details>

<details>
<summary>图片或视频无法预览怎么办？</summary>

先确认文件已写入完成、仍可访问，再点「重新尝试」。图片由 ImageIO 解码。视频要有可解码的视频轨和有限时长。容器扩展名不能保证内部编码可用，受保护、损坏和缺少可用轨道的文件可能无法播放。缩略图优先用 Quick Look。系统视频可进一步取样最多三帧，兼容格式使用 libmpv 在后台限量提取小图。

</details>

<details>
<summary>为什么没有「检查更新…」或无法安装更新？</summary>

旧版如果没有更新入口，需先从 [GitHub Releases](https://github.com/cacr92/CaCrFrameIsle/releases/latest) 安装带更新功能的版本。请从可写的应用目录启动，网络恢复后可再次手动检查。应用会核对[更新清单](https://github.com/cacr92/CaCrFrameIsle/releases/latest/download/appcast.xml)的签名和应用标识，并在解包前验证下载的 DMG。

</details>

## 开发与测试

### 从源码构建

在搭载 Apple 芯片的 Mac 上安装完整的 Xcode 和 Homebrew，并使用原生 ARM64 环境构建和测试。Xcode 需包含 macOS 26 或更新的 SDK，并支持 Swift 6、Swift Testing、测试枚举和 `xcresulttool get test-results`。进入仓库根目录后执行下列命令，首次构建需要联网下载 [Sparkle](Config/Sparkle/Package.swift) 和[视频依赖](Config/MPV/prepare.sh)。

视频依赖固定为 [IINA 1.5.2 通用发行包](https://github.com/iina/iina/releases/tag/v1.5.2) 中的 44 个动态库。构建脚本校验磁盘映像和 7-Zip 解包工具的 SHA-256，只提取动态库并逐一核对[原始摘要](Config/MPV/libraries.sha256)，构建时仅提取 ARM64 部分，嵌入应用并重新签名。已有相同版本的库目录可通过环境变量 `FRAMEISLE_MPV_LIBS` 指定。运行应用无需另装 IINA、mpv、FFmpeg 或解包工具。

[播放桥接](CaCrFrameIsle/Playback)只从应用包加载 libmpv，禁用用户配置、脚本、文件引用、相邻文件自动加载和内核自己的历史记录。画面优先通过 VideoToolbox、OpenGL 和 IOSurface 输出，无法创建加速上下文时使用软件渲染。硬件加速和软件渲染都按窗口或画中画请求的像素尺寸，结合视频宽高比计算输出尺寸。宽高取整到偶数，每个像素缓冲池最多分配 5 个缓冲区。封面与时长共用串行读取，最多缓存 24 张 256 像素以内的封面。

```sh
make setup
make debug
```

`make setup` 安装 [Brewfile](Brewfile) 中的工具。`make debug` 只构建 ARM64 应用，不启动窗口，也不需要固定签名身份。生成的应用位于 `.build/Build/Products/Debug/CaCrFrameIsle.app`。手动运行开发版可用 `make run`，它会先退出当前工作树中正在运行的 Debug 实例。

[App](CaCrFrameIsle/App) 管理窗口、菜单和更新，[Models](CaCrFrameIsle/Models) 管理文件夹、选中项和媒体读取，[Views](CaCrFrameIsle/Views) 负责侧栏、预览和信息面板。修改目标、源码目录或构建配置后，用 `make generate` 从 [project.yml](project.yml) 重新生成工程和共享 Scheme，并一起提交。

### 共享测试环境

所有本地测试都以应用作为 `TEST_HOST`，包括模型测试。请通过 [Makefile](Makefile) 调度到后台共享 macOS 测试机，普通工作区会拒绝直接运行 ⌘U 或 `xcodebuild test`。仅构建 Debug 或 Release 无需测试机。

`macos-test-vm` 是独立的调度工具，`make setup` 不会安装它。已配置该工具的开发机可用 `macos-test-vm status` 查看状态。本地已备好镜像时用 `macos-test-vm setup --project cacrframeisle --local-only`。

| 命令 | 用途 |
| --- | --- |
| `make format` | 格式化 Swift 源码 |
| `make lint` | 检查格式、静态规则、工程一致性、测试隔离、发布流程和混淆样本 |
| `make unit` | 运行模型、媒体读取和预览等测试 |
| `make ui` | 在不可见窗口中验证界面组件 |
| `make test` | 运行全部测试，核对用例清单和参数结果，要求应用行覆盖率至少为 80% |
| `make asan` / `make tsan` | 分别检查内存访问错误和数据竞争 |
| `cacr-build run -- make analyze` | 用 Clang 深度分析播放器的 Objective-C 源文件，核对每个文件是否实际参与 |
| `make ubsan` | 检查已插桩的原生代码中的未定义行为，例如无效移位、未对齐访问 |
| `make malloc` | 复用普通测试包，仅给该组宿主开启 MallocScribble 和 MallocGuardEdges |
| `make test-all` | 一次排队，顺序执行 unit、ui、test、asan、tsan、ubsan、malloc |
| `make profile` | 在共享测试机独立运行[章节播放对照和五项专项检查](#播放专项检查) |
| `make release` | 构建并校验 ARM64 应用 |
| `make check` | 顺序执行 lint、debug、analyze、test 和 release，不安装应用 |
| `make quality` | 本机完整验证，顺序执行 lint、debug、analyze、test-all 和 release |

本机聚合命令分别调度各阶段，进入测试机队列前会释放构建锁。检查器按组独立运行。Debug 增加 Swift 执行器和独占访问检查。静态分析检查本项目的 Objective-C 源码，UBSan 不覆盖 Swift 和未经插桩的预编译播放库。资源生命周期仍需用释放和解绑断言验证。

### 播放专项检查

`make profile` 在宿主机构建一个普通 Debug 测试包，在共享机中为每项复制独立的运行配置，使用 `test-without-building` 执行。每项只选 `ViewerTests/profileChapterPlayback()`，核查实际运行、枚举清单和参数结果。样本为包内的 Tracks.mp4，窗口不可见。每轮探测视频、读取两个章节、等到有可用帧、播放、暂停、定位到第六秒、解绑并检查模型释放。普通测试仍然执行一次当前呈现路径。

| 单项入口 | 核验内容 |
| --- | --- |
| `make profile-compare` | 在同一进程交替使用隐藏控件的 AVPlayerView 和直接显示视频的 AVPlayerLayer。首对预热后各测四轮，比较从探测到首个可读取帧的耗时及整轮 CPU 时间中位数。两侧共用本版探测逻辑。 |
| `make profile-time` | Time Profiler 采样播放用例的 CPU 调用栈。 |
| `make profile-allocations` | 用 Allocations 记录分配事件，解绑后用 `heap -noContent` 核对同一进程的存活块数和大小。分配总量不能作为泄漏量。 |
| `make profile-leaks` | 使用 Leaks 模板录制，解绑后对同一目标用 `leaks -noContent` 单独扫描。无扫描记录时结论为未验证。 |
| `make profile-guard` | 只给该组测试宿主加载 Guard Malloc，核查 libgmalloc 和运行时错误。 |
| `make profile-zombies` | 单独开启 Zombies，核查 Foundation 开关与向已释放对象发消息的诊断。 |

Instruments 只附加到本轮测试报告 PID 且路径与冻结包一致的进程。禁止开启额外授权或采集整机。在 Xcode 27.3 的共享机上，`xctrace export` 没有提供两个内存模板的明细表。保留原始 `.trace`，核对进程对应的分配事件文件。存活块数和泄漏数来自独立的系统工具快照，事件文件字节数仅用于验证录制存在。查看本轮 `profile-*-profile.json`、对应诊断、日志、xcresult 和录制文件。工具拒绝附加、未输出有效样本、测试失败或枚举不符会使专项失败，其他项继续运行。只根据有效记录评估结果，保留未执行和受阻的原因。内存工具改变进程行为，不能用这些耗时和普通运行直接比较。

### 如何阅读诊断报告

在本次测试报告目录查看 `<模式>-diagnostics.json`。`loaded` 记录测试进程实际加载的 Main Thread Checker、Thread Performance Checker、消毒器和分配器开关。`errors` 列出运行时错误和数据异常。`threadPerformance` 按第一个非消毒器栈帧汇总性能提示，请对照对应的 `.log` 找到等待来源。顶层为执行阶段，`enumeration` 为枚举阶段。`threadEvents` 逐条记录原日志行号、进程与线程号、服务质量等级、等待和触发符号。`vmWait` 标识虚拟化等待，`trigger` 区分章节取图、视频管线、JPEG、XCTest、项目栈及未识别路径。两者可以同时成立。每条提示的 `activeTests` 列出日志中当时尚未结束的 Swift Testing 用例，`threadActions` 按具体等待操作汇总。异步回调可能跨越用例，时间重叠只用于定位，归因还需核对完整调用栈。可用 `/usr/bin/python3 -I script/diagnostics.py --audit 文件路径` 回查原始日志。完整分析结果保存在构建机的 `.build/reports/analyze.json`。执行与枚举向 Xcode 请求单例默认 180 秒、最长 300 秒的超时策略。

`test-diagnostics.json` 的 `metrics` 使用秒、帧和 MiB。普通测试按[诊断脚本](script/diagnostics.py)的门槛拦截明显退化。万部视频首次建索引最多 2 秒，复用最多 0.1 秒，搜索和随机一轮各最多 0.6 秒。混排列表索引和两万次相邻查找各最多 0.5 秒。两套内核的 4K 首帧和定位各最多 2 秒，播放到第 2 秒最多用 6 秒，期间至少记录 15 个原始时间戳或渲染帧。门槛用于发现严重退化，帧数不代表屏幕刷新率。

目录提交中位数、CPU 时间和进程累计驻留峰值用于同机对比。峰值包含测试宿主和系统框架，不能据此计算单个播放器的内存增量。消毒器和内存填充会改变耗时，只对普通全量测试应用性能门槛。详见 Apple 的[内存与线程诊断](https://developer.apple.com/documentation/xcode/diagnosing-memory-thread-and-crash-issues-early)、[线程性能检查](https://developer.apple.com/documentation/xcode/diagnosing-performance-issues-early)和[内存分配调试](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/ManagingMemory/Articles/MallocDebug.html)。

### 测试分工

<details>
<summary>按功能查找测试文件、报告与验收范围</summary>

| 测试文件 | 主要覆盖范围 |
| --- | --- |
| [BrowserTests](CaCrFrameIsleTests/BrowserTests.swift) | 目录扫描、同名文件、多窗口筛选与导航、取消、过期请求和授权释放 |
| [FolderTreeTests](CaCrFrameIsleTests/FolderTreeTests.swift) | 递归扫描、树形导航、重叠目录、子目录变化、只读访问和跨目录同名文件 |
| [DualEngineTests](CaCrFrameIsleTests/DualEngineTests.swift) · [MoviePerformance](CaCrFrameIsleTests/MoviePerformance.swift) | 容器与音轨、字幕像素、内核切换、调节面板、画中画代理、授权释放、4K 取帧和定位 |
| [MovieQueueTests](CaCrFrameIsleTests/MovieQueueTests.swift) | 混排和大目录、筛选边界、跨窗口状态、观看记录上限、收藏和外挂字幕解析 |
| [MoviePlaybackTests](CaCrFrameIsleTests/MoviePlaybackTests.swift) | 实际视频帧、轨道与章节、连播、逐帧、区间循环、拖动定位和旧事件隔离 |
| [MovieControlsTests](CaCrFrameIsleTests/MovieControlsTests.swift) | 视频控制条位置、窄窗口、进度与音量滑块、播放速度和切换文件后的解绑 |
| [MovieNavigationTests](CaCrFrameIsleTests/MovieNavigationTests.swift) | 时间定位与书签、章节跳转、随机顺序、跨内核切换、一万部视频索引、时长请求合并和预览帧缓存 |
| [FolderCatalogTests](CaCrFrameIsleTests/FolderCatalogTests.swift) | 多选目录、只读书签、重启恢复、离线回退、移除和 RAW 配对 |
| [FolderWatchTests](CaCrFrameIsleTests/FolderWatchTests.swift) | 自动刷新、连续事件合并、取消监听和资源释放 |
| [MediaFileTests](CaCrFrameIsleTests/MediaFileTests.swift) | 图片方向、原图尺寸、降采样、拍摄参数和损坏媒体 |
| [PreviewTests](CaCrFrameIsleTests/PreviewTests.swift) | 视频轨尺寸与时长、缩放边界、旋转前后原文件字节 |
| [ThumbnailTests](CaCrFrameIsleTests/ThumbnailTests.swift) | 缩略图回退、并发上限、占位图和取消 |
| [ViewerTests](CaCrFrameIsleTests/ViewerTests.swift) | 欢迎页、窗口退出、图片与视频切换、信息面板和播放器解绑 |
| [ViewingChromeTests](CaCrFrameIsleTests/ViewingChromeTests.swift) | 侧栏和缩略图、搜索筛选、无边框查看、状态恢复与更新设置 |
| [ViewerShortcutTests](CaCrFrameIsleTests/ViewerShortcutTests.swift) | 方向键、筛选边界、控件焦点、双击全屏请求、全屏通知后的布局与按键处理 |
| [BrowserLayoutTests](CaCrFrameIsleTests/BrowserLayoutTests.swift) | 最小窗口、长文件名和拍摄参数、同名目录、云端提示、加载中刷新、文件夹错误与选择器取消 |
| [SoftwareUpdatesTests](CaCrFrameIsleTests/SoftwareUpdatesTests.swift) | 更新偏好、下载后重启选择、版本比较、沙盒服务和更新清单配置 |

组件测试直接调用进程内视图和控件，只读取测试包里的 [浏览样本](Fixtures)、[多轨视频样本](CaCrFrameIsleTests/Samples/Tracks.mp4)和本次测试创建的临时文件，不请求系统权限，也不模拟键鼠或操作剪贴板。系统文件面板、真实快捷键、触控板手势、访达联动和全屏播放需单独验证。

多轨样本由 FFmpeg 合成，包含 12 秒纯色 H.264 视频、两条标记为不同语言的静音 AAC 音轨、一条中文字幕和两个章节。测试会读取实际解码帧的时间戳，核对音轨选择、字幕切换及章节起点。其余合成样本包含 MKV 内的 ASS / AC-3 和 DTS、AVI、WebM，以及 5 秒、30 fps 的 4K H.264 移动色块。性能测试记录系统解码输出和兼容内核渲染输出，二者统计位置不同。系统画中画浮窗、实体设备硬解能力及实际音响输出需另行验证。

[检查脚本](script/check.sh) 调用宿主机的 `cacr-build`，把当前源码和样本编译为测试应用并生成校验清单。构建锁释放后才在工作机排队，工作机校验摘要并执行 `test-without-building`。项目标识为 `cacrframeisle`，与快捷回复共用 `macos-test-runner` 和 `run.lock`。配方与鸿蒙配方使用独立的 `macos-test-runner-2` 和 `run-2.lock`。两机均在用户数据目录 `~/Library/Application Support/macOS-TestVM` 下，基础镜像 `macos-xcode-27.3-base` 仅用于克隆。测试任务不挂载宿主目录。GitHub Actions 使用独立的托管 macOS 运行器。

本地报告位于 `/Volumes/data/CaCrBuild/tmp/<构建编号>/reports/cacrframeisle/<运行编号>/artifacts/`，同一运行目录还保存输入摘要和虚拟机日志。可先查 `<模式>.log` 和同名 `.xcresult`。[用例核对脚本](script/verify-tests.jq) 会检查枚举清单、设备摘要和参数化结果，漏跑、跳过或失败都会报错。

仅隔离测试启用 `FRAMEISLE_TEST_HOST`。[测试宿主](CaCrFrameIsleTests/TestApplication.swift) 拦截 AppKit 的非公开快捷指令注册入口，避免临时签名缺少 Team ID 时反复连接 `com.apple.linkd.autoShortcut`。升级系统后需复核。执行和枚举时若出现该连接错误、ImageIO 缩略图尺寸越界或 App Intents 元数据警告，检查会失败。仅 TSan 模式直接链接应用，避免重复添加运行库搜索路径。

</details>

### Release 构建与打包

日常开发、测试和 `make release` 使用临时签名。首次在本机打包时才需要创建固定签名身份。

```sh
make setup-signing
make package
```

`make package` 在 `dist/` 下生成 `CaCrFrameIsle-<版本>-macOS-arm64.dmg` 和配套的 `.dmg.sha256` 文件。执行 `./script/version.sh --dmg` 可查看当前版本的安装包文件名。如需直接安装，把第二条命令换成 `make install`，安装后用 `make verify-installed` 复核。

<details>
<summary>安装路径与本机签名排错</summary>

默认安装到 `/Applications`。如需换到已有且可写的目录，安装与复核需指定同一路径。

```sh
(
  export INSTALL_DIR=~/Applications
  make install &&
    make verify-installed
)
```

[安装脚本](script/install.sh) 会检查旧版签名和应用标识，拒绝覆盖符号链接或正在运行的目标应用。若钥匙串里已有证书却无法打包，请在「钥匙串访问」的登录钥匙串中查看「我的证书」，确认 `CaCrFrameIsle Self-Signed` 唯一、未过期且包含私钥。再次运行 `make setup-signing` 会复用已有身份，不改变系统信任设置。

</details>

<details>
<summary>优化、混淆与构建检查</summary>

[工程配置](project.yml)将应用和测试目标固定为 `arm64`。开发验证、CI、Release 归档和 DMG 验收均只覆盖 ARM64，不提供 Intel 版或通用安装包。

[Release.xcconfig](Config/Release.xcconfig) 只应用于应用目标的 Release 构建与归档。Swift 使用全模块编译和 `-Osize`，链接时删除无用代码并剥离符号。资源目录优先节省空间，开启 PNG 压缩和文本清理。DMG 使用 UDZO 压缩。

Release 排除 `#if DEBUG` 分支，关闭调试动态库、测试支持、预览、断言和覆盖率。编译前检查 `CLANG_COVERAGE_MAPPING` 和 `SWIFT_SERIALIZE_DEBUGGING_OPTIONS` 均为 `NO`。共享 Scheme 不全局启用覆盖率，由测试脚本显式传入 `-enableCodeCoverage YES`，以免覆盖 Release 设置。

[生成脚本](script/prepare-release.sh) 用 SwiftParser 和 SwiftSyntax 在派生目录生成源码副本，为符合条件的内部和私有非泛型类型改名，保留编译期别名，并替换源文件标识。Swift 通过虚拟文件系统映射读取副本，输入摘要负责触发增量编译。Debug 和测试保留原始源码、类型名与调试符号。

[混淆工具](script/ReleaseSources.swift) 保留入口、公开类型及带 `@objc` 等特性的声明，不改写字符串和方法名，部分运行时元数据也会保留。新增依赖类型名的反射、归档或跨语言调用时，需排除相应声明并补充[回归样本](script/verify-release-sources.sh)。

接入 App Intents 时，需移除 [project.yml](project.yml) 和 Release 配置中的 `LM_SKIP_METADATA_EXTRACTION`，复核测试宿主的注册逻辑和构建检查，再运行 `make generate` 与 `make check`。

`make lint` 检查构建、归档和测试目标的生效设置。`make release` 核对生成阶段、编译参数、[应用内容](script/verify-release.sh)及[ARM64 签名与权限](script/verify-app.sh)。[打包脚本](script/package.sh) 会重新构建、签署副本并只读挂载 DMG 复查。遇到警告或错误时停止，构建日志见 `.build/reports/debug.log` 和 `.build/reports/release.log`。

</details>

### 签名范围

GitHub 发布包和本机包使用不同的自签名证书，均没有 Apple Team ID。为加载 Sparkle，打包脚本仅在自签名的应用副本上加入[关闭动态库验证的例外](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation)。这会放宽加载第三方动态库的限制。脚本从内向外签署并校验各项服务、辅助程序、框架和应用，保留强化运行时与只读沙盒。工程权限和 Xcode 归档不含这项例外。有关 Developer ID 分发，请参阅 [Apple 公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)。

### 准备 GitHub 更新

[版本文件](Config/Version.xcconfig) 中的 `MARKETING_VERSION` 是应用版本、构建号和版本标签的唯一来源。只改版本无需重新生成工程。[GitHub Actions](.github/workflows/ci.yml) 仅监听 `main` 上涉及该文件的推送。普通代码或文档推送、PR 和标签不会启动工作流。

<details>
<summary>发布条件、签名密钥与附件校验</summary>

1. 选择未发布过的更高版本号，更新版本文件和[变更记录](CHANGELOG.md)。[发布说明](script/release-notes.sh)优先取同版本小节，没有时取「未发布」。
2. 工作流按数字段比较整次推送前后的版本值。只改注释、空白或在同一次推送中改回原值会跳过构建。版本回退只完成版本比较并跳过发布，只有版本递增才允许直接签名和发布。已有标签和附件不会被覆盖。
3. 发布使用 GitHub 托管的 Apple 芯片 `xcode-27` 运行器，并在构建前用[工具链脚本](script/verify-toolchain.sh)选择 Xcode 27.3（27C47），核对 ARM64、Swift 6.4.4 和 macOS 27.3 SDK（26C57）。缺失或不匹配时停止。本机可执行 `./script/verify-toolchain.sh` 核对当前环境。升级时同步调整脚本并验证两端的构建号。
4. GitHub Actions 不运行测试或 `make quality` 质量检查，相关验证在推送版本前于本机完成。版本递增后，发布任务直接进入独立生产构建，执行 Release 校验，签署服务、框架、应用和 DMG，再用 Sparkle 签署 DMG 和更新清单，并用应用内公钥验签。
5. [发布脚本](script/publish-release.sh) 创建草稿，上传 `appcast.xml`、DMG 和 SHA-256 文件，核对文件名、状态、大小、摘要和主分支版本，再发布并复核标签和附件。上传失败时只清理本次创建的草稿。更新清单始终使用 `appcast.xml`，旧版通过清单中的版本专属下载地址获取带平台和架构后缀的安装包。

发布任务串行执行，只有它具备仓库内容写权限。将 GitHub 的 `release` 环境限制为 `main`，并配置以下密钥。

- `RELEASE_CERTIFICATE_P12` 存放含私钥的加密 PKCS#12 文件，编码为单行 Base64，证书名称为 `CaCrFrameIsle Release`。
- `RELEASE_CERTIFICATE_PASSWORD` 用于解密证书。发布任务只向临时钥匙串导入身份，退出时删除。
- `SPARKLE_PRIVATE_KEY` 对应应用内的 `SUPublicEDKey`，按官方工具导出的单行文本原样保存。

应用签名与更新签名使用独立密钥。换机时按 [Sparkle 密钥说明](https://sparkle-project.org/documentation/#3-segue-for-security-concerns) 恢复。不要将密钥、证书包、密码或令牌写入仓库、共享测试机、日志或发布附件。密钥缺失或签名不符时停止发布。

本机 `make update` 会重建自签名 DMG，使用登录钥匙串中账户为 `com.cacr.frameisle` 的 Sparkle 密钥生成更新附件，不上传。`make verify-update` 仅需公钥，即可复核 `dist/updates/v<版本>/` 中的清单、DMG 和校验文件。签名回归样本见[更新脚本](script/update.sh)。

</details>

## 界面设计

欢迎页的插画延续了白底图标里的落日、山脊和海面。浏览页左侧切换文件夹，底部缩略图跟随当前文件，参考了 [Mac「照片」的导航方式](https://support.apple.com/zh-hans/guide/photos/pht8b9ba4aa9/12.0/mac/27) 和 [Pixea](https://www.imagetasks.com/pixea/) 的查看控件。

侧栏、工具栏和检查器使用 SwiftUI，文件名搜索使用 AppKit 的 [NSSearchField](https://developer.apple.com/documentation/appkit/nssearchfield)。macOS 26 及以上使用 [Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)，较早系统使用标准材质。图片背景从预览取色，开启「降低透明度」或「增强对比度」时关闭染色。无边框查看使用纯黑背景。

<details>
<summary>GitHub 项目调研与技术取舍</summary>

交互按本项目的只读沙盒和窗口生命周期实现。视频兼容层直接复用 IINA 分发的动态库、mpv 客户端头文件和十段均衡器的滤波参数。

| 参考项目 | CaCrFrameIsle 中的实现 |
| --- | --- |
| [FlowVision](https://github.com/netdcy/FlowVision/blob/f3daa97b63847defa23d4319936b9a356fbc801d/FlowVision/Sources/Views/LargeImageView.swift) · GPL-3.0 | 在同一预览区切换图片和系统播放器 |
| [SimplePhotoViewer](https://github.com/sonpython/SimplePhotoViewer/blob/4d8edc9feea22153ed876a07882ccc191a82db2c/SimplePhotoViewer/ThumbnailIconView.swift) · MIT | 用 Quick Look 请求缩略图，每个窗口独立管理选中项 |
| [qView](https://github.com/jurplel/qView/blob/b8b993a5e0433ba7fa066e68d2346cc7dd1a7a8c/src/actionmanager.cpp) · GPL-3.0 | 将切换、缩放和旋转绑定到快捷键，用 NSScrollView 管理缩放与滚动 |
| [IINA](https://github.com/iina/iina/blob/8f92756a1ed274c526946eb67c11ecfe75ed970a/iina/ThumbnailCache.swift) · GPL-3.0 | 分开处理缩略图与播放，限制并行取帧数量 |
| [IINA 渲染与事件处理](https://github.com/iina/iina/blob/v1.5.2/iina/MPVController.swift) · [均衡器](https://github.com/iina/iina/blob/v1.5.2/iina/PlayerCore.swift#L1690-L1699) | 合并唤醒通知，串行处理各内核事件，复用中心频率与带宽算法，通过 libavfilter 应用增益 |
| [IINA 播放核心](https://github.com/iina/iina/blob/f0a417a2b10448435d08a5b390acef9868963b89/iina/PlayerCore.swift#L1208-L1342) | 分离单片循环、列表循环和区间循环。用 AVPlayerItem 的播放终点和媒体选项处理区间、音轨和字幕 |
| [IINA 进度条](https://github.com/iina/iina/blob/f0a417a2b10448435d08a5b390acef9868963b89/iina/PlaySliderCell.swift#L129-L165) · [mpv 悬停提示](https://github.com/mpv-player/mpv/blob/26d96d4092fd89037b14eb8cf6d873bda23e0a05/player/lua/osc.lua#L960-L991) | 将章节时间映射为刻度，用悬停时刻确定章节。两个内核共用同一条时间轴 |
| [VLC 书签管理](https://github.com/videolan/vlc/blob/c7262f316f4f2036288fd4216a77180b5ce2357a/modules/gui/qt/dialogs/bookmarks/bookmarks.cpp#L85-L140) · [随机播放](https://github.com/videolan/vlc/blob/c7262f316f4f2036288fd4216a77180b5ce2357a/src/playlist/randomizer.c#L386-L416) | 按视频管理可编辑书签。随机播放按需抽取下一项，分开处理预看和实际前进，保留回退顺序 |
| [mpv 快捷键](https://github.com/mpv-player/mpv/blob/58b912f0c0eeb94e29d81883a1859aa8f42feeaf/etc/input.conf#L79-L100) · [续播记录](https://github.com/mpv-player/mpv/blob/58b912f0c0eeb94e29d81883a1859aa8f42feeaf/player/configfiles.c#L213-L254) | 逐帧时暂停，分别处理定位和切换视频。按文件版本摘要保存有限数量的观看记录 |

项目也评估过 [Nuke](https://github.com/kean/Nuke)。现有的本地缩略图和图片预览需求由 Quick Look 与 ImageIO 覆盖。

</details>

## 许可

CaCrFrameIsle 采用 [GNU GPL v3.0](LICENSE)。软件更新使用 [Sparkle](https://github.com/sparkle-project/Sparkle)，[Swift 包清单](Config/Sparkle/Package.swift) 固定二进制版本和 SHA-256，应用内附 [Sparkle 许可](CaCrFrameIsle/Resources/Sparkle-LICENSE.txt)和[视频组件说明](CaCrFrameIsle/Resources/Media-LICENSE.txt)。视频运行库的上游构建脚本见 [iina/deps-buildscripts](https://github.com/iina/deps-buildscripts)，mpv 客户端头文件保留上游 ISC 许可。对外分发前需按各组件的确切构建版本核对许可、版权告知与对应源码。

[项目协作规则](AGENTS.md) · [变更记录](CHANGELOG.md) · [反馈问题](https://github.com/cacr92/CaCrFrameIsle/issues)
