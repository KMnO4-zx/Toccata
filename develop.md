# Toccata 开发指南

本文面向希望在本地构建、修改或二次开发 Toccata 的开发者，介绍代码结构、运行方式、数据边界和发布流程。所有命令均从仓库根目录执行，另有说明的除外。

协作流程见 [贡献指南](CONTRIBUTING.md)。Windows 客户端目前处于方案讨论与贡献者招募阶段，入口位于 [apps/toccata-windows/](apps/toccata-windows/README.md)。

## 架构与目录

Toccata 由 Rust 键盘采集服务和 SwiftUI / AppKit 工作台组成。任务功能由工作台独立提供，采集服务离线时仍可使用。

| 目录 | 职责 |
|---|---|
| [core/toccata-core/](core/toccata-core/) | CGEventTap 与 HID 采集、按键配对、SQLite 批量写入、Unix socket 广播 |
| [apps/toccata-studio/Sources/](apps/toccata-studio/Sources/) | 任务、日历、回顾、菜单栏面板、键盘统计与分享界面 |
| [apps/toccata-studio/Tests/](apps/toccata-studio/Tests/) | Swift 逻辑、存储与界面集成测试 |
| [apps/toccata-windows/](apps/toccata-windows/README.md) | Windows 客户端独立开发目录，当前处于规划阶段 |
| [shared/](shared/) | IPC 与数据库契约、键盘布局、版本信息、品牌和系统本地化资源 |
| [scripts/](scripts/) | 资源同步、App 构建、DMG 打包、发布与脚本测试 |
| [docs/releases/](docs/releases/) | 各版本发布说明 |
| [.github/workflows/release.yml](.github/workflows/release.yml) | 手动触发的构建与 GitHub Releases 发布工作流 |

后台服务将键盘原始事件写入 `toccata.db`，通过 socket 推送实时事件和落盘通知。Studio 只读键盘数据库，独立读写任务库 `tasks.sqlite` 和可重建的统计缓存。修改跨进程消息、数据库字段或统计语义前，先阅读 [shared/protocol.md](shared/protocol.md)。

## 构建与运行

### 从最新源码构建

准备好下方列出的开发环境后，在准备存放源码的目录依次执行以下命令，克隆 `main` 分支的最新代码并打包完整 App：

```bash
git clone --branch main https://github.com/KMnO4-zx/Toccata.git && cd Toccata

./scripts/build-app.sh
```

产物位于仓库的 `dist/Toccata.app`，已包含键盘采集服务。构建完成后，在同一终端运行以下命令即可打开：

```bash
open dist/Toccata.app
```

### 环境要求

- macOS 13 或更新版本。
- Git，用于克隆源码。
- Rust 工具链（`cargo`、`rustc`）。
- 本地开发、交互验证和发布构建统一使用 **Xcode 27.3 / macOS SDK 27.3**。运行 `xcrun --sdk macosx --show-sdk-version` 确认输出为 `27.3`。应用的最低运行版本仍为 macOS 13。
- Python 3，用于运行打包与构建信息脚本的测试。

### 构建独立测试版

`--test` 仅更新 `dist/Toccata Test.app`。验证交互改动时，运行以下两条构建命令，用同一份源码更新标准版和测试版。两个命令都不会替换 `/Applications` 下的安装版。

```bash
./scripts/build-app.sh
./scripts/build-app.sh --test
open "dist/Toccata Test.app"
```

标准版与安装版共用应用标识和默认数据目录。要试用 `dist/Toccata.app`，请先退出正在运行的标准版，再打开刚刚构建的应用。

测试版使用正式的工作台和菜单栏界面，状态栏图标旁标有 `Test`。它使用独立的应用标识 `com.toccata.studio.test`，偏好及任务与正式版分开保存。数据目录固定为 `~/Library/Application Support/Toccata-Test/`，忽略外部的 `TOCCATA_DATA_DIR`。

首次打开会写入示例任务和模拟键盘活动，重新打开会保留编辑结果。测试版不启动键盘采集服务，不请求输入监控权限。验证菜单栏交互时，可连续切换“活动”中的“键盘”和“应用”，再快速点击带 `Test` 的图标，检查展开与收起是否连贯。

### 在现有源码中重新构建

```bash
./scripts/build-app.sh
open dist/Toccata.app
```

构建脚本会同步资源，编译 Rust 服务与 Swift 工作台，将服务嵌入 `Toccata.app`，最后完成代码签名。默认使用 ad-hoc 签名，无需钥匙串中的签名身份；已有签名身份时可通过 `TOCCATA_SIGN_IDENTITY` 显式指定。更换签名身份后，macOS 可能要求重新授予输入监控权限。

App 会在配置的 socket 不可连接时启动内嵌服务，已有可用服务则直接复用。关闭工作台窗口后，应用继续在菜单栏运行；选择“退出 Toccata”会保存任务修改，并等待由 App 启动的服务保存数据后退出。独立启动的服务由原启动方式管理。

### 分别运行服务与工作台

适合频繁修改代码或使用独立数据目录。以下两个终端都从仓库根目录开始，使用相同的 `TOCCATA_DATA_DIR`：

```bash
# 终端一：构建并运行采集服务
source scripts/macos-toolchain.sh
export TOCCATA_DATA_DIR="$HOME/Library/Application Support/Toccata-Dev"
cargo build --release --locked
./target/release/toccata-core
```

