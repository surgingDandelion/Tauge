# Tauge

**在 macOS 上，把 SSH 和 SFTP 放在一起。**

macOS 自带终端，但一直没有顺手的方式在终端旁边浏览远程文件。过去要么在终端
和 SFTP 工具之间来回切换，要么先把文件下载到本地再上传。Tauge 是一个原生 Mac
客户端，把终端和文件浏览放进同一个窗口：改配置、传文件、看日志，都不用离开
当前工作。

[![CI](https://github.com/surgingDandelion/Tauge/actions/workflows/ci.yml/badge.svg)](https://github.com/surgingDandelion/Tauge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/surgingDandelion/Tauge?display_name=tag)](https://github.com/surgingDandelion/Tauge/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20%28arm64%29-black)](https://www.apple.com/macos/)

[English](README.md) · 简体中文

![Tauge 起始页：按项目分组的主机，带标签与最近使用状态](docs/images/start-page.png)

## 安装

从 [Releases](https://github.com/surgingDandelion/Tauge/releases/latest) 下载
最新的 `Tauge-<version>.dmg`，把 Tauge 拖进「应用程序」，然后打开。

新版 Tauge 需要搭载 Apple 芯片（`arm64`）并运行 macOS 13 Ventura 或更新版本的 Mac。
Intel Mac 请继续使用 Tauge 1.2.7。

当前发布包在未配置 Developer ID 签名和公证凭据时为 ad-hoc 签名。如果 macOS
拦截首次启动，右键点击应用选择「打开」，或参考
[docs/INSTALL.md](docs/INSTALL.md#if-macos-blocks-the-first-launch)。

在 Apple 芯片 Mac 上，Tauge 每天在后台检查 GitHub Release。可以在应用内查看更新说明
并安装更新，也可以随时使用 **Tauge → 检查更新…**。

主机、设置和加密凭据都保存在应用包之外。Tauge 更名后的首次启动会先把旧目录中的
目录数据库和凭据库复制到当前 Tauge 目录，再打开它们。

## 功能

### 一个能一直待着的终端

- 标签页、分屏和拖拽调整。可以只开一个 shell，也可以同时盯几台机器。
- 回滚区查找（`⌘F`）、选中即复制、粘贴确认、Option 作为 Meta。
- 六套配色，字体、字号、透明度可调，回滚缓冲 10,000 行。
- 连接断开时保留屏幕内容，并自动重连。
- 需要留档时可以开启会话日志。
- 连接启动命令和显式一次性命令会先做风险分类。普通命令直接执行，涉及权限提升、删除、服务或文件变更的高危命令会在 Tauge 内弹窗确认。
- 远程 shell 会上报命令起止和退出码，标签与工作区窗格会显示运行中、成功或失败。
- 命令在后台跑完会发系统通知（阈值可调），远端脚本也能用 OSC 9 / OSC 777 主动通知。
- 向上滚动看历史输出时，终端顶部固定当前命令，点击跳到命令开头或回到底部。
- 「终端」菜单可以复制上一条命令、上一条输出，或把上一条命令存成快捷命令。

### 终端旁边的文件

- 在任意终端旁打开 SFTP 窗格，也可以在本地目录和远程目录之间双栏操作。不用
  再开第二个应用，也不用把文件先下载到「下载」文件夹。
- 文件可以在窗格之间拖拽，也可以拖到 Finder 或从 Finder 拖入。支持多选后
  整批拖动。
- 在两个远程窗格之间拖拽，即可服务器到服务器直传，不经过本地磁盘。
- 可以直接编辑较小的文本文件，修改权限、重命名、删除、新建目录。
- 传输支持暂停、断线续传和重试；遇到同名文件可以选择覆盖、跳过、重命名或
  保留较新的那个。
- 左侧会话栏的「文件」页签是当前会话的远端文件树，会跟随终端目录；点文件在
  右侧面板预览（语法高亮、Markdown、图片），可以直接编辑并保存回远端，保存前
  会检查文件是否被外部改过。有 Git 仓库时显示分支和状态角标，并提供只读 Diff。

### 一个工作区，多台服务器

- 一个工作区就是一个标签页，里面可以放一组 SSH 会话。适合同时操作 Web
  服务器、数据库和日志机的场景。
- 新建时选择布局和多台主机，之后拖动窗格边缘调整大小，双击标题最大化。
- 布局和打开的窗格会在下次启动时恢复。

### 主机管理

- 支持多层分组，用户、端口、私钥、代理、跳板机、主题和编码都可以继承。
- 收藏、最近使用，以及按名称、地址、用户名、标签、备注或拼音首字母搜索。
- 可以导入现有的 `~/.ssh/config` 或 Termius 保险库。
- 最多三级跳板机，支持 HTTP 和 SOCKS5 代理，可按主机、分组或全局设置。

### Quick Open 和一些细节

- 在任何界面按 `⌘K`，一个输入框同时搜索主机、工作区和命令，`↑`/`↓` 选中一行。
  `↩` 连接，`⌘↩` 把选中的主机开成 SFTP 标签；每台主机只列一行，SFTP 不再重复占位。
- 常用的部署、排障和日志命令可以存成快捷命令：双击 `Control`（或 `⇧⌘K`）唤出面板，
  选中后直接粘贴到当前终端，不会自动回车执行。入口在「设置 → 快捷命令」，支持多行模板和标签。
- 快捷命令支持 `{{参数名}}`：粘贴前提示填写，可设默认值和枚举选项，没填完不会粘贴。
- 按 `⌘P` 切换会话：列出所有打开的标签和窗格，带连接状态、目录和正在运行的命令。
- 支持 `tauge://` 深链（连接主机、打开工作区、定位快捷命令），只打开不执行。
- 工作区可以导出为不含凭据的模板文件，也能从模板导入。
- 关闭窗口或退出前会汇总运行中的命令、传输和未保存的工作区。
- 终端放在圆角卡片里，工作区中没焦点的窗格会变暗；还可以在「设置 → 外观 → 会话与命令块」打开命令分隔线、鼠标悬停聚焦和竖向会话栏（`⌥⌘S`）。
- 菜单栏常驻入口，可以打开主窗口、新建终端或 SFTP 标签、查看传输。
- 内置英文和简体中文，设置里即时切换。
- 应用内更新，安装前可以先看更新说明。

### 默认留在本机

- 密码和私钥口令使用 AES-256-GCM 加密，保存在 `~/Library/Application Support/Tauge`
  下 Tauge 自己的凭据库中，不写入登录钥匙串。读取本地凭据不需要 Touch ID 或 Mac 登录密码。
- 打开主机或代理配置时，已保存的密码和主机私钥口令默认隐藏，点输入框旁的小眼睛即可显示或隐藏。
- 首次连接校验主机密钥。密钥发生变化时会阻止连接，并同时显示新旧指纹。
- 支持密码、Ed25519、ECDSA 和 RSA 认证。
- 没有账号，没有同步服务，没有统计和崩溃上报。

## 命令行与 MCP

Tauge 提供命令行客户端，复用应用的主机目录、加密凭据库和 SSH 连接能力。
命令行参数不会接收密码或私钥。

```bash
tauge exec prod-web --json -- 'uptime; df -h'
tauge exec prod-web --json --timeout 60 --max-bytes 65536 --stdin < script.sh
tauge find web --json
tauge info prod-web --json
tauge doctor --json
tauge help --json
tauge machine list
tauge machine list --json
tauge exec --machine prod-web -- uname -a
tauge cp machineA:/var/log/app.log machineB:/tmp/app.log
tauge cp -r machineA:/var/log/app machineB:/tmp/
```

已知机器名、主机地址、IP 或 UUID 时，直接调用 `tauge_exec` 或 `tauge exec`。只在不确定目标时用
`tauge_find` 搜索名称、地址、分组、标签或备注。搜索默认显示前 10 条，可用 `--limit` 调整。
同名机器必须用唯一标识区分。`tauge_info` 只查本地目录。`tauge_targets` 保留完整列表。

`--` 后单个字符串作为 Shell 脚本，多个参数按字面值传递。每次执行使用独立的非交互式 Shell。
JSON 返回 `ok`、`exitCode`、`stdout`、`stderr`、`timedOut` 和 `truncated`。非零退出时仍需读取
JSON。命令默认超时 30 秒，超时返回 124，远程进程可能仍在运行。新格式默认保留头尾共 32768 字节，
截断时请查看 `totalBytes` 和 `returnedBytes`。旧版 `--machine` 保留原字段，默认不限长度。
MCP 提供 `structuredContent` 和 JSON 文本。

`tauge mcp` 启动本地 stdio MCP 服务。先在 **Tauge → 设置 → 通用 → MCP 通道**
打开开关，再把下面的配置填入 MCP 客户端。

```json
{
  "mcpServers": {
    "tauge": {
      "command": "/usr/local/bin/tauge",
      "args": ["mcp"]
    }
  }
}
```

应用包内包含 `TaugeCLI`。可以在 MCP 设置卡片点击「安装 tauge 命令」，也可以运行
`scripts/install-cli.sh`，把 `tauge` 注册到 `/usr/local/bin` 或 `~/.local/bin`。

## 从源码构建

需要搭载 Apple 芯片且运行 macOS 13 或更新版本的 Mac、Command Line Tools
（`xcode-select --install`），以及首次解析依赖时的网络连接。

```bash
git clone https://github.com/surgingDandelion/Tauge.git
cd Tauge
swift build --disable-sandbox
./scripts/build-app.sh release
open dist/Tauge.app
```

命令行复用 Tauge 的主机目录、加密凭据库和 SSH 连接能力，执行结果直接返回。

```bash
swift build --disable-sandbox --product TaugeCLI
./scripts/install-cli.sh
tauge machine list
tauge exec --machine prod-web -- uname -a
tauge exec --machine prod-web -- sudo systemctl restart nginx
tauge cp machineA:/var/log/app.log machineB:/tmp/app.log
tauge mcp
```

`tauge mcp` 使用本地 stdio MCP 传输，提供授权主机列表和远程命令执行，复用 Tauge 的凭据库与 SSH 连接能力。Gateway 只负责通道，不判断或拦截命令。

安装 Tauge.app 后运行一次 `./scripts/install-cli.sh`，脚本会把 `tauge` 安装到 `/usr/local/bin`。没有写权限时会使用 `~/.local/bin`。之后可以直接使用 `tauge machine list`。

只有在 `sandbox-exec` 受限的环境中才需要 `--disable-sandbox`。构建、自检、
代码结构和本地化说明见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 目前还不支持

- 暂不支持 `keyboard-interactive` 认证和 `ssh-agent`。
- 只提供 SHA-1 `ssh-rsa` / `ssh-dss` 的老旧服务器无法连接。
- 不支持加密 PEM 私钥，请改用 OpenSSH 格式。
- 工作区是网格加手动分割，不是任意嵌套树；回滚内容不会跨重启保留。
- 命令状态、通知和粘性命令条依赖远程 bash / zsh 的 shell 集成；已自行设置 DEBUG trap 的 bash 会话不会上报命令开始。
- 大目录会一次性加载；不支持把文件夹直接拖到 Finder，请使用传输中心或第二个
  窗格。

如果其中某项影响到你，欢迎提 Issue 说明场景。

## 隐私

Tauge 没有账号、统计分析或崩溃上报。主机、密钥、设置和传输记录都保存在本机。
更新检查只向 GitHub 的公开 Release API 询问最新版本，不发送主机、凭据或使用
数据，可以在「设置 → 通用」中关闭。

应用数据保存在 `~/Library/Application Support/Tauge`，凭据在同目录的加密凭据库中，
可选的会话日志位于 `~/Logs`。

## 文档

- [安装与首次启动](docs/INSTALL.md)
- [构建、测试与贡献](CONTRIBUTING.md)
- [代码签名与公证](docs/SIGNING.md)
- [发布流程](docs/RELEASING.md)
- [更新日志](CHANGELOG.md)
- [安全策略](SECURITY.md)

## 许可证

[MIT](LICENSE) © 2026 surgingDandelion。

本项目建立在 [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)、
[SwiftNIO SSH](https://github.com/apple/swift-nio-ssh)、SwiftNIO、
[swift-crypto](https://github.com/apple/swift-crypto) 与
[swift-log](https://github.com/apple/swift-log) 之上，详见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
