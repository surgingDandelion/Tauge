# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.20] — 2026-12-30

### 命令行与 MCP

- 已知机器名、主机地址、IP 或 UUID 时，可以直接运行 `tauge exec web-01 --json -- 'uptime; df -h'`，或调用 `tauge_exec`。新增 `find` 和 `info`，支持按名称、地址、分组、标签和备注查找机器。
- 目标不存在或有歧义时返回候选机器，不再默认连接第一台。可以使用 UUID 指定目标。
- 支持 `--stdin` 传入多行脚本，使用 `--timeout` 和 `--max-bytes` 控制超时与返回量。新增 `tauge doctor --json` 查看本地目录和 MCP 开关状态。
- 执行结果区分标准输出、标准错误、退出码、超时和截断。MCP 同时返回结构化结果和 JSON 文本，工具说明内置调用示例。
- 修复部分 Swift 构建工具无法编译多文件 CLI 入口的问题。

### 脚本兼容性

- 旧的 `--machine` 写法保留原有 JSON 字段，默认不限输出长度。新写法和 MCP 默认保留头尾共 32 KiB。MCP 客户端请读取 `stdout` 和 `stderr`。
- 远程命令失败时 CLI 会返回非零状态，仍可读取 JSON。超时返回 124，远程命令可能仍在运行，请先核实再重试。
- `--` 后的单个字符串按 Shell 脚本执行，多个参数按字面值传递。包含管道或重定向时，请将整条命令放在同一对引号中。

## [1.2.18] — 2026-12-18

### 修复

- 传输速度改为按实际已完成的字节在最近 1 秒窗口内计算，上传不再把尚未确认的窗口数据计入速度；多文件传输保持连续，不会每个文件重新从 0 KB/s 开始，测速前显示“—”。剩余时间向上取整，未完成时不再显示“剩余 0s”。

## [1.2.17] — 2026-12-18

### 修复

- 终端标签显示 SFTP 面板时默认打开终端当前所在目录，而不是直接回到登录家目录；已打开的 SFTP 通道在再次显示时也会切回终端当前目录。

## [1.2.16] — 2026-12-18

### 改进

- 文件面板排版加固（预防性）：行号栏改为固定宽度、只在自身范围内绘制的自绘边栏，不再使用 `NSRulerView`（它的内部内容视图与整篇文档等高）；文本容器宽度只跟随文本视图本身，不再读取滚动视图可能为 0 或过期的尺寸；文件视图被限制在面板给它的区域内，面板整体裁剪，切换或关闭时显式拆卸；打开面板时不再对终端做布局动画（终端不会在面板出现的瞬间被反复改尺寸）。这批改动针对的是“打开 `.service` 文件后白屏、行号盖住标题”的反馈；该现象在本地未能复现，改动属于预防性加固。
- 终端宿主在 SwiftUI 拆卸后又被更新时会恢复可用（预防性）。
- 自检新增文件视图排版（滚动视图恰好填满面板、行号栏不越界、文本容器跟随文本视图、滚动会刷新行号、拆卸后不残留）和不换行模式的用例。

### 修复

- 语法高亮按标量拆分段落（LF / CRLF / CR）：此前 CRLF 文件整篇被当作一行，第一个 `#` 注释会染掉后文，扫描退化为平方复杂度，长行或大文件可能卡住界面。新增 CRLF / CR 和线性扫描的用例。

## [1.2.15] — 2026-12-17

### 新增

