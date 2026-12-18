# macOS 安装与兼容性说明

[← 返回中文 README](../README.md) | [English README](../README.en.md)

本文覆盖 macOS 上的常见环境差异与排坑点：Apple Silicon（`arm64`）与 macOS 15+ 系统要求、系统自带 Python 3.9 与 Homebrew Python、Gatekeeper 下载隔离、各宿主应用的辅助功能（TCC）授权、已连接文件夹、防休眠与干净卸载。

---

## 1. 环境兼容矩阵

| 维度 | 支持范围 | 说明 |
| :--- | :--- | :--- |
| **硬件架构** | **仅 Apple Silicon（M1–M4+ `arm64`）** | 官方 `/Applications/Gemini.app` 仅为 `arm64` 原生应用，不支持 Intel x86 Mac |
| **macOS 版本** | **macOS 15 (Sequoia) 及以上** | 对齐官方 `Gemini.app` 的 `LSMinimumSystemVersion = 15.0` |
| **Python 运行时** | 系统自带 `/usr/bin/python3`（3.9.6+）与 Homebrew Python 3.10–3.15 | 零第三方依赖，无需 `pip install` |
| **Shell** | `zsh`（默认）、`bash`（含 macOS Bash 3.2）、`fish` | `install.sh --add-path` 自动识别 `$SHELL` 写入对应配置文件 |
| **Gemini.app 界面语言** | 简体中文与英文 | `ax_helper.swift` 同时匹配中英文 AX 标签与标识符 |
| **多账号登录** | 支持 | 自动解析 `account_config` 当前激活账号并严格隔离目录；可用 `GEMINI_APP_RUN_USER_ALIAS` 覆盖 |

---

## 2. 安装核心程序

```bash
git clone https://github.com/hejingzhouai/geminidock.git
cd geminidock
bash install.sh --add-path
```

### 安装脚本参数

| 参数 | 作用 |
| :--- | :--- |
| `--dry-run` | 仅演练并打印将执行的操作，不写文件、不触碰 Gemini.app |
| `--add-path` | 自动将 `~/.local/bin` 写入 `~/.zshrc` / `~/.bash_profile` / `~/.config/fish/config.fish` |
| `--skip-check` | 安装结束后跳过 `gemini-app-run check` |
| `--no-compile` | 跳过 `swiftc` 重编直接复用预编译副本（若包内带隔离属性不建议跳过） |
| `--prefix <dir>` | 自定义安装目录（默认 `~/.local/share/geminidock`） |

### 彻底规避 Gatekeeper 拦截（「Apple 无法验证 gemini-ax-helper」）

通过浏览器、飞书、微信或 AirDrop 下载的 `.zip` 压缩包，macOS 会给包内预编译二进制打上 `com.apple.quarantine` 隔离属性，直接运行会弹出系统拦截框。

- **推荐解法（自动根治）**：安装 Xcode Command Line Tools（`xcode-select --install`）后运行 `bash install.sh`。脚本会从 [ax_helper.swift](../ax_helper.swift) 在全新临时文件中编译 `gemini-ax-helper` 并原子替换，新文件天然**不含任何隔离属性**，永不弹 Gatekeeper 拦截框。
- **如果不小心看到旧弹窗**：点 **「完成」** 即可（即使误点「移到废纸篓」也无妨，重跑一次 `bash install.sh` 就会在本机全新编译一份）。

---

## 3. macOS 辅助功能（TCC）权限对照表

macOS 的 TCC 机制不仅校验 `gemini-ax-helper`，更关键的是校验**发起调用的宿主应用进程（Responsible Process）**。

终端一键打开授权页与 Finder：
```bash
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
open -R ~/.local/share/geminidock/gemini-ax-helper
```

先将 Finder 中选中的 `gemini-ax-helper` 拖进「辅助功能」列表并开启开关，再按你的使用场景勾选对应宿主应用：