```bash
# 终端二：同步资源，构建并运行工作台
source scripts/macos-toolchain.sh
export TOCCATA_DATA_DIR="$HOME/Library/Application Support/Toccata-Dev"
./scripts/sync-assets.sh
swift build --package-path apps/toccata-studio --sdk "$SDKROOT" --build-system "$TOCCATA_SWIFT_BUILD_SYSTEM" -c release
"$(swift build --package-path apps/toccata-studio --sdk "$SDKROOT" --build-system "$TOCCATA_SWIFT_BUILD_SYSTEM" -c release --show-bin-path)/toccata-studio"
```

SwiftPM 可执行文件没有内嵌服务，需要另行启动采集进程。只开发任务功能时，可以仅运行工作台。`TOCCATA_DATA_DIR` 隔离任务库、键盘数据及服务配置；语言、外观等 `UserDefaults` 偏好不随它迁移。已运行的进程需要重启才能切换数据目录。

### 输入监控与登录启动

首次使用键盘采集，需要在“系统设置 → 隐私与安全性 → 输入监控”中允许对应的应用或开发启动程序。部分 macOS 版本不会主动弹出授权窗口，服务会在等待授权时定期重试。调试时可结合采集状态和日志判断原因；socket 连通不等于采集已经启用。

“登录时启动”默认关闭，由用户在应用设置中开启。登录自动启动时不主动打开工作台或请求输入监控权限，Dock 图标遵循用户配置。构建和打包不会修改登录项。

应用默认显示 Dock 图标，可在“设置 → 通用配置”中切换“隐藏 Dock 栏图标”，立即生效并保存到本机偏好 `hideDockIcon`。打包保留 `LSUIElement` 作为启动初始状态，菜单栏准备就绪后按偏好切换 `.regular` / `.accessory`，避免已选择隐藏的用户在启动时看到 Dock 图标闪现。关闭工作台不会退出应用；从菜单栏可继续添加和管理任务、重新打开工作台，选择“退出 Toccata”结束应用并保存后台记录。

如果自定义部署需要独立服务随登录运行，可使用 [scripts/com.toccata.core.plist](scripts/com.toccata.core.plist)。先将其中 `ProgramArguments` 改为实际服务可执行文件的绝对路径，再执行：

```bash
mkdir -p "$HOME/Library/LaunchAgents"
cp scripts/com.toccata.core.plist "$HOME/Library/LaunchAgents/"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.toccata.core.plist"
```

使用自定义数据目录时，还需在 plist 的 `EnvironmentVariables` 中配置同一个 `TOCCATA_DATA_DIR`。标准 App 使用内嵌服务，无需安装 LaunchAgent。

### 菜单栏默认页面与活动速览

“通用配置 → 状态栏默认页面”保存到本机偏好 `menuBarDefaultPage`，支持 `tasks`、`calendar`、`activity`；缺失或无效时回退到任务管理。每次打开小窗重新读取当前配置，临时切换标签不会修改默认值；任务输入框仅在任务管理页获取焦点。

活动速览沿用 `ActivityRepository` 和 `StatsRepository` 的统计口径与每日派生缓存。键盘数据合并实时事件并去重，应用排行与工作台一样读取已落盘记录；应用页完整列出所选日期的全部应用，显示各自时长和次数。活跃时段使用与工作台一致的等高 15 分钟色条，悬停显示时段、活跃时长、按键次数与 Fn 时长；键盘按键也有紧凑悬浮提示。键盘页使用固定布局；只有应用列表可滚动，并隐藏滚动条。键盘与应用切换时，选中背景平滑移动，内容淡入淡出；今日与昨日切换时，保留原有内容直到新数据就绪，再同步淡入日期与统计内容。切换后从列表顶部开始，并遵循系统“减少动态效果”设置。小窗可见时每 5 秒在后台刷新，隐藏后取消界面加载，不再发起定时查询；读取失败显示重试入口。

### 喝水提醒

“设置 → 通用配置”或菜单栏右键菜单的“喝水提醒…”可开启本地通知，默认关闭。开启后申请独立的通知授权；登录启动和后台计数不会触发授权弹窗。默认间隔为 8,192 次按键，可选择 4,096、8,192、16,384 或 32,768 次，并发送测试通知。

提醒计数与“键盘与应用”页一致，按本地自然日统计去重后的 key-down，合并实时与已落盘事件，落盘后不会重复计数。后台最多每秒查询一次今日计数，不重建完整活跃时间线。每日进度、开关和间隔写入本机偏好；重启不会重放已处理节点，跨多个节点只发最近一次提醒。开启、重新开启、调整间隔后从下一个节点开始，发送失败可重试。测试通知不消耗正式节点。

通知由 `UserNotifications` 在本机发送，无需远程推送服务；需运行打包后的 `Toccata.app`。通知是否显示横幅、播放声音仍受系统通知设置和专注模式控制。自动化测试使用隔离的偏好、临时键盘库及模拟通知服务，不申请系统权限。

### 生成 README 演示图

```bash
./scripts/render-demo.sh
# 英文 README 使用独立的英文工作台和示例任务
./scripts/render-demo.sh images/en --english
# 设置页：可组合 --english 和 --dark 检查语言与外观
./scripts/render-demo.sh .build/settings-preview --settings --english --dark
# 活动速览的两个状态；用 --menu-preview 可交互检查真实状态栏小窗
./scripts/render-demo.sh .build/menu-preview --menu
# 关于页的新版可用、下载中、准备安装三个状态；使用模拟更新数据
./scripts/render-demo.sh .build/about-preview --about
```

脚本单独编译带 `TOCCATA_DEMO` 标记的演示版本。中英文 README 各用四张 2 倍分辨率的 PNG，分别保存在 `images/` 和 `images/en/`。