- 命令生命周期：远程 bash / zsh 会话现在上报命令起止与退出码（OSC 133），标签和工作区窗格会显示运行中、成功或失败状态。
- 长命令通知：命令在后台运行超过阈值（默认 10 秒）完成时发送系统通知，失败命令单独提示；远端脚本也可以用 OSC 9 / OSC 777 主动通知。开关和阈值在「设置 → 通用 → 会话」。
- 粘性命令条：向上滚动查看历史输出时，终端顶部固定当前命令，点击跳到命令开头，并可一键回到底部。
- 「终端」菜单：复制上一条命令、上一条输出，或两者；也可以把上一条命令（或终端选区）直接存成快捷命令。
- 会话切换（`⌘P`）：列出所有打开的标签和工作区窗格（包括尚未激活的工作区窗格），显示连接状态、当前目录、正在运行的命令、上次退出码和该主机的活动传输数，支持搜索与键盘切换。
- 快捷命令参数：在命令里写 `{{参数名}}` 会在粘贴前提示填写，支持默认值和枚举选项；没填完的参数不会粘贴。
- 退出确认：关闭窗口或退出前，会汇总正在运行的命令、进行中的传输和未保存的工作区；取消后窗口保持不变。
- `tauge://` 深链：`tauge://connect?host=<名称>`、`tauge://sftp?host=<名称>`、`tauge://workspace?name=<名称>`、`tauge://workspace?template=<路径>`（导入工作区模板）、`tauge://quick-command?name=<名称>`（有可用终端且无参数时直接粘贴，不带回车；否则打开面板）。深链只做连接、打开、粘贴和定位，不会自动执行命令。
- 工作区模板：把当前工作区导出为不含凭据的 JSON 模板，或从模板导入为新工作区；找不到的主机会在导入前列出并跳过。
- 界面：单个标签的终端放进圆角卡片并留出窗口边距；工作区里没有焦点的窗格变暗；可选鼠标悬停聚焦窗格。开关在「设置 → 外观 → 会话与命令块」。
- 命令分隔线（默认关闭）：在每条命令之间画细线，失败的命令块加红色边条和淡红底，依赖远程 shell 的命令标记。
- 竖向会话栏（默认关闭，`⌥⌘S`）：在左侧常驻列出所有标签和窗格，显示连接状态、目录、运行中命令和传输数；点一行只连接那一格。
- 文件树：左侧会话栏新增「文件」页签，按需加载当前会话的远端目录，默认跟随终端上报的目录（可在文件树顶部锁定）。带扩展名图标、Git 分支和文件状态角标、「只看变更」过滤。
- 文件面板：点文件后在右侧与终端并排打开（可拖宽，窄窗口改为覆盖层）。多文件标签、共享缓冲；文本带行号和语法高亮，Markdown 渲染预览，图片直接预览，二进制和超大文件显示信息卡。
- 文件编辑：应用内编辑器支持查找替换、撤销重做和 `⌘S` 保存；保存前检查远端文件是否被外部修改，可选覆盖、另存或放弃；关闭有改动的标签前确认。
- 只读 Diff：已变更的文件可在面板里查看与 HEAD 的差异，未跟踪文件按新增内容展示。Git 信息通过会话现有的 SSH 通道执行只读命令获取，不做任何写操作。
- 文件树右键菜单：打开预览/编辑/Diff、复制路径和相对路径、在终端中 cd（只粘贴，不回车）、下载到本地、新建文件和文件夹、重命名、删除。
- 设置新增「文件树与编辑器」：跟随终端目录、显示 Git 状态、打开即编辑、自动换行、字号、缩进宽度。
- 标题栏更新入口：后台每 30 分钟自动检查一次 GitHub 发布（启动时如已到期也会检查），只有发现新版本时才在搜索按钮右侧显示一个向上的更新箭头，平时完全隐藏。点击箭头直接开始下载并安装更新（同时打开进度窗口）。自动检查发现新版本后不再自动弹出更新窗口。

### 改进

