# Tauge

**SSH and SFTP, together, on macOS.**

macOS has a terminal, but no good way to browse a remote server's files next
to it. Tauge is a native Mac app that puts both in one window: open a shell,
open the SFTP pane, and change a config, move a file, or read a log without
switching apps.

[![CI](https://github.com/surgingDandelion/Tauge/actions/workflows/ci.yml/badge.svg)](https://github.com/surgingDandelion/Tauge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/surgingDandelion/Tauge?display_name=tag)](https://github.com/surgingDandelion/Tauge/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20%28arm64%29-black)](https://www.apple.com/macos/)

English · [简体中文](README.zh-CN.md)

![Tauge start page: hosts grouped by project, with tags and last-used state](docs/images/start-page.png)

## Install

Download the latest `Tauge-<version>.dmg` from
[Releases](https://github.com/surgingDandelion/Tauge/releases/latest), drag
Tauge into Applications, and launch it.

New Tauge releases require a Mac with Apple silicon (`arm64`) running macOS 13
Ventura or later. Intel Macs should stay on Tauge 1.2.7.

Release builds are ad-hoc signed unless the repository is configured with
Developer ID signing and notarisation credentials. If macOS blocks the first
launch, right-click the app and choose **Open**, or follow
[docs/INSTALL.md](docs/INSTALL.md#if-macos-blocks-the-first-launch).

On Apple silicon, Tauge checks GitHub Releases once a day and lets you review
the release notes before installing the update in the app. Use **Tauge →
Check for Updates…** to check immediately.

Hosts, settings and encrypted credentials live outside the app bundle. The
first launch after the Tauge rename copies the previous catalog and vault into
the current Tauge data directory before opening them.

## Features

### A terminal you can live in

- Tabs, split panes, and drag-to-arrange. Work in one shell or watch several at
  once.
- Find in the scrollback (`⌘F`), copy on select, paste with confirmation, and
  Option as Meta.
- Six colour themes, adjustable font, size, and opacity, plus 10,000 lines of
  scrollback.
- A dropped connection keeps the output on screen and reconnects automatically.
- Optional session logging when you need a record of what happened.
- Startup and explicit one-shot commands are risk-classified. Ordinary commands
  run directly, while privilege, deletion, service, and file changes require a
  confirmation inside Tauge.
- The remote shell reports when a command starts and finishes, with its exit
  code, so tabs and workspace panes show running, succeeded, or failed.
- A command that finishes in the background sends a system notification
  (threshold configurable); remote scripts can also raise one with OSC 9 / 777.
- While scrolled back, the terminal pins the current command at the top: click
  it to jump to the start of that command, or return to the live bottom.
- The Terminal menu copies the last command, its output, or both, and can save
  the last command as a quick command.

### Files next to the shell

- Open an SFTP pane beside any terminal, or a local pane beside a remote one.
  No second app, no dragging files through Downloads.
- Drag files between panes, out to Finder, or in from Finder. Select several
  rows and drag them as one batch.
- Drag between two remote panes to copy server to server without touching your
  local disk.
- Edit small text files in place, change permissions, rename, delete, and create
  folders.
- Transfers can be paused, resumed after a dropped connection, and retried.
  Conflicts can overwrite, skip, rename, or keep the newer file.
- The Files tab of the left rail is the focused session's remote file tree and
  follows the terminal's directory. Clicking a file opens it beside the terminal
  with syntax highlighting, Markdown and image previews, in-place editing that
  writes back to the remote, and a check for outside changes before saving. In a
  Git repository the tree shows the branch and status badges and offers a
  read-only diff.

### Several servers in one workspace

- A workspace is one tab containing a grid of SSH sessions. Useful when a task
  spans a web server, a database, and a log box.
- Choose a layout and several hosts when creating a workspace. Drag pane edges
  to resize, or double-click a title to maximise a pane.
- Layouts and open panes are restored the next time you launch Tauge.

### Hosts that stay organised

- Nested groups with inherited defaults for user, port, key, proxy, jump host,
  theme, and encoding.
- Favourites, recent hosts, and search by name, address, user, tag, note, or
  pinyin initials.
- Import your existing `~/.ssh/config` or a Termius vault.
- Up to three jump hosts, plus HTTP and SOCKS5 proxies, set per host, per group,
  or globally.

### Quick Open and the small things

- Press `⌘K` anywhere to search hosts, workspaces, and commands in one field;
  `↑`/`↓` pick a row. `↩` connects, `⌘↩` opens the highlighted host as an SFTP
  tab, and each host takes a single row.
- Save deployment, troubleshooting, or log commands as quick commands:
  double-tap `Control` (or press `⇧⌘K`) to open the palette and paste the
  selected template into the current terminal without pressing Return. Manage
  them in Settings → Quick Commands.
- Quick commands take `{{parameters}}`: the palette asks for their values
  before pasting, with optional defaults and enum choices, and never pastes
  while one is still missing.
- Press `⌘P` to switch sessions: every open tab and workspace pane with its
  connection state, directory and running command.
- `tauge://` deep links (connect to a host, open a workspace, focus a quick
  command) only open things; they never run a command.
- Export a workspace as a credential-free template file, or import one.
- Closing the window or quitting first summarises running commands, active
  transfers and unsaved workspaces.
- The terminal sits in a rounded card and unfocused workspace panes are
  dimmed. Settings → Appearance → Sessions & Blocks also offers command block
  dividers, focus-follows-mouse and a vertical session rail (`⌥⌘S`).
- A menu-bar item for opening the window, starting a terminal or SFTP tab, and
  checking transfers.
- English and Simplified Chinese, switchable at runtime.
- In-app updates from GitHub Releases, with release notes before you install.

### Local by default

- Passwords and key passphrases are sealed with AES-256-GCM in Tauge's own
  vault under `~/Library/Application Support/Tauge`, not in the login Keychain.
  Tauge reads the local vault without Touch ID or your Mac login password.
- Host and proxy passwords and host key passphrases are masked when you open an
  editor. Click the eye beside the field to show or hide the saved value.
- Host keys are checked on first connection. If a key changes, Tauge blocks the
  connection and shows both fingerprints.
- Password, Ed25519, ECDSA, and RSA authentication.
- No account, no sync service, no analytics, and no crash reporting.

## Command line and MCP

Tauge ships a command-line client that uses the same host catalog, encrypted
credential vault and SSH connection code as the app. It never takes a password
or private key as a command-line argument.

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

Call `tauge_exec` or `tauge exec` directly for a known name, hostname, IP or UUID.
Use `tauge_find` for partial names, hosts, groups, tags or notes (10 results by default,
adjust with `--limit`). Resolve duplicates by UUID. `tauge_info` inspects the local catalog.
`tauge_targets` retains the full listing.

One string after `--` is raw shell syntax. Multiple arguments are literal argv.
Each call opens a fresh non-interactive shell. Read `ok`, `exitCode`, `stdout`, `stderr`,
`timedOut` and `truncated` even on nonzero exit. Command timeout defaults to 30 seconds.
On timeout the CLI exits 124 and the remote process may still be running.
JSON exec retains up to 32768 bytes across both streams, keeping the head and tail.
Check `totalBytes` and `returnedBytes` when truncated. Legacy `--machine` keeps the old
fields and unlimited output by default. MCP provides structuredContent and JSON text.

The `tauge mcp` command starts a local stdio MCP server. Enable it in **Tauge →
Settings → General → MCP Channel**, then configure an MCP client with the
installed command and the `mcp` argument.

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

The app bundle contains `TaugeCLI`. Use **Install the tauge command** in the MCP
settings card or run `scripts/install-cli.sh` to register the `tauge` command in
`/usr/local/bin` or `~/.local/bin`.

## Build from source

You need an Apple silicon Mac running macOS 13 or later, the Command Line Tools
(`xcode-select --install`), and network access for the first dependency resolution.

```bash
git clone https://github.com/surgingDandelion/Tauge.git
cd Tauge
swift build --disable-sandbox
./scripts/build-app.sh release
open dist/Tauge.app
```

Commands run through the same Tauge catalog, credential vault and SSH stack.

```bash
swift build --disable-sandbox --product TaugeCLI
./scripts/install-cli.sh
tauge machine list
tauge exec --machine prod-web -- uname -a
tauge exec --machine prod-web -- sudo systemctl restart nginx
tauge cp machineA:/var/log/app.log machineB:/tmp/app.log
tauge mcp
```

`tauge mcp` speaks the local stdio MCP transport and exposes the authorized
machine list and remote command execution through the same Tauge vault and SSH
stack. The Gateway is a transport adapter and leaves command decisions to the
caller.

After installing Tauge.app, run `./scripts/install-cli.sh` once. It installs
the `tauge` command in `/usr/local/bin`, with `~/.local/bin` as the fallback
when `/usr/local/bin` is not writable.

`--disable-sandbox` is only needed where `sandbox-exec` is restricted. For build
instructions, the self-check suite, project layout, and localisation notes, see
[CONTRIBUTING.md](CONTRIBUTING.md).

## Current limitations

- `keyboard-interactive` authentication and `ssh-agent` are not supported yet.
- Servers that only offer SHA-1 `ssh-rsa` or `ssh-dss` cannot be reached.
- Encrypted PEM keys are not supported; use the OpenSSH key format.
- Workspaces use a grid plus manual splits rather than an arbitrary nested
  tree, and scrollback is not restored after a relaunch.
- Command status, notifications and the sticky command bar rely on the remote
  bash / zsh shell integration; a bash session that already sets its own DEBUG
  trap does not report command starts.
- Large remote directories load as one list, and dragging a folder to Finder is
  not supported; use the transfer centre or a second pane.

If one of these blocks you, open an issue with the details.

## Privacy

Tauge has no accounts, analytics, or crash reporting. Hosts, keys, settings, and
transfer history are stored on your Mac. The update check asks GitHub's public
Releases API for the latest version and sends no host, credential, or usage
data; you can turn it off in Settings → General.

App data lives in `~/Library/Application Support/Tauge`, credentials in your
encrypted vault in that same folder, and optional session logs in `~/Logs`.

## Documentation

- [Installing Tauge](docs/INSTALL.md)
- [Building, testing, and contributing](CONTRIBUTING.md)
- [Code signing and notarisation](docs/SIGNING.md)
- [Release process](docs/RELEASING.md)
- [Changelog](CHANGELOG.md)
- [Security policy](SECURITY.md)

## License

[MIT](LICENSE) © 2026 surgingDandelion.

Tauge is built on [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm),
[SwiftNIO SSH](https://github.com/apple/swift-nio-ssh), SwiftNIO,
[swift-crypto](https://github.com/apple/swift-crypto), and
[swift-log](https://github.com/apple/swift-log). See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