- `todo-management.png` 展示工作台中的子任务、Markdown 详情和右侧的菜单栏小窗。
- `keyboard-activity.png` 展示最近 7 天的应用分布、活跃时间线、键盘热力图和最近一年的活跃日历。
- `ai-activity.png` 展示最近 7 天的按键与 Token 双曲线、节奏同步度、模型和工具占比。演示数据包含 DeepSeek Harness 和 Antigravity。
- `activity-share.png` 使用应用内的分享图渲染器导出昨天的活动，按键与 Token 时间线每 15 分钟一柱。

演示版本使用独立的应用标识 `com.toccata.demo`。虚构任务和按当前日期生成的键盘事件写入临时目录，导出后删除。AI 活动页和分享图共用内存中的模拟用量，数据源指向临时目录，忽略真实工具的路径配置。演示版本不启动采集服务，不读取日常任务、键盘记录或 AI 会话，也不申请输入监控或屏幕录制权限。图片由原生视图离屏导出，侧栏使用相同内容的不透明容器。正常构建不包含演示入口及示例数据。可给脚本传入其他输出目录，已有同名图片会被覆盖。

## 数据与配置

默认数据目录为 `~/Library/Application Support/Toccata/`，可由进程环境中的非空 `TOCCATA_DATA_DIR` 覆盖，建议使用绝对路径。

| 文件 | 用途与写入方 |
|---|---|
| `tasks.sqlite` | 任务、子任务、日期、置顶状态、手动顺序和 Markdown 详情，由 Studio 独立读写；历史过程表为兼容保留 |
| `toccata.db` | 原始键盘事件与历史应用会话，后台服务独占写入，Studio 只读 |
| `toccata.statistics-cache.sqlite` | Studio 维护的按天统计缓存，可由原始事件重建 |
| `AIUsage/` | Studio 按工具保存的本机 AI 用量缓存，仅在用户开启对应工具后生成 |
| `toccata.sock` | 后台服务的实时 JSON Lines 订阅接口 |
| `config.json` | 服务配置；Studio 也读取其中的路径及活跃估算参数 |
| `toccata.lock` | 后台服务的单实例锁 |
| `core.log` | App 启动的服务日志，包含启动、权限与写入错误，不记录键名或文本 |
| `studio-preflight.log` | App 启动内嵌服务时记录的输入监控权限预检查结果 |

SQLite 使用 WAL 模式。任务库与键盘库相互独立，统计缓存不会清理或压缩原始记录。缓存随时区、统计策略或源数据库身份变化重建；缓存不可用时回退原始查询。

`config.json` 的字段均可省略，默认值如下：

```json
{
  "activity_window_secs": 5,
  "idle_gap_secs": 60,
  "trailing_grace_secs": 5,
  "flush_interval_secs": 2,
  "flush_batch_size": 500,
  "db_path": null,
  "socket_path": null
}
```

- `activity_window_secs`：Studio 活跃估算的短窗口长度，修改后重启工作台生效。
- `idle_gap_secs`、`trailing_grace_secs`：仅用于兼容保留的 `app_sessions` 会话记录，当前活跃统计从原始事件计算。
- `flush_interval_secs`、`flush_batch_size`：服务按固定周期或达到批量阈值时落盘；持续输入不会推迟周期写入。提交成功后广播 `updated`，写入失败时保留缓冲重试。
- `db_path`、`socket_path`：可分别指定键盘库和 socket 的非空绝对路径；省略或设为 `null` 使用默认值。Studio 跟随这些配置，任务库仍位于数据目录下。

统计缓存跟随键盘数据库的位置，文件名为源数据库去掉扩展名后加 `.statistics-cache.sqlite`。修改服务配置后需重启服务。

### AI 活动

在“时间与活动 → AI 活动”勾选工具并开启统计后，Studio 才会读取对应会话。检测只检查路径是否存在，新发现的工具需手动开启。下面的路径变量从 Studio 进程环境读取，使用绝对路径。

| 工具 | 默认来源 | 路径覆盖 |
|---|---|---|
| Claude Code | `~/.claude/projects/` 下的 JSONL | `CLAUDE_CONFIG_DIR` 指定 `projects/` 的上级目录 |
| Codex | `~/.codex/sessions/` 和 `~/.codex/archived_sessions/` 下的 `rollout-*.jsonl` | `CODEX_HOME` 指定两个目录的上级目录 |
| OpenCode | 优先只读 `~/.local/share/opencode/opencode.db`，数据库不存在时读取同目录下的 `storage/message/` 历史 JSON | `OPENCODE_DB` 指定数据库文件，`XDG_DATA_HOME` 指定 `opencode/` 的上级目录 |
| Kimi Code | `~/.kimi-code/sessions/` 和旧目录 `~/.kimi/sessions/` 下的 `wire.jsonl` | `KIMI_CODE_HOME` 和 `KIMI_SHARE_DIR` 分别指定两个目录的上级目录 |
| ZCode | 只读 `~/.zcode/cli/db/db.sqlite`，用量表与旧助手消息按调用去重 | 固定路径 |
| DeepSeek Harness | `~/.dsh/sessions/` 下的 `session.jsonl` 或 `session.vN.jsonl`，含 `.zstd` 压缩版本 | 依次查找 `DSH_HOME`、DSH NEXT 和 DSH Desktop 自定义目录、`DSH_DESKTOP_NEXT_HOME` |
| Antigravity | `~/.gemini/antigravity/conversations/*.db`，缺少数据库时读取 `brain/<会话 ID>/.system_generated/logs/` 内的用量日志 | 同时检查同级 `antigravity-insiders`、`antigravity-ide`、`antigravity-cli` 和 `antigravity-acp` 目录 |