- shell 集成在原有目录上报（OSC 7）之外补齐命令标记；bash 3.2 及以上可用，已自行设置 DEBUG trap 的 bash 会话保持原样、不接管。
- shell 集成不再随「恢复上次目录」开关关闭：关掉目录恢复后，命令状态、通知和粘性命令条仍然可用。
- 关闭主窗口前先做退出确认，取消后窗口保持不变；系统发起的关闭若被取消，会尝试把窗口唤回。
- 复制上一条输出时最多取最近 5000 行，避免超大输出在提示符处卡住界面。
- 侧边栏快捷键统一为 `⌘B`：起始页切换连接库，标签页和工作区切换会话/文件栏。原来的 `⌃⌘S`（只在起始页有效）和 `⌥⌘S` 取消；`⌘B` 在按键监视器里处理，不受键盘焦点影响。
- 精简快捷键：起始页只保留 `⌘0`（去掉重复的 `⇧⌘H`）；命令广播和复制主机不再占用快捷键，保留菜单和工作区工具条入口。
- 文件窗口按标签页和工作区隔离：侧栏（会话/文件）和文件面板各有一份，打开的文件、面板宽度、侧栏开关和页签只属于打开它的那个标签页或工作区，切换标签页不会带过去，也不会互相影响。切到别的标签页时会释放它的 SFTP 通道，切回来自动重连并保留目录和展开状态。
- 快捷命令表新增 `parameters` 列，旧数据库自动迁移。
- 会话切换改为只连接点中的那一格，不再把整个工作区都拨一遍。
- 原来的模态文本编辑器弹窗已移除；SFTP 面板里的「编辑」按钮改为打开右侧文件面板。
- 自检套件新增命令生命周期、深链、快捷命令参数、退出摘要和工作区模板的用例；系统 SSH 的真实终端用例同时校验 OSC 133 标记和失败命令的退出码。新增 `Tauge --verify-command-features` 进程内自检。

### 修复

- 修复切换标签页或工作区后终端空白（且可能越切越多、来回切换时好时坏）：SwiftUI 在切换时会瞬间创建两套终端视图宿主，后创建的宿主把终端视图从前一套抢走后又被销毁，终端便脱离了窗口。现在终端由 `TerminalBridge` 统一登记宿主，只在已进入窗口的宿主中挂载，宿主销毁时自动迁移到存活宿主；工作区行本身不再随标签页切换整体重建，切换工作区后也会把键盘焦点交还给终端。
- 修复切换标签页时文件栏和文件面板随整行重建导致的闪烁与状态重置；现在它们按所属标签页/工作区独立刷新，终端区域保持稳定。
- bash 会话里如果用户已有 `PROMPT_COMMAND`，Tauge 之前拿到的是上一条钩子的退出码；现在上报函数排在最前，并把原始退出码原样传给后面的钩子。
- 修复拖动分隔条时页面抖动：文件面板的宽度手柄改用和分屏相同的 AppKit 手柄（按窗口坐标测量）。原来的手势在面板自己的坐标系里测量，面板一动就把位移反馈进下一次测量，位移被放大后来回振荡。
- 修复上下分屏拖动方向相反：工作区上下窗格、终端与 SFTP 分栏的竖向位移现在按屏幕方向计算，向下拖动会放大上方的窗格。
- 自检新增分隔条方向和文件面板宽度的用例。

## [1.2.14] — 2026-12-03

### 改进

- 快捷命令改为双击 `Control` 唤出，保留 `⇧⌘K` 作为备用入口。只有两次干净、独立的 Control 轻按才会触发；`Ctrl+C`、`Ctrl+方向键` 等组合键和中间夹杂其它按键的操作都不会误触。

## [1.2.13] — 2026-12-03

### 新增

- 快捷命令：把常用的部署、排障和日志命令存成模板，按 `⇧⌘K` 搜索并直接粘贴到当前终端，不会自动回车执行。支持多行内容、标签和备注，可在「设置 → 快捷命令」新建、编辑和删除；命令保存在本地目录库中，使用次数会作为搜索结果排序的次要依据。

### 改进