| 使用方式 | 必须在「辅助功能」里勾选的宿主应用 |
| :--- | :--- |
| **Antigravity**（桌面端 / IDE） | `/Applications/Antigravity.app` |
| **Codex 桌面端**（内置在 ChatGPT App 中） | `/Applications/ChatGPT.app` |
| **Codex CLI / Claude Code**（Warp 终端） | `/Applications/Warp.app` |
| **Codex CLI / Claude Code**（iTerm2） | `/Applications/iTerm.app` |
| **Codex CLI / Claude Code**（系统终端） | `/System/Applications/Utilities/Terminal.app` |
| **VS Code** 集成终端 | `/Applications/Visual Studio Code.app` |
| **Cursor**（MCP 或集成终端） | `/Applications/Cursor.app` |

### macOS 27.3+ 按应用授权说明

macOS 27.3 将旧版全局辅助功能拆分出按应用粒度的 **「系统与 App 保护覆盖」**。`gemini-ax-helper` 在 macOS 27.3+ 下会自动校验针对 `com.google.GeminiMacOS`（`Gemini.app`）的定向授权，因此你可以仅将权限限定给 `Gemini.app`，无需开启全局控制。若仍报退出码 `10`，请在 **系统设置 → 隐私与安全性** 同时检查「辅助功能」与「系统与 App 保护覆盖」两个分组。

### 高发踩坑：宿主应用升级后「开关亮着但仍报退出码 10」

如果 `Antigravity.app` 或 `ChatGPT.app` 之前已在「辅助功能」里勾选过，但应用自动升级后代码签名变了，macOS `tccd` 仍会返回 `authValue=0`（退出码 `10`），哪怕界面上开关看起来是蓝色的。

**10 秒修复**：
1. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中选中该应用；
2. 点击左下角 **`-`** 将旧条目彻底删除；
3. 点击 **`+`**（或从 `/Applications/` 直接拖入）重新添加并打开开关；
4. 若添加权限时宿主应用已经在运行，建议 **`⌘Q` 完全退出重开一次**。

随时可运行体检脚本确认当前终端/宿主对应的实际应用名与权限状态：
```bash
bash ~/.local/share/geminidock/scripts/doctor.sh
```

---

## 4. 在 Gemini App 中连接项目父目录

Gemini App 把已连接目录保存为带 HMAC 签名的沙箱书签（Security-Scoped Bookmark，位于 `~/Library/Preferences/com.google.GeminiMacOS.plist`），外部进程无法伪造，因此需在 App 内手动添加一次顶层父目录：

1. 打开 `/Applications/Gemini.app`；
2. 打开 **设置（`⌘,`）→ 任务 → 关联的文件夹**；
3. 添加你的顶层项目目录（如 `~/projects` 或 `~/work`）；
4. 终端验证是否命中：
   ```bash
   gemini-app-run resolve-mount --dir ~/projects
   ```
   输出 `匹配方式: exact` 即成功，其下所有子项目都会自动命中 `parent`，不再弹窗。

---

## 5. 预建复用会话槽位并体检

为保证日常派活全程 **0 浮窗、0 抢焦点**，为已连父目录一次性预建 2 个复用会话槽位：

```bash
gemini-app-run prepare-pool --dir ~/projects --count 2
gemini-app-run pool-status
bash ~/.local/share/geminidock/scripts/doctor.sh
```

---

## 6. 升级与卸载

### 升级

拉取最新代码并重跑 `install.sh`（不会覆盖你已配置的宿主 MCP 与 Gemini 已连目录）：
```bash
git pull
bash install.sh
```

### 卸载

```bash
# 仅演练预览将删除的内容：
bash uninstall.sh --dry-run --all

# 卸载主程序、软链与可选 LaunchAgent：
bash uninstall.sh

# 同时清理 Antigravity / Codex / Claude Code / Cursor 中的 gemini-app MCP 与 Skill：
bash uninstall.sh --all
```