DeepSeek Harness 会保留格式升级前的文件。每个会话只读版本号最高的一份，同版本取最近写入的文件。SwiftPM 会在构建时引入 [Zstandard](https://github.com/facebook/zstd)，用户无需单独安装解压工具。按同一轮的步骤合并流式用量和最终消息，优先采用响应中记录的实际模型名。

Antigravity 桌面版读取 `steps.metadata` 中的用量，结合 `gen_metadata` 识别模型，按响应 ID 去重。CLI 还会按步骤编号合并日志和数据库的记录。同一会话的完整日志、简版日志和分片只取完整日志，缺少完整日志时使用简版。仅有旧版 `.pb` 的会话无法统计。

会话文件可能含对话正文。Studio 在本机解析，不转发模型请求，也不依赖网关。缓存保存文件状态、用于去重的散列、模型名、时间和计数，不保存正文或密钥。在“通用配置”中关闭某个工具后，Studio 停止读取并清理该工具的缓存，保留原始会话。

Studio 只统计有用量记录的模型调用，并在每个工具内去重。一次提问可能触发多次调用，缺失的历史记录无法补算，结果可能与供应商账单不同。各工具的读取器将输入统一为未缓存输入，输出包含工具报告的推理用量。趋势、峰值、合计、模型占比和工具占比都按未缓存输入、输出、缓存读取、缓存写入四项之和计算，每项只计一次。

工具占比的分母是所选时段内全部工具的总 Token，零用量工具不占位置。切换工具会筛选 AI 趋势、明细和模型占比。全机按键沿用“键盘与应用”页的去重口径，无法据此把按键归属到某次调用。

今日、昨日和自定义单日趋势默认每 5 分钟一格，可选每 15 分钟或每小时。本周和 2 到 7 个自然日默认按小时显示，可选每 3 小时或按天。更长时段按天显示。两项指标共用时间边界，每天从本地零点重新分段。按键次数由去重后的按下事件按 5 分钟汇总，缺少该字段的旧日缓存首次读取时按日重建。AI 用量按去重后的调用时间和模型在内存中汇总到 5 分钟，切换粒度时复用当前快照。

今日、昨日和自定义单日选每 5 分钟，本周和最近 7 天选每小时时，可查看双曲线和节奏同步度。两条线分别显示每格占所选时段按键总数和 Token 总量的比例，Token 跟随工具筛选。两条线共用百分比纵轴，保留原始尖峰。可选的平滑显示仅对同一天内连续非零的相邻格做 1∶2∶1 加权，缺少的邻格权重留给当前格。图例数值、下方明细、同步色带和分数始终取自原始数据。

计分只使用两项数据均可用、已结束的时间格。每格需要在同一天内至少有一个符合条件的相邻格。孤立点仍显示在图上，不参与计分或计算计分所用的总量。按键和 Token 各至少有 3 个非零格，且有至少两段可比较的变化时才给出分数。

- 设 `a`、`b` 为相邻两格的按键和 Token 计数差，分别除以各自在可用完整格内的总量。跨日、缺失和双方都持平的段跳过。
- 反向或只有一项变化时，单段同步度为 0。两项同向且变化明显时，方向占 70%，斜率相似度 `s = 2ab / (a² + b²)` 占 30%。例如同向变化且斜率相差 2 倍时，单段得 94 分。
- 分别取两项非零变化绝对值的第 90 百分位，乘以 0.1，得到各自的阈值 `A` 和 `B`。对同向变化，方向权重为 `w = 0.7 × min(1, |a| / A, |b| / B)`，单段同步度为 `w + (1 − w) × s`。一项变化微弱时，方向权重逐渐降低。
- 时间轴下的色带按单段同步度着色。单段同步度达到 0.6 时标为同步上升或下降，相邻两段都达到阈值且一起转向时，转折点标为同步波峰或波谷。
- 每段按 `max(|a|, |b|)` 加权，权重上限取这些非零幅度的第 90 百分位。设权重为 `q`、单段同步度为 `r`，总分取加权均方根 `100 × √(Σ(q × r²) / Σq)`，四舍五入到整数。反向和单边变化的权重也计入分母。只有每段的 `a = b` 才给满分，其余最高 99 分。该指标只描述时间上的同步程度，无法判断输入内容或工作效率。

模型占比以当前筛选后的总 Token 为分母，跨工具合并完全同名的模型。缺失或无效的模型标识归入“未标明模型”。升级后首次刷新会重新读取已授权的旧缓存对应的源文件，期间仍可查看已缓存的用量。点击色块或图例可切换单个模型名的模糊状态。本机偏好设置只记录选中名称的散列。此操作仅遮挡界面文字，统计缓存仍保留模型名。

## 按键次数与活跃时间计算

统计基于 `key_events` 中的原始键盘事件。`kind = 0` 表示按下（`down`），`kind = 1` 表示松开（`up`）；`ts_ms` 为 Unix epoch 毫秒时间，配对成功的松开事件还保存按住毫秒数 `hold_ms`。按住时长由服务使用单调时钟计算，当前统计不依赖旧的 `app_sessions` 会话表。

### 按键次数

- 每次有效按下计 **1 次**，松开不增加次数。系统因长按产生的 autorepeat 事件在采集层过滤，所以按住一个键连续输出多个字符，仍只计一次按下。
- 字母、数字、空格、修饰键及 Fn 都参与计数，左右修饰键分别记录。从全部松开的状态按一次 `Command + C`，Command 与 C 各计一次，共 **2 次**。按键次数不等于输入字符数。
- F1–F12、Caps Lock 和 Lock 通过 HID 补充采集；HID 可用时抑制普通监听中的重复事件。亮度、媒体等顶部功能归一化到对应 F 键；Caps Lock 开启与关闭各计一次物理点击。Lock 归一化为键码 `127`，按下即生成一对 down/up，不把锁屏时间计作长按。
- Fn 已处于按住状态时，重复 `down` 被忽略，不重复计数，也不重置首次按下时间。
- 次数按 **按下时刻** 归属日期和时间格。键盘概览及应用排行仅计入选定区间内的按下事件，采用左闭右开的时间边界 `[开始时间, 结束时间)`，上限不超过当前时刻。跨午夜长按的次数归按下当天，时长则按实际覆盖区间拆分。

不同视图的去重范围如下，二次开发时需注意这些区别：

| 视图 | 计数与去重方式 |
|---|---|
| 键盘概览、逐键热度、15 分钟时间线 | 合并已落盘事件与当前有效连接中的实时事件，以 `(ts_ms, keycode, kind)` 去重；同一次按下在落盘后不会再计一次 |
| 应用排行 | 只读取已落盘且 `app` 非空的事件，按 `(app, ts_ms, keycode, kind, hold_ms)` 去重，再按应用统计范围内的按下次数 |
| 活跃日历 | 按本地日期统计原始 `kind = 0` 行数，保留历史计数方式，不对数据库中的重复行去重 |

采集层已过滤正常的长按重复输入；如果历史库或导入数据本身包含重复行，活跃日历与键盘概览的次数可能不同。实时键帽动画和 `+1` 气泡只负责展示，不额外写入事件或增加次数。

### 活跃时长

活跃时长采用**短窗口与实际按住区间求并集**的方式，默认短窗口为 **5 秒**，可通过 `config.json` 中的 `activity_window_secs` 调整。

1. 每个有效按下在时刻 `t` 生成区间 `[t, t + 5 秒)`。
2. 配对的松开事件在时刻 `u` 提供实际按住区间 `[u - hold_ms, u)`。松开本身不再追加一个 5 秒窗口；没有配对时长的孤立松开事件不贡献时长。
3. 合并所有重叠或首尾相接的区间。多个键同时按住、组合键及连续输入的重叠时间只计算一次，未被任何区间覆盖的停顿不计入。
4. 将区间裁剪到所选日期范围和当前时刻，再汇总到自然日与 15 分钟时间格。刚按下 2 秒时最多先计 2 秒，不提前计入未来的 3 秒。

因此，短按一次在窗口结束后计入 5 秒；长按 12 秒计入 12 秒，松开后不会变成 17 秒。

以下例子均使用默认 5 秒窗口，在全部按键松开且短窗口结束后查看，所选范围覆盖完整活动：

| 输入情况 | 按键次数 | 活跃时长 |
|---|---|---|
| 短按一次 | 1 次 | 5 秒 |
| 第 0 秒、第 3 秒各短按一次 | 2 次 | 8 秒，两个窗口合并为 `[0, 8)` |
| 第 0 秒、第 40 秒各短按一次 | 2 次 | 10 秒，中间 35 秒停顿不计入 |
| 第 0～20 秒每秒短按一次，包含首尾 | 21 次 | 25 秒，窗口连续覆盖 `[0, 25)` |
| 持续按住一个普通键 12 秒 | 1 次 | 12 秒，系统重复输入不增加次数 |
| 同时按住两个键 12 秒后同时松开 | 2 次 | 12 秒，重叠时长只计算一次 |
| 只按住 Fn 2 秒后松开 | 1 次 | 5 秒；单独显示的 Fn 按住时长为 2 秒 |

“键盘与应用”页的概览、应用占比、活跃时间线和键盘热力图共用时段。时间线可单独选择时段，页面顶部切换时段后恢复跟随。活跃日历位于应用占比与时间线之间，默认展开，可手动收起。日历支持最近一年和指定年份，选中某日可查看当天的全部统计，再返回原时段。AI 活动独立选择时段。

日期按本机日历和时区计算。“本周”从周一零点开始，“近 7 天”和“近 30 天”分别包含今天及之前的 6 天和 29 天。“键盘与应用”、活跃时间线、AI 活动和任务回顾的自定义时段最多为 14 个自然日，包含首尾日期。选择首日后，可向前或向后选择另一个日期，超出范围的日期置灰。

AI 活动的“本月”从当月 1 日开始。“最近一月”从上个月同一日期的次日开始，若上月没有对应日期，则从本月 1 日开始。两者均包含今天，独立于自定义时段的 14 天上限。例如在 1 月 1 日，“本月”只包含当天，“最近一月”包含上一年 12 月 2 日至当天。

跨日区间按实际覆盖时间分配。例如 23:59:58 短按一次，5 秒窗口会给前一天分配 2 秒、后一天分配 3 秒，按键次数只记在前一天。夏令时切换按实际经过时长处理，不假定每天固定为 24 小时。

### Fn 按住时长

Fn（键码 `63`）的实际按住区间单独合并、裁剪和汇总，**不添加 5 秒窗口**。Fn 同时参与总按键次数和全局活跃时长，因此不能把 Fn 时长再加到全局活跃时长上。

界面用 Fn 累计按住时长估算语音输出时间，其中也可能包含 Fn 快捷键操作；Toccata 不检测麦克风录音。全局活跃时长也是基于键盘事件的估算，阅读、看视频和仅使用鼠标的时间可能没有覆盖。

### 实时、历史与应用统计

- **实时长按**：当前连接中实际观察到的按下，可在尚未松开时持续累计到当前时刻。断开连接后停止使用该连接的实时事件；历史库里没有配对松开记录的孤立按下只保留短窗口，不无限累加。
- **跨范围读取**：查询会考虑范围开始前一个窗口内的按下，以及范围结束后、当前时刻以前补到的松开事件，恢复跨边界的按住区间，再裁剪到选定范围。不能只读取范围内的行后直接累加 `hold_ms`。
- **应用排行**：使用同样的短窗口与按住区间规则，按事件记录的 `app` 分别求并集。尚未松开的长按在配对落盘后补全；不同应用的窗口可能重叠，各应用时长之和可能超过全局活跃时长。
- **应用活跃度**按所选时段内全部应用的活跃时长之和计算占比。超过 6 个应用时，工作台展示前 5 个，其余合并为“其他”。点开“其他”可查看各应用的时长、按键次数和占全部应用的比例。菜单栏小窗仍显示完整列表。
- **缓存与分享**使用相同的键盘统计规则。新增跨日松开事件会使相关日期的缓存重新计算，当天及受实时事件影响的日期继续现算。分享图中的键盘和应用数据来自同一份已提交的数据库快照，不包含尚未落盘的实时事件。
- **分享图**按页面顶部的时段生成。按键和 Token 共用时间轴，单日每 15 分钟汇总一次，多日按本地日汇总，两行按各自峰值显示。AI 数据只取已授权且完成过同步的本机汇总，分享时不扫描日志。应用按时长排序，超过四个时保留前三个，其余合并为“其他”。时长占比的分母是各应用时长之和，按键占比的分母是有应用归属的按键总数。

计算实现见 [ActivityModels.swift](apps/toccata-studio/Sources/ActivityModels.swift)、[StatsRepository.swift](apps/toccata-studio/Sources/StatsRepository.swift) 与 [DailyStatisticsCache.swift](apps/toccata-studio/Sources/DailyStatisticsCache.swift)；协议与数据库字段见 [shared/protocol.md](shared/protocol.md)。现有边界用例位于 `ActivityTests.swift`、`StatsRepositoryTests.swift` 和 `DailyStatisticsCacheTests.swift`。

## 二次开发入口

### 按功能定位代码

下表中的 Swift 文件均位于 `apps/toccata-studio/Sources/`，Rust 文件均位于 `core/toccata-core/src/`。

| 想修改的功能 | 主要入口 |
|---|---|
| 任务字段、存储和完成规则 | `TaskModels.swift`、`TaskStore.swift` |
| 工作台任务列表与详情 | `TasksView.swift`、`WorkspaceTaskRow.swift`、`TaskDetailView.swift` |
| 子任务顺序和拖拽 | `SubtaskOrder.swift`、`SubtaskReorder.swift` |
| 菜单栏任务面板与编辑浮窗 | `TaskMenuController.swift`、`MenuTaskPresentation.swift`、`QuickCaptureView.swift`、`FloatingTaskEditor.swift` |
| 任务日期、日历与回顾 | `TaskCalendarModel.swift`、`TaskCalendarView.swift`、`TaskReviewRange.swift`、`TaskReviewSnapshot.swift` |
| Markdown 详情编辑 | `TaskMarkdown.swift`、`MarkdownTextEditor.swift` |
| 活跃统计、排行与缓存 | `ActivityModels.swift`、`ActivityRepository.swift`、`StatsRepository.swift`、`DailyStatisticsCache.swift` |
| 键盘与应用、活跃时间线与日历 | `ActivityView.swift`、`AppUsageDistributionView.swift`、`ActivityTimelineView.swift`、`CalendarHeatmapView.swift` |
| AI 活动授权、本机用量读取与缓存 | `AIConsentView.swift`、`AIActivityStore.swift`、`AIUsageIndex.swift`、`AIMessageReader.swift`、`AICodexReader.swift`、`AIOpenCodeReader.swift`、`AIKimiReader.swift`、`AIZCodeReader.swift`、`AIHarnessFiles.swift`、`AIDeepSeekReader.swift`、`AIZstdReader.swift`、`AIAntigravityReader.swift` |
| AI 活动趋势、总 Token、模型与工具占比 | `AIUsage.swift`、`AIActivitySeries.swift`、`AIActivityView.swift`、`AIComparisonView.swift`、`AITrendPlot.swift`、`AIModelDistributionView.swift`、`AIToolDistributionView.swift` |
| 节奏同步度和双曲线 | `AIRhythm.swift`、`AIRhythmBadge.swift`、`AIRhythmPlot.swift` |
| 键盘热力图与实时反馈 | `KeyboardLayout.swift`、`KeyboardHeatmapView.swift`、`LiveKeyboardHeatmapView.swift`、`LiveKeyboardFeedback.swift` |
| 分享图片 | `ActivityShareSnapshot.swift`、`ActivityShareCard.swift`、`ActivityShareApplications.swift`、`ActivitySharePopover.swift` |
| 语言、外观与动画 | `LanguageSettings.swift`、`AppearanceSettings.swift`、`WorkspaceMotion.swift` |
| 应用生命周期、服务启动与登录项 | `ToccataStudioApp.swift`、`ApplicationLifecycle.swift`、`CoreProcessController.swift`、`LoginItemController.swift` |
| 关于页、版本与应用内更新 | `AboutView.swift`、`AppVersion.swift`、`UpdateChecker.swift`、`AppUpdateController.swift`、`UpdatePackagePreparer.swift`、`Resources/install-update.sh` |
| 键盘事件、特殊键与按住配对 | `tap.rs`、`hid.rs`、`special_keys.rs`、`tracker.rs` |
| 服务配置、数据库与 IPC | `config.rs`、`store.rs`、`ipc.rs`、`main.rs` |

### 修改任务与统计逻辑

新增任务字段时，同步调整模型、数据库迁移、编辑界面及相关测试，并更新 [数据契约](shared/protocol.md)。现有任务库需要兼容升级；存储事务成功后才发布界面状态。当前任务语义包括：

- 新任务默认不设置计划日期；创建、计划和完成时间分别保存。完成回顾按 `completed_at` 筛选，并同时保留当前未完成任务。
- 完成父任务会完成尚未完成的后代，已完成后代保留原完成时间。恢复子任务或给已完成父任务新增未完成子任务，会恢复已完成的祖先。
- 删除父任务会级联删除子任务。主任务可整组拖拽或置顶，子任务跟随；子任务内部排序限定在同一父任务、同一完成状态内。拖拽保留筛选隐藏项的相对顺序，主任务还按置顶状态分组。
- 工作台与菜单栏共用排序设置，支持手动、创建时间、名称和计划时间排序；未设置计划日期的任务排在后面。置顶与取消置顶的位置变化使用过渡动画，并遵循系统“减少动态效果”设置。
- 任务时间字段使用 Unix epoch **秒**，键盘事件使用 Unix epoch **毫秒**。

修改统计规则时，参照上文“按键次数与活跃时间计算”，同步检查历史查询、实时事件、应用排行、按天缓存与分享快照，并补充相应边界用例。

### 修改键盘布局、品牌与界面文案

- 键盘布局源文件为 [shared/layout/magic-keyboard-ansi.json](shared/layout/magic-keyboard-ansi.json)。修改后运行 `./scripts/sync-assets.sh` 并重新构建；应用从资源包读取布局，没有数据目录中的运行时覆盖机制。字段定义见 [shared/README.md](shared/README.md)。
- 品牌图像由 `swift scripts/generate-branding.swift` 生成，输出到 `shared/branding/` 及 Studio 的 `AppIcon.icns`。修改图标后重新打包 App。
- 界面文案通过 `L10n.tr` 与 [English.json](apps/toccata-studio/Resources/Localization/English.json) 配对维护。新增文案需补充英文翻译，验证占位符、英文排版和即时切换；任务标题、详情等用户内容保持原文，持久化枚举值不随语言变化。
- 系统权限说明等 App 资源位于 [shared/macos-localization/](shared/macos-localization/)。日期展示跟随所选语言，数据库日期键和统计边界保持一致；界面动画需遵循系统“减少动态效果”设置。

### 维护自己的发行版

Fork 后如需独立分发，应检查以下位置：

- `UpdateChecker.swift` 中的 `ToccataReleaseSource.repository`：更新源、仓库链接及发布页面地址由此生成，按自己的仓库修改。启动时静默检查一次新版本（发现新版时主页侧栏显示橙色光点），用户也可在关于页手动检查、下载新版，并选择“安装并重启”；不做后台定时检查，也不上传任务或键盘记录。
- `scripts/build-app.sh` 中的 App 名称、Bundle ID 和签名要求，以及 `AppVersion.swift`、`UpdatePackagePreparer.swift`、`Resources/install-update.sh` 对应用身份的判断：改名或更换身份时保持一致。
- `AppPaths.swift` 与 Rust `config.rs`：独立发行版如需默认使用自己的数据目录，应同步修改两端；开发调试可先使用 `TOCCATA_DATA_DIR`。
- 品牌资源、系统本地化资源、`scripts/package-dmg.sh`、`scripts/create-github-release.sh` 与发布工作流中的产物命名；使用独立 LaunchAgent 时也需检查其标签与路径。

应用内更新沿用 GitHub Releases 的 `Toccata-<version>-<arch>.dmg`，优先当前架构，兼容 universal 包。附件必须有 GitHub API 提供的 SHA-256 `digest`；缺失校验值、架构不匹配或没有安装包时保留发布页入口。下载仅允许 GitHub 的 HTTPS 地址，校验大小、SHA-256、应用身份、版本、最低系统版本、两个可执行文件的架构及代码签名；原应用具有 Team ID 时，新包必须属于同一团队。目前发行版采用 ad-hoc 签名，来源信任依赖 GitHub HTTPS 与其 API 摘要，并非独立的发行者签名验证。

更新先在应用同目录准备副本，确认任务保存和采集服务退出后，由独立脚本等待旧进程退出、替换应用并重新启动。替换或启动命令失败时尝试回退；新应用实际启动后才删除旧副本。若新应用在启动早期崩溃，旧副本会保留在同目录的 `.Toccata-backup-<UUID>.app`，不会自动判断崩溃并回退。任务与活动数据目录不参与替换。只读 DMG、App Translocation 或无写权限的位置需先手动安装到可写目录。

## 验证与调试

```bash
# 打包与构建信息脚本测试
python3 scripts/tests/test_release.py
python3 scripts/tests/test_build_info.py
python3 scripts/tests/test_macos_toolchain.py
python3 scripts/tests/test_update_installer.py

# Rust 测试；依赖已缓存时可额外添加 --offline
source scripts/macos-toolchain.sh
cargo test --locked

# Swift 测试
./scripts/sync-assets.sh
swift test --package-path apps/toccata-studio --sdk "$SDKROOT" --build-system "$TOCCATA_SWIFT_BUILD_SYSTEM"

# 改动格式检查
git diff --check
```

`MarkdownWebEditorTests` 需要本机可交互桌面的 WebKit 环境。发布工作流在同一条 Swift 测试命令中追加 `--skip MarkdownWebEditorTests`。修改 Markdown 编辑器时仍需在本机补齐这部分验证。

`test_update_installer.py` 在隔离目录验证退出等待、替换、回退及并发替换保护，模拟签名和启动命令，不启动正式应用。真实下载与校验可选用 `UpdateDownloadSmokeTests`：先将构建好的 App 复制到 `.build/updater-smoke/Toccata.app`，只将该副本版本改为 `0.0.0` 并重新 ad-hoc 签名，再用 `TOCCATA_UPDATE_SMOKE_APP="$PWD/.build/updater-smoke/Toccata.app" swift test --package-path apps/toccata-studio --sdk "$SDKROOT" --build-system "$TOCCATA_SWIFT_BUILD_SYSTEM" --filter UpdateDownloadSmokeTests` 运行。此测试下载并准备最新版，但不会安装或启动；平时跳过。遇到 API 限流时，可用 `TOCCATA_UPDATE_SMOKE_RELEASE_JSON` 指向先前保存的 GitHub Release JSON，仅复用发布元数据，仍真实下载安装包。

界面改动还应在实际 App 中检查相关交互、浅色与深色外观、中英文排版和减少动态效果。存储改动应覆盖已有数据库迁移；采集改动应检查权限缺失、断开重连、长按与特殊键。自动化测试无法替代实际键盘设备和窗口交互验证。

采集异常时先查看界面采集状态、数据目录中的 `core.log` 和 `studio-preflight.log`；独立启动的服务将日志输出到终端。关于页可复制版本、构建号和源码提交信息，便于定位运行中的构建。

## 打包与发布

### 版本与构建信息

应用版本和构建号以 [shared/app-version.json](shared/app-version.json) 为准。`scripts/sync-assets.sh` 将它复制到 SwiftPM 资源目录，打包脚本写入 App 的 `Info.plist`；界面和 DMG 文件名读取同一版本。

升级版本时：

1. 更新 `shared/app-version.json` 中的版本和构建号。
2. 同步修改 `core/toccata-core/Cargo.toml` 的包版本并更新 `Cargo.lock`，Rust 包版本与应用版本不一致时构建会停止。
3. 运行 `./scripts/sync-assets.sh`，提交同步后的版本资源。
4. 添加 `docs/releases/v<version>.md`，更新受影响的文档并完成验证。

构建号独立递增，不参与公开版本比较。资源同步时还会调用 `scripts/write-build-info.sh`，生成包含源码提交和工作区修改状态的 `Resources/build-info.json`；该文件已被 Git 忽略，无需手动维护或提交。

### 生成 DMG

```bash
# 构建 App 并生成压缩只读磁盘映像
./scripts/package-dmg.sh

# 复用已构建的 dist/Toccata.app，验证后打包
./scripts/package-dmg.sh --skip-build
```

产物为 `dist/Toccata-<version>-<arch>.dmg` 及同名 `.sha256` 文件。版本取自 App 的 `CFBundleShortVersionString`，架构由工作台与内嵌服务的实际二进制判定，可为 `arm64`、`x86_64` 或 `universal`。

`scripts/macos-toolchain.sh` 将本地和发布构建固定在 macOS SDK **27.3**。在当前工具链上，SwiftBuild 会将最低运行版本 13.0 写入二进制的 SDK 字段，因此脚本显式使用 SwiftPM 的 `native` 构建系统。脚本会校验当前工具链以及两个二进制记录的实际 SDK，`--skip-build` 也会拒绝使用 SDK 不匹配的缓存 App。打包时还会验证签名与架构一致性，使用 `hdiutil` 生成 UDZO 映像并验证 SHA-256。同版本、同架构的旧产物在新包验证成功后替换。

DMG 打开后是引导式安装窗口：背景图讲解“拖进应用程序”和首次打开被拦截时的三步放行流程，App 与“应用程序”快捷方式摆在预留位置；安装说明以隐藏文件附带。窗口坐标、图标大小与 bounds 来自 `scripts/dmg-assets/DS_Store` 模板；背景源文件为 `background.html`，改设计后跑 `render-background.sh` 重新生成（需 Chrome）。背景别名与卷绑定，因此打包时先建读写映像、由 Finder 在该卷上设置背景（会短暂打开一个 Finder 窗口，需自动化权限），再转换为 UDZO。脚本只生成文件，不安装或启动 App，也不修改登录项或系统权限。

默认 ad-hoc 包用于开发与验证，打包脚本不执行 Apple 公证。`TOCCATA_SIGN_IDENTITY` 仅用于选择签名身份；正式分发还需自行配置 Developer ID、Hardened Runtime、公证与票据装订。

### 手动发布到 GitHub Releases

[Release Toccata](.github/workflows/release.yml) 工作流仅支持手动触发，推送提交或标签不会自动发布。工作流文件进入默认分支后，在 GitHub 的 **Actions → Release Toccata → Run workflow** 中操作：

1. 选择 `main`，填写与版本文件一致的标签，例如版本为 `0.1.0` 时填写 `v0.1.0`。其他分支不执行发布构建。
2. 默认 `draft` 模式运行测试、构建并验证 DMG，然后创建带安装包和 SHA-256 文件的 Release 草稿；审核后可直接在 GitHub 发布。
3. `publish` 模式先创建草稿并上传附件，全部成功后发布正式版本并标记为 Latest。

工作流使用 GitHub 的 [`xcode-27` ARM64 镜像](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)，固定选择 **Xcode 27.3 / macOS SDK 27.3** 构建 Apple Silicon 安装包，按触发时的确切提交构建，说明来自 `docs/releases/<tag>.md`。构建任务仅有读取权限；发布任务单独使用仓库的 `GITHUB_TOKEN` 写入 Releases，应用内无需令牌。

已有同名 Release 或标签时工作流会停止，不覆盖附件或移动标签。上传失败可能留下草稿，应先检查现有状态再决定重试。正常草稿审核后直接发布，无需以相同标签重跑。工作流沿用 ad-hoc 签名，不包含 Apple 公证；本地打包不会创建标签、发布 Release 或修改仓库可见性。

## 许可证

二次开发与分发请遵循仓库的 [LICENSE](LICENSE)。