- 快捷命令面板改为可随内容收缩的命令台样式：显示当前粘贴目标、命令预览行号、使用次数和复制反馈，支持 `↑↓` 选择、`↩` 粘贴、`⌘E` 编辑、`⌘N` 新建；状态栏也加入了快捷命令入口。
- 设置页的快捷命令改为卡片式命令库，支持点击卡片编辑、悬浮操作、标签预览、未保存提示和放弃修改确认。
- 快捷命令相关图标统一为居中的 `>_` 终端提示符，并修正通用图标右上角对齐的问题。

## [1.2.12] — 2026-11-25

### 修复

- 普通标签和工作区窗格分别记住自己的终端与 SFTP 目录，同一台主机开多个标签或窗格时互不覆盖。
- 普通标签的目录变化不再影响工作区恢复；重新打开工作区时按窗格恢复各自的位置，旧版看板数据仍可正常读取。
- 主机级 SFTP 目录历史只用于「历史目录」列表，不再决定自动打开哪个目录。

### 改进

- 设置页「恢复上次目录」的说明改为按标签和窗格分别记忆，更贴近实际行为。

## [1.2.11] — 2026-11-24

### 改进

- 终端和 SFTP 按主机分别记住上次的目录。重新打开应用或工作区时可以恢复该位置，可在「设置 → 通用 → 会话」关闭。
- Bash 和 Zsh 的新会话自动上报工作目录。Tauge 使用保存的目录路径启动会话，无需逐台配置 OSC 7。Bash 以交互式非登录模式加载原有登录启动文件。
- 更新分组设置界面，包括分组信息、代理与跳板和可继承的默认值。主机卡片和顶部标签采用静态悬停反馈。

### 修复

- SFTP 可删除非空文件夹，包括嵌套目录和隐藏文件。删除符号链接时会保留目标。
- SFTP 前进和后退会更新上次打开的位置。重开工作区时会恢复文件面板的显示状态。

## [1.2.10] — 2026-11-24

### 修复

- 快速打开在输入或修改关键词后，上下键会同步更新选中高亮和回车提示，输入框继续接收键盘输入。
- 从 SFTP 本地面板拖拽已选中的文件或文件夹时，整组项目都会加入远端上传队列。
- SFTP 上传和跨服务器复制按实际同名冲突询问处理方式，可将本次选择应用于同一批传输的其余冲突。
- CLI 和 MCP 的远程命令及文件传输沿用主机保存的系统 SSH 配置。跳板分别使用各自的凭据，系统 SSH 可通过带认证的 HTTP CONNECT 或 SOCKS 代理连接。

### 改进

- 新增全局搜索页面，可按主机、工作区和命令筛选结果，并预览主机信息。
- 更新窗口顶部、起始页、工作区、主机编辑器和设置界面，以及应用与菜单栏图标。
- SFTP 支持对多选的文件和文件夹执行批量删除。
- 继续为 v1.2.8 提供应用内更新所需的兼容 ZIP。

## [1.2.9] — 2026-11-24

### 更新

- Apple 芯片 Mac 上的 Tauge 1.2.7 和 1.2.8 可以通过「Tauge → 检查更新… → 下载并安装」直接升级。
- 正式更新包恢复为 `Tauge-1.2.9.zip`。本版本附带一份内容相同的旧名 ZIP，供 1.2.8 的更新器使用。
- 新版仅支持 Apple 芯片和 macOS 13 Ventura 或更新版本。Intel Mac 请继续使用 v1.2.7，看到更新提示时请勿安装。

## [1.2.8] — 2026-11-23

### 平台支持

- **Tauge 和 `tauge` CLI 仅支持搭载 Apple 芯片（arm64）的 Mac**，需要 macOS 13 Ventura 或更新版本。
- **在 Apple 芯片 Mac 上从旧通用版升级时，需要用 DMG 手动升级一次。** 退出 Tauge，打开 `Tauge-1.2.8.dmg`，把新版 Tauge 拖到「应用程序」并选择替换。之后可继续使用应用内更新。

### 改进

