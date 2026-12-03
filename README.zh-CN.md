<div align="center">

<img src="Resources/icon-256.png" width="128" alt="Devtop 图标">

# Devtop

**给开发者用的 htop，一个原生 Mac 应用。**
在一个地方看清 Mac 上所有的开发服务器、端口、项目、容器、数据库和编程代理，并直接启动、停止或修复它们。

[![CI](https://github.com/islandboymv/devtop/actions/workflows/ci.yml/badge.svg)](https://github.com/islandboymv/devtop/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)

[English](README.md) · [官网](https://devtop.islandboy.xyz/) · [安装](#安装) · [参与贡献](#参与贡献)

</div>

---

活动监视器只会告诉你：有个叫 `node` 的进程占了 4 GB 内存。Devtop 会告诉你：**这是你 shop 项目在 4002 端口上的 Next 开发服务器，两小时前由一个你早已忘掉的编程代理启动**，并给你一个按钮把它停掉。

![Devtop 演示：概览、技术栈、编程代理、端口登记表和历史，然后用 ⌘K 查找 4000 端口上运行的程序](docs/images/demo.gif)

<table>
<tr><td><img src="docs/images/stacks.png" alt="技术栈"><br><b>技术栈（Stacks）</b>：一键启动整个项目</td><td><img src="docs/images/agents.png" alt="编程代理"><br><b>编程代理（Agents）</b>：会话、时间线和遗留进程</td></tr>
<tr><td><img src="docs/images/services.png" alt="端口登记表"><br><b>端口登记表</b>：把你的 PORTS.md 变成实时看板</td><td><img src="docs/images/history.png" alt="历史"><br><b>历史（History）</b>：资源占用、构建时间和响应时间</td></tr>
</table>

<sub>截图使用 Devtop 自带的演示数据。应用界面目前只有英文。</sub>

## 功能

**始终开启**
- **概览（Overview）**：CPU、内存、网络和磁盘一目了然；每个正在运行的开发服务器都是一张卡片；项目按内存占用排序；还会列出值得留意的情况。
- **端口（Ports）**：所有正在监听的端口、归属的进程，以及局域网里的其他机器能否访问。隧道（ngrok、cloudflared、Expose、localtunnel）会被标出，并显示公网地址。
- **项目（Projects）**：按运行所在的项目文件夹给进程分组，附带 git 状态，可一键停止。
- **进程和进程树**：快速的原生表格，支持 `port:3000 project:shop cpu>20 mem>500` 这样的搜索。
- **诊断（Diagnose，⇧⌘D）**：10 秒检查，用大白话解释你的 Mac 为什么变慢。
- **命令面板（⌘K）**，在任何地方按 **⌃⌥Space** 也能打开。输入 `3000` 就能看到 3000 端口上是什么。

**可以单独开关的模块**

| 模块 | 作用 |
|---|---|
| 技术栈（Stacks） | 一键启动和停止项目需要的所有服务。根据 `package.json`、Laravel、`Procfile` 和 compose 文件自动建议。输出写入日志文件。 |
| 端口登记表 | 读取一份记录“哪个项目占用哪个端口”的 `PORTS.md`，提示端口冲突，并显示实时看板。[格式说明](docs/port-registry.md) |
| 编程代理 | Codex、Gemini CLI、Aider 等终端编程代理：每个会话启动了什么、时间线，以及会话结束后仍在运行的进程；连续 10 分钟没有任何 CPU 或磁盘活动的会标为“空闲”。 |
| Docker | 按 compose 项目分组的容器，显示资源占用和日志，可启动、停止、重启。支持 Docker Desktop、OrbStack 和 Colima。 |
| 数据库 | PostgreSQL、MySQL 和 Redis 服务、数据大小，以及哪些项目在用它们。可启动和停止 DBngin 的服务。 |
| Homebrew 服务 | 用 `brew services` 启动的服务（PostgreSQL、Redis、nginx 等）：状态、内存、端口和日志，可启动、停止和重启。 |
| Laravel Herd | Herd 站点、HTTPS 状态、PHP 版本和日志。 |
| 本地模型服务 | Ollama 已加载的模型及各自占用的内存，可一键卸载。 |
| 网络 | 每个进程的流量，以及它连接的主机。 |
| 历史 | 每个项目 30 天的 CPU 和内存、构建和测试耗时，以及你关注的服务的响应时间。 |
| 提醒 | CPU 长时间居高不下的进程，以及内存持续上涨的进程。 |
| 存储 | 各种开发缓存占了多少空间，哪些可以放心清理。 |
| Git 状态 | 每个项目的分支和改动文件。 |

关闭的模块没有界面，也**不做任何后台工作**。首次启动时选择你需要的模块，之后随时可以在 **Settings › Modules** 里修改。详见 [docs/modules.md](docs/modules.md)（英文）。

**命令行工具**

```sh
devtop who 3000        # 3000 端口上在监听的是什么
devtop stop 3000       # 停掉它（会先确认）
devtop free 4000       # 下一个空闲端口，跳过已登记的端口
devtop agents --json   # 正在运行的编程代理，方便脚本使用
```

## 快速、轻量

Devtop 直接从内核读取进程数据（`libproc`、`sysctl`），而不是每次刷新都调用 `ps` 或 `lsof`；大表格用 AppKit 绘制。窗口隐藏时会降低采样频率，并跳过完整的进程列表。

在一台日常工作中的 M1 Pro 上，用 [`scripts/perf.sh`](scripts/perf.sh) 测得（默认每 2 秒刷新）：

| 状态 | CPU（占单个核心的比例） | 内存 |
|---|---|---|
| 窗口在前台 | 约 1.8% | 约 105 MB |
| 在后台，菜单栏开启 | 约 0.9% | 约 115 MB |

可以在自己的 Mac 上运行 `scripts/perf.sh` 验证。

## 隐私

所有数据都留在你的 Mac 上。Devtop 读取进程名、命令行和工作目录，但**从不读取环境变量**。对项目的 `.env`，只读取数据库连接相关的键，从不读取密码。不会向任何地方发送数据。详见 [docs/privacy.md](docs/privacy.md)（英文）。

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

需要 Xcode 16 或更新版本（macOS 26 及以上会显示 Liquid Glass 设计）。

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

## 支持 Devtop

Devtop 免费且开源。如果它帮你节省了时间，可以通过 [GitHub Sponsors](https://github.com/sponsors/islandboymv) 按月或一次性支持开发。

赞助会用于购买 Apple 开发者账号，让发布的版本能够签名和公证，以及投入到路线图上的开发工作。

## 许可证

[MIT](LICENSE) © 2026 Mifzaal Abdul Bari (islandboymv) 和 Devtop 贡献者。Devtop 使用 [Sparkle](https://sparkle-project.org) 进行更新，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。Devtop 与 Apple 无关。
