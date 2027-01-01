<div align="center">

<img src="Resources/icon-256.png" width="128" alt="Devtop 图标">

# Devtop

**按下 Start，整个项目就跑起来。**

Devtop 是一个免费的原生 Mac 应用，用于本地开发。它运行你的项目，给它们真实的地址，并把日志、邮件、数据库、测试和 git 放在一处。通过内置的 MCP 服务器，你的编程代理也能使用这一切。

[![CI](https://github.com/islandboymv/devtop/actions/workflows/ci.yml/badge.svg)](https://github.com/islandboymv/devtop/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-islandboymv-devtop-03512b85/badge.svg)](https://www.tensorblock.co/mcp/servers/github-islandboymv-devtop-03512b85)


[English](README.md) · [官网](https://devtop.islandboy.xyz/) · [安装](#安装) · [参与贡献](#参与贡献)

</div>

---

![Devtop 的项目页面：七个示例项目，带有状态、内存、分支和启动、停止、打开按钮](docs/images/projects.png)

## 适合谁

- **同时维护多个项目**：每个项目都按你上次的方式启动，使用自己的端口。
- **一个应用由多个服务组成**：网站、API、队列和数据库按正确的顺序启动，并一起停止。
- **和编程代理一起工作**：它们使用与你相同的项目、端口和日志，你也能看到每个代理启动了什么、留下了什么。

<table>
<tr><td><img src="docs/images/domains.png" alt="Devtop 的域名页面：shop.test、api.test 等本地地址，各自带 HTTPS 证书和状态" width="1600" height="1050" loading="lazy"><br><b>域名（Domains）</b>：每个项目都有带 HTTPS 的真实地址</td><td><img src="docs/images/mail.png" alt="Devtop 的邮件页面：截获的订单确认邮件，按收件人和主题列出" width="1600" height="1050" loading="lazy"><br><b>邮件（Mail）</b>：截获并检查项目发出的每封邮件</td></tr>
<tr><td><img src="docs/images/project.png" alt="Devtop 中一个项目的页面：各个组成部分、端口、健康检查和运行记录" width="1600" height="1050" loading="lazy"><br><b>单个项目</b>：它的组成部分、运行记录和健康状况</td><td><img src="docs/images/services.png" alt="Devtop 的服务页面：PostgreSQL、MySQL 和 Redis 数据库服务器，以及使用它们的项目" width="1600" height="1050" loading="lazy"><br><b>服务（Services）</b>：数据库，以及使用它们的项目</td></tr>
</table>

<sub>截图使用 Devtop 自带的演示数据。应用界面目前只有英文。</sub>

## 编程代理（MCP）

打开 **Agents**，在 Claude Code、Claude Desktop、Codex、Cursor、Gemini CLI、Windsurf 或 VS Code 旁边点 **Connect**。代理会得到 45 个工具：启动项目、读取日志和邮件、运行测试、查找空闲端口等。数据库查询是只读的。其他 MCP 客户端可以使用命令 `devtop mcp`。详见 [docs/mcp.md](docs/mcp.md)（英文）。

## 功能

大多数页面顶部都有一条摘要，并附有值得了解的提示。**概览（Overview）**把一切汇总在一起：CPU、内存、网络和磁盘，每个开发服务器都是一张卡片，还会列出值得留意的情况。

**工作（Work）**
- **项目（Projects）**：每个运行中的项目，附带 CPU 和内存、端口、git 状态、编程代理，以及诸如“内存高于平时”之类的提示。保存的**技术栈（Stacks）**可以一键启动整个项目；会根据 `package.json`、Laravel、`Procfile` 和 compose 文件自动建议。
- **编程代理（Agents）**：Codex、Gemini CLI、Aider 等终端编程代理：每个会话启动了什么、时间线，以及会话结束后仍在运行的进程。

**运行中（Running）**
- **服务器（Servers）**：所有正在监听的端口及其归属，局域网能否访问，以及公开的隧道（ngrok、cloudflared、Expose、localtunnel）。Docker 容器、Laravel Herd 站点和你的 `PORTS.md` [端口登记表](docs/port-registry.md)也在这里。
- **服务（Services）**：新建任意版本的 PostgreSQL、MySQL、MariaDB 或 Redis 服务，各用自己的端口并行运行；来自 DBngin、Homebrew 或手动启动的数据库服务、数据大小以及哪些项目在用它们；还有其他 `brew services` 服务，可启动、停止、重启和查看日志。

**这台 Mac（This Mac）**
- **网络（Network）**：每个进程的流量，你的项目和编程代理排在前面，以及各自连接的主机。
- **存储（Storage）**：开发缓存和项目文件夹，以及哪些可以放心清理。
- **历史（History）**：每个项目 30 天的 CPU 和内存、构建和测试耗时，以及你关注的服务的响应时间。
- **进程（Processes）**：快速的列表或树状视图，支持 `port:3000 project:shop cpu>20 mem>500` 这样的搜索。

**诊断（Diagnose，⇧⌘D）**用大白话解释你的 Mac 为什么变慢。**命令面板**（⌘K，或在任何地方按 **⌃⌥Space**）什么都能找：输入 `3000` 就能看到 3000 端口上是什么。

**模块。**概览、项目、服务器、进程和诊断始终开启。其余都是模块：技术栈、编程代理、Git 状态、端口登记表、Docker、Laravel Herd、数据库、Homebrew 服务、本地模型服务（Ollama）、模拟器、网络、历史、存储和提醒。关闭的模块没有界面，也**不做任何后台工作**。首次启动时选择，之后可在 **Settings › Modules** 里修改。详见 [docs/modules.md](docs/modules.md)（英文）。

**本地域名**：为项目提供真实地址，例如用 `https://shop.test` 代替 `localhost:4000`，HTTPS 证书受 Safari 和 Chrome 信任。支持通配符、按路径转发、WebSocket 和实时请求记录，可与 Herd、Valet 和 Caddy 共存。基于 Aseel Shareef 的 LocalDock。详见 [docs/local-domains.md](docs/local-domains.md)。

**桌面小组件**：把服务器、项目、编程代理、CPU 和内存，以及值得留意的情况放到桌面上，提供各种尺寸；点一下即可在 Devtop 中打开对应页面。

**命令行工具**

```sh
devtop who 3000        # 3000 端口上在监听的是什么
devtop stop 3000       # 停掉它（会先确认）
devtop free 4000       # 下一个空闲端口，跳过已登记的端口
devtop agents --json   # 正在运行的编程代理，方便脚本使用
```

## 快速、轻量

Devtop 直接从内核读取进程数据（`libproc`、`sysctl`），而不是每次刷新都调用 `ps` 或 `lsof`；大表格用 AppKit 绘制。窗口隐藏时会降低采样频率，并跳过完整的进程列表。

在一台 M1 Pro 上，1.0 版打开窗口时约占**单个处理器核心的 2%，内存 80 MB**。可以在自己的 Mac 上运行 `scripts/perf.sh` 验证。

## 隐私

所有数据都留在你的 Mac 上。Devtop 读取进程名、命令行和工作目录，但**从不读取环境变量**。对项目的 `.env`，只读取数据库连接相关的键，从不读取密码。没有账号，也没有遥测。只有在你要求时才会联网，另外每天检查一次更新。详见 [docs/privacy.md](docs/privacy.md)（英文）。

## 安装

使用 [Homebrew](https://brew.sh)：

```sh
brew tap islandboymv/tap && brew trust islandboymv/tap
brew install --cask devtop
```

或者**[下载最新的 Devtop.dmg](https://github.com/islandboymv/devtop/releases/latest)**，打开后把 Devtop 拖进“应用程序”文件夹。支持 macOS 14 及以上，Apple 芯片和 Intel 均可。

Devtop 目前还没有经过 Apple 公证，所以第一次打开时 macOS 会拦截：点 **完成**，然后打开 **系统设置 › 隐私与安全性 › 仍要打开**。[安装指南](docs/install.md)（英文）。之后 Devtop 会自动更新。

要在终端里使用命令行工具，打开 **Settings › Integrations › Copy Install Command**（用 Homebrew cask 安装时会自动完成）。只想要命令行工具、不要应用？`brew install islandboymv/tap/devtop-cli`。

**先用演示数据试试：** `DEVTOP_DEMO=1 /Applications/Devtop.app/Contents/MacOS/Devtop` 会在一台虚构的 Mac 上打开 Devtop，里面有几个示例项目。不会读取、启动或停止任何真实的东西。

### 从源码构建

需要 Xcode 16 或更新版本。

```sh
git clone https://github.com/islandboymv/devtop.git
cd devtop
scripts/bundle.sh            # 生成 dist/Devtop.app
open dist/Devtop.app
```

## 参与贡献

欢迎提想法、报告问题和提交 PR，中文或英文都可以。

- 💡 **想法和问题**：[Discussions](https://github.com/islandboymv/devtop/discussions)
- 🐛 **问题反馈**：[提交 issue](https://github.com/islandboymv/devtop/issues/new/choose)
- 🛠 **代码**：先读 [CONTRIBUTING.md](CONTRIBUTING.md) 和 [docs/architecture.md](docs/architecture.md)（英文）。标有 `good first issue` 的问题适合入门。

[路线图](docs/ROADMAP.md) 列出了计划中的功能，以及最需要帮助的地方。

## 贡献者

Devtop 的 MVP：他们发现了可以改进的地方，并提交了代码。

<table><tr>
<td align="center" valign="top" width="20%"><a href="https://github.com/guirbmuller"><img src="site/people/guirbmuller.jpg" width="96" height="96" alt="guirbmuller"><br><b>guirbmuller</b></a><br><a href="https://github.com/islandboymv/devtop/pull/40"><sub>导入端口列表时说明保留了哪些端口</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/joencrypts"><img src="site/people/joencrypts.jpg" width="96" height="96" alt="joencrypts"><br><b>joencrypts</b></a><br><a href="https://github.com/islandboymv/devtop/pull/38"><sub>代码变更自动重启时可忽略的文件夹</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/peakaton"><img src="site/people/peakaton.jpg" width="96" height="96" alt="peakaton"><br><b>peakaton</b></a><br><a href="https://github.com/islandboymv/devtop/pull/41"><sub>在 <code>.devtop.yaml</code> 中设置代码变更后自动重启</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/Jalmusta"><img src="site/people/Jalmusta.jpg" width="96" height="96" alt="Jalmusta"><br><b>Jalmusta</b></a><br><a href="https://github.com/islandboymv/devtop/pull/33"><sub>Rails 应用的 Sidekiq 后台任务</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/wilsonccccc"><img src="site/people/wilsonccccc.jpg" width="96" height="96" alt="wilsonccccc"><br><b>wilsonccccc</b></a><br><a href="https://github.com/islandboymv/devtop/pull/22"><sub>MCP Index 收录徽章</sub></a></td>
</tr></table>

David Balbino 和 Jan Sytze Heegstra 的想法也变成了功能，本地域名则源自 Aseel Shareef 的 LocalDock。想加入他们？请看[参与贡献](#参与贡献)。

## 支持 Devtop

Devtop 免费且开源。如果它帮你节省了时间，欢迎为仓库点星、推荐给朋友，或[告诉我们哪里可以做得更好](https://github.com/islandboymv/devtop/issues)。想法可以在 [Discussions](https://github.com/islandboymv/devtop/discussions) 中分享。

## 许可证

[MIT](LICENSE) © 2026 Mifzaal Abdul Bari (islandboymv) 和 Devtop 贡献者。Devtop 使用 [Sparkle](https://sparkle-project.org) 进行更新，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。Devtop 与 Apple 无关。