- 起始页的「全部主机」按主机分组显示，子分组标明完整路径，搜索结果沿用分区。
- 工作区窗格标题栏跟随主机自定义色或分组继承色，配色改动会更新已打开的窗格。

### 修复

- 清理 SSH、SFTP、CLI 和部分依赖的 Swift 编译告警，调整事件循环与锁的用法。

## [1.2.7] — 2026-11-22

### 修复

- 修复 SSH 连接到 macOS 的 zsh 时，切换终端标签页后出现多行反白 `%` 的问题。切换时保留终端状态和后台输出，不影响 zsh 正常的提示符和无换行提示。

### 改进

- 编辑主机或代理时，已保存的密码和私钥口令默认隐藏，可点击眼睛图标显示或隐藏。清空凭据或取消保存后，不再使用旧凭据。
- 读取本地加密凭据不再要求 Touch ID 或 Mac 登录密码。旧钥匙串仅用于无提示、只读迁移；无法自动迁移的密码或口令，可在对应配置中重新输入并保存。

## [1.2.6] — 2026-11-20

### Added

- Host colors now follow the closest group color when a machine has no color of
  its own. A machine's own color still wins, and an ungrouped or colorless
  machine no longer falls back to system blue.
- Machine names in the sidebar and on the start page now use the resolved color,
  making the accent visible beyond the tiny icon or color strip.

### Changed

- Group color edits no longer paint every descendant host. Hosts that were only
  mirroring the group color are released so they follow the new color; hosts
  with a distinct color keep it.
- Quick Open lists each host once: the duplicate "· SFTP" row per machine is
  gone, so the list is half as long to walk with `↑`/`↓`. `⌘↩` still opens the
  highlighted host as an SFTP tab, and `⇧⌘T` remains the global host picker.
  The highlight also snaps back onto a real row when typing shrinks the list.

## [1.2.5] — 2026-11-20

### Added

- Group settings can now carry default jump hosts: pick up to three jump hosts on a group, and machines whose jump setting is "Inherit from Group" use the nearest group's choice. A machine's own setting still wins, and proxy and jump hosts stay mutually exclusive.
- The group editor is now a full "Group Settings" sheet reachable from the sidebar and host editor, with inline parent-group editing and cycle protection.

### Fixed

- Universal release packaging no longer fails on the CLI lipo step: the TaugeCLI binary paths are now resolved with the correct component-append pattern, so `lipo` receives the real arm64 and x86_64 binaries instead of their containing directories. This is what blocked the v1.2.4 release.

## [1.2.4] — 2026-11-20

### Added

- Added the Tauge CLI installer and local gateway command service.

### Fixed

- Published a transitional update with the legacy `com.shellx.app` bundle ID so existing installations can update without a Bundle ID mismatch.
- The updater now accepts the one-time migration from `com.shellx.app` to `com.tauge.app` for a later release.

## [1.2.3] — 2026-11-20

### Added

- Renamed the product and package targets from ShellX to Tauge.
- Added command safety confirmations and the local gateway command service.

### Changed

- Parent groups now render machines in separate child-group sections with dividers.
- Group colors can be edited inline and propagate to machines in the group subtree.
- Host card drag ordering uses delayed insertion previews and smooth animation.
- Improved credential vault, workspace, quick-open, terminal, and transfer behavior.

## [1.2.2] — 2026-11-19

### Changed

- Quick Open now keeps a stable viewport while typing, supports reliable mouse and wheel interaction, and preserves selection for filtered results such as `MSA`.
- Added Shift range selection and Ctrl/Command multi-selection. Enter opens selected hosts in a temporary terminal workspace grid, while Command-Enter opens them in a temporary SFTP workspace grid.
- Workspaces can be edited from the start page, workspace header, and workspace tab menu. Host, group, and workspace colors are persisted and shown in the relevant lists and tabs.
- Workspace tabs are included in Command-1 through Command-9 navigation, following the natural tab-strip order. Command-0 returns to the start page.
- Local SFTP browsing now includes a clickable `..` parent-directory row.
- Release notes render Markdown headings, lists, emphasis, links, and code blocks in the update window.
- Credential migration no longer opens the login-keychain password dialog after rebuilding, reinstalling, or re-signing. Current credentials remain in the app-local encrypted vault.
- Improved light terminal ANSI contrast for full-screen CLI tools such as Claude Code.

