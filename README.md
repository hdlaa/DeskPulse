# DeskPulse

[![macOS](https://github.com/hdlaa/DeskPulse/actions/workflows/macos.yml/badge.svg)](https://github.com/hdlaa/DeskPulse/actions/workflows/macos.yml)

DeskPulse 是用 SwiftUI 和 AppKit 编写的 macOS 桌面悬浮监视器。小胶囊显示上下行网速，悬停后可以查看资源占用、应用排行、硬件温度和可选的 AI 额度。通过 Swift Package Manager 构建，无第三方包依赖。

[快速开始](#快速开始) · [耗电统计](#耗电统计) · [AI 剩余额度](#ai-剩余额度) · [数据说明](#数据说明)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.jpg">
    <img src="docs/screenshots/overview-light.jpg" width="672" alt="DeskPulse 网速胶囊和展开的详情卡片。鼠标停在 CPU 行时，右侧显示占用最高的五个应用。">
  </picture>
</p>

两组界面预览均使用演示数据和静态背景。实际玻璃效果随桌面背景变化。[查看全部浅色和深色示例](docs/screenshots)

## 快速开始

面向 Apple Silicon 和 macOS 26，使用 Xcode 26 或包含 Swift 6.2 及以上版本、macOS 26 SDK 的 Command Line Tools。温度按本机能读取的探头显示，各机型可用的项目可能不同。

```sh
git clone https://github.com/hdlaa/DeskPulse.git
cd DeskPulse
./build.sh
open DeskPulse.app
```

`./build.sh` 使用 SwiftPM 编译 Release 版本，生成图标、组装应用并验证本机临时签名。它不会安装登录项，也不会申请 Developer ID 签名或公证。更新前请先从胶囊菜单退出旧版。

## 使用

构建完成后可以直接双击 `DeskPulse.app`。首次打开时胶囊位于屏幕右上角。它使用 macOS 的透明玻璃材质，效果会随背后的颜色、系统外观和辅助功能设置变化。

- 悬停在胶囊上查看网速、30 秒趋势、CPU、GPU、内存、电池和硬件温度。移开自动收起。
- 将鼠标移到 CPU、GPU 或内存行，在旁边查看最多五个用量最高的应用或进程。可以直接移动到排行卡片上。
- 单击胶囊或图钉固定详情，再次单击取消固定。
- 拖动胶囊可跨屏移动，也可以停在菜单栏或程序坞上方。松手时，越界的胶囊会弹回鼠标所在屏幕，避开摄像头遮挡区。开启「减弱动态效果」时直接归位。重启后会记住最终位置。右键胶囊或点详情右上角的「…」可移回右上角或退出。
- 点击「…」菜单中的「多彩显示」可在指标独立配色和系统单色之间切换。默认开启，重启后保留上次选择。玻璃背景不受配色开关影响。
- 点击「…」→「开机自动启动」或右键胶囊选择同一项。勾选后，登录这台 Mac 的当前账号时会自动打开 DeskPulse。再次点击取消，当前悬浮窗会继续运行。安装或更新不会主动开启此选项。
- 菜单每次打开时都读取 macOS 的登录项状态。如果提示需要允许，点该项可前往「系统设置」→「通用」→「登录项与扩展」。自动启动不会恢复 Grok Build 的窗口授权。
- 不占用程序坞。硬件、网速和排行均在本机计算，不发送给 AI 服务。只有额度查询和 Grok 登录需要联网。

### 耗电统计

把鼠标移到「电池」行，切换「应用耗电」和「硬件耗电」，查看最近 24 小时的累计读数。「全部」包含接电和电池供电时段，选「仅电池」可排除接电时段。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/energy-dark.jpg">
    <img src="docs/screenshots/energy-light.jpg" width="702" alt="两种耗电视图并排对照。左图按应用的 CPU 能耗排名，右图显示整机耗电、亮屏时长和硬件分项估算。">
  </picture>
</p>

这组示例覆盖了 **12 小时 42 分钟**。左图的 **3.68 Wh** 是 Safari 的 CPU 能耗，右图的 **42.60 Wh** 是同期整机耗电估算。两页数据有重叠，不能相加。

## AI 剩余额度

温度下方显示额度。Codex 和可选的网页额度在首次展开时查询，持续展开时每五分钟刷新，收起时停止定时查询。点击「AI 剩余额度」右侧的刷新按钮可重新查询。查询期间原位显示旋转指示器，结束后恢复按钮。Grok Build 的本地窗口读数随所选窗口的内容变化更新。

- **ChatGPT · Codex** 使用本机 ChatGPT 附带的 [Codex App Server](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt) 查询当前账号的 Codex 限额。显示服务端返回的时间窗口、剩余百分比及本地重置时间。普通 ChatGPT 对话的模型消息次数不在此接口中。查询不发起模型请求，DeskPulse 不需要读取账号凭据文件或对话记录。
- **Grok Build · Team** 打开已登录的 Grok Build 设置 → Plan & Usage。点悬浮卡片中的「Grok Build」或「…」→「选择 Grok Build 窗口」，再在系统选择器中点选该窗口。两条用量都要在窗口中完整可见。SpaceX Models 和 Other Models 各自换算成剩余百分比。不会强制刷新 Grok Build 的页面。
- 选择后，应用只从这个窗口接收画面，不采集声音，也不采集其他窗口。画面变化时使用系统 Vision 在本机识别文字，最多每两秒一次，悬浮卡片收起时也会继续。识别不到完整用量时显示「上次」及时间。可以在「…」中点「停止读取 Grok Build」或用系统菜单结束。重启后需重新选窗。
- 未连接窗口时也可以用「…」→「导入 Grok 用量截图」。读数标有「截图」及图片的修改时间。窗口和截图识别只在本机保存最后一组数值、重置日期、时间和来源，不保存或上传图像。停止读取后可在「…」中点「清除上次读数」。文字识别可能出错，请以设置页为准。
- **可选的 Grok 网页周额度** 使用按周共享额度的账号可以清除 Team 读数后在「…」→「Grok 官方周额度」里登录。若登录后未跳转，点击「前往用量页」。应用从 [Grok 官方用量页](https://grok.com/dashboard/usage) 识别可见的每周总额度。登录会话由独立的 WebKit 数据存储保留，可通过「断开 Grok 连接」清除。Team 读数和网页周额度不会相加。

## 数据说明

网速和占用率约每秒更新，详情展开时才读取实时进程排行和温度。温度约每三秒刷新。首次获取差值需要两个采样点。不可用的数值显示为「—」，没有读数的温度探头会隐藏。

| 指标 | 读数含义 |
|---|---|
| 网速 | 物理网络接口累计字节差除以时间。包括局域网流量，跳过回环、桥接和 VPN 虚拟隧道以减少重复。1 KB/s 为 1,000 字节每秒。上下行曲线独立缩放。 |
| CPU | 总占用来自全核忙碌时间。排行也以整机为 100%，与活动监视器单进程按每核 100% 的口径不同。 |
| GPU | 主卡片取驱动的设备利用率。排行按每秒累计 GPU 执行时间排序，单位 ms/s。并行队列的时间可能重叠，不能把列表相加换算成设备利用率。 |
| 内存 | 总用量由匿名页减可清除页，再加固定内存和压缩内存的实际占用估算。排行使用进程的物理内存占用指标 `ri_phys_footprint`。按 1,024 进制换算。 |
| 电池 | 使用系统电源信息。区分充电中、已充满、已接电源但未充电、电池供电，并显示电量百分比。底部单独保留电池温度。 |
| 温度 | CPU、GPU 分别显示其有效探头的当前最高温度，悬停可看一位小数。电池使用 TB0T 或系统电池读数，SSD 使用 NAND 温度 TH0x。 |

「应用耗电」显示累计 CPU 能耗最高的五个应用。使用系统进程的 CPU 能耗计数器（`rusage_info_v6.ri_energy_nj`）求差，按应用合并后累加，单位为 mWh 或 Wh。参见 [Apple 内核的 CPU 能耗定义](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/recount.h#L131-L133)。不包含屏幕、GPU 等整机耗电。无读取权限、无法归属到应用的进程和两次采样之间退出的任务可能漏计。

「硬件耗电」显示整机耗电、亮屏时长和可读的硬件分项。每秒采样 AppleSMC 整机功率（PSTR，缺失时尝试电池遥测的 SystemLoad）和内建屏背光功率（PBLR、PBwo、PDBR），按相邻读数的平均功率和时间换算为耗电量。至少一块显示器亮起就累计亮屏时长，同时使用多块屏幕也只算一次。外接显示器单独供电的部分不计入。

CPU、GPU、内存、神经网络引擎和显示控制器来自系统 IOReport 的能耗模型。只选各分项的汇总计数器，不重复叠加 CPU 核心、GPU 时间或应用耗电。显示控制器与屏幕背光分开计算。仅当整机与分项覆盖相同时段、整机读数大于分项之和时，才将差额列为「其他估算」，其中包含未拆分的用电和采样误差。缺失的探头会隐藏，悬停在分项上可查看记录时长。AppleSMC 和 IOReport 都是非公开接口，系统升级或机型差异可能影响可用读数。

应用启动时建立基线，首次使用约 10 秒后显示读数，之后约每分钟汇总一次，电源切换时另行汇总。收起详情也会记录。统计窗口滚动 24 小时，最早一段按时间比例折算。休眠、应用退出和安装前的时段不补算。每段保存时间、供电方式、亮屏秒数、硬件能耗及按应用包路径汇总的读数，在本机 `~/Library/Application Support/DeskPulse/Energy/` 按小时归档，自动清理过期文件。退出 DeskPulse 后可删除此目录清空记录。

排行会合并同一个应用包内的辅助进程，尽量把其他子进程归入所属应用。无法归属的进程按进程名汇总。受权限和驱动限制，部分系统服务可能缺失。只列出采样期间有用量的条目。

连接 AppleSMC 时，应用会逐项检查已知温度探头的类型和长度，无需匹配芯片名称。每次刷新会隐藏缺少有效读数的项目，全部不可用时隐藏温度栏。AppleSMC、驱动利用率和 GPU 客户端时间都依赖非公开的接口或字段，系统更新后可能变化。探头映射参考 [iSMC 传感器记录](https://github.com/dkorunic/iSMC/blob/master/src/temp.txt)，GPU 计时参考 [AGX 客户端计数说明](https://github.com/adammikulis/metal-smi)。

## 开发与测试

可以在 Xcode 中直接打开 `Package.swift`。入口位于 `Sources/DeskPulse`，`Sources/DeskPulseKit` 按采样、额度和界面分组，测试位于 `Tests/DeskPulseTests`。使用完整的应用包测试开机自启和窗口授权。已有安装若要沿用原来的偏好设置，可在未纳入版本控制的 `.bundle-id` 中写入原 Bundle ID。

| 命令 | 用途 |
| --- | --- |
| `swift build` | 编译调试版可执行文件 |
| `swift test` | 在完整 Xcode 环境中运行 Swift Testing 单元测试 |
| `./test.sh` | 运行单元测试，将编译警告视为错误，并处理独立 Command Line Tools 的测试框架搜索路径 |
| `./test.sh --ui` | 在有图形桌面的本机额外测试悬浮窗、菜单和离线 WebKit 页面 |
| `./build.sh` | 在仓库根目录生成并验证 `DeskPulse.app` |

推送至 `main` 或提交拉取请求时，[GitHub Actions](.github/workflows/macos.yml) 在 macOS 26 上运行单元测试、打包并校验签名。单元测试覆盖网络计数、历史记录、电池状态、温度探头筛选、面板布局、进程汇总和额度解析。额外的本机界面测试使用模拟指针坐标和模拟登录项服务，不更改系统登录项、不移动系统鼠标、不登录账号。