## [1.2.1] — 2026-11-18

### Changed

- The window chrome is sharper without getting bigger: host addresses, counts,
  and tags use a monospaced face, tags are squared, buttons are custom-drawn
  with a real pressed state, and host cards get a hairline border, a corner
  tick, and a faint dot grid behind the start page. Sidebars, tab strips, and
  the status bar follow the same language, and every layout dimension is
  unchanged.

### Fixed

- Resizing the window now re-wraps the remote shell at the new width. The pty
  size was updated but the ssh child never received `SIGWINCH`, so OpenSSH did
  not forward a window-change and lines containing Chinese kept wrapping at
  the old column count.
- The start page header no longer says "1 workspaces" or "1 hosts"; English
  counts use the singular form, and the last-used label says "yesterday" and
  "Used 1 time" instead of "1 days ago" and "1 times".
- The README screenshot shows the current interface and the credential note
  points at the app's encrypted vault instead of the login Keychain.

## [1.2.0] — 2026-11-18

### Added

- **Quick Open** (`⌘K`): a spotlight-style panel over the window that searches
  hosts, workspaces, and commands at once and ranks them by match quality and
  recent use. `↩` opens the tab and connects, `⌘↩` opens an SFTP tab, and the
  panel stays out of the way while another sheet is up. It replaces the
  command-palette sheet.
- SSH keepalives at the protocol level: every connection sends
  `keepalive@openssh.com` global requests (`ServerAliveInterval`, 30s by
  default) and drops the link only when the peer stops answering, on top of the
  `SO_KEEPALIVE` socket option, which macOS only starts after two idle hours.
  System-`ssh` transfers add `-o ServerAliveInterval` / `ServerAliveCountMax=3`.
- Broken SFTP panes come back on their own: the primary pane reconnects the tab,
  an extra pane rebuilds its own channel, and the refresh button reconnects
  instead of staying disabled.
- The update download reports real progress: a byte-level progress bar, the
  transferred and total size, a smoothed transfer rate, and the remaining time.
  The rate meters frames with an exponential average so the label does not
  jitter, and the bar keeps showing the final sample even when the server sends
  no content length.
- SFTP panes support multi-row selection (`⌘` click, `⇧` click for a range) and
  dragging the whole selection in one gesture; each batch asks the conflict
  question once.
- Credentials live in the app's own folder instead of the login keychain:
  `vault.v1.enc` (AES-256-GCM, `0600`) with its random key in `vault.key`.
  Updates, reinstalls and re-signed builds no longer raise "Tauge wants to use
  your confidential information stored in …". A credential an older build left
  in the keychain is read once, migrated, and never looked up again; an account
  deleted in the app stays deleted.
- Touch ID (or the device password) unlocks the vault once per launch. The
  vault is a file, so without this gate nothing would guard a stored password.
  Settings → Security → `Unlock method` turns it off; it is skipped on Macs
  without a sensor, and a failing sensor opens the vault rather than blocking
  the connection.

### Changed

- The transfer details panel names the host of the pane the transfer came from,
  not the tab's first host, so a multi-pane window shows the right machine.
- Credential storage moved from one keychain item per secret, to one item, to
  the encrypted file vault described above. The keychain is now only a migration
  source, and the settings page says where the vault lives instead of warning
  about ad-hoc signing.
- `scripts/package-release.sh` signs with the local `Tauge Local Signing`
  identity when no Developer ID is available, so Keychain grants such as the
  Termius vault survive local release builds.

## [1.1.2] — 2026-11-18

### Added

- Added `scripts/release.sh`, a one-command release flow that verifies the
  repository state, runs the localisation and self-check suites, bumps the
  version, updates `CHANGELOG.md`, pushes the tag, waits for GitHub Actions,
  and verifies the published assets.

### Changed

- GitHub Release pages now use the matching `CHANGELOG.md` section as their
  "What's changed" text instead of a fixed install template.

## [1.1.1] — 2026-11-18

### Fixed

- A successful update now removes the hidden backup copy of the previous app
  instead of leaving roughly 50 MB next to Tauge after every release. If the new
  bundle fails to launch, the installer restores the backup automatically.

## [1.1.0] — 2026-11-18

### Added

- In-app updates driven by GitHub tags and releases. Tauge checks the latest
  stable release, compares semantic versions, shows the release notes, downloads
  `Tauge-<version>.zip`, verifies it against the release's `SHA256SUMS.txt`,
  validates the new bundle's identifier, version, and code signature, then
  replaces the app after it quits and relaunches it.
- **Tauge → Check for Updates…**, a daily background check that can be disabled
  in Settings → General, and a dedicated update window with progress,
  cancellation, retry, and a link to the release on GitHub.
- The About pane now reports the real bundle version and build number and can
  start an update check.

### Notes

- An app launched directly from the disk image or another read-only location
  cannot update itself; move it to Applications first.
- Installing into `/Applications` normally needs no administrator password. If
  the destination is owned by another user, macOS asks for authorisation once.

## [1.0.1] — 2026-11-18

### Fixed

- The packaged app no longer crashes at launch when SwiftPM emits a flat
  resource bundle. `TaugeL10n` now looks for `en.json` directly in both the
  flat and `Contents/Resources` layouts instead of using `Bundle.module`, whose
  search path differs between SwiftPM toolchains.
- `scripts/build-app.sh` now loads the packaged localisation table
  (`Tauge --verify-localization`) before declaring the bundle ready, and CI
  verifies the same thing after assembling the app.

## [1.0.0] — 2026-11-18

First public release of Tauge, a local-first macOS SSH/SFTP client.

### Added

- Host and group management with unlimited nesting, inherited group defaults,
  drag-and-drop ordering, favourites, recent hosts, and pinyin-initial search.
- Terminal sessions on SwiftTerm: tabs, split-pane workspaces, incremental
  search, copy-on-select, paste confirmation, six colour themes, scrollback,
  session logging, and automatic reconnection with backoff.
- Workspaces (boards): multi-pane grids, manual split/swap with live snap
  guides, per-pane SFTP, persisted layouts, and deferred-save indicators.
- Standalone SFTP tabs and panels: local + multiple remote panes, server-to-
  server relay transfers, per-host directory history, built-in editor, chmod,
  rename, delete, and recursive upload/download.
- Transfer engine with 1–4 concurrent transfers, resumable chunks, retries,
  pause/resume/cancel, conflict policies, and a transfer centre.
- Authentication with passwords and Ed25519/ECDSA/RSA private keys, Keychain-
  backed credential storage, and TOFU host-key verification with SHA-256
  fingerprints.
- Jump hosts (up to three hops) and HTTP CONNECT / SOCKS5 proxies with
  host → group → global scopes.
- Importers for `~/.ssh/config` and Termius vaults (decrypted locally with the
  Termius Keychain key; no network access).
- English and Simplified Chinese localisation with a live language switch.
- Command palette (`⌘K`), menu-bar extra, start page, and single-instance
  window lifecycle.

### Notes

- Release builds are ad-hoc signed unless Developer ID credentials are
  configured for the release workflow. See [docs/INSTALL.md](docs/INSTALL.md)
  if macOS blocks the first launch.
- Tauge was previously developed under the internal name ShellX. The bundle
  identifier, Keychain service names, and data directory keep the `shellx`
  identifier so upgrades never lose data.
