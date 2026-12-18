<div align="center">

<a href="https://github.com/hejingzhouai/geminidock">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/assets/logo-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="./docs/assets/logo.svg" />
    <img src="./docs/assets/logo.svg" width="68" height="68" alt="GeminiDock Logo" />
  </picture>
</a>

# GeminiDock

**Turn the native macOS Gemini.app (Task Mode) into a zero-popup background CLI and stdio MCP subagent.**

*Zero proxy · Zero popups · Native Swift `AXUIElement` · Concurrent non-blocking MCP · Optional Colab GPU extension*

<p>
  <a href="./README.md">简体中文</a> ·
  <strong>English</strong> ·
  <a href="./docs/setup.md">Setup</a> ·
  <a href="./docs/agents.md">Host Agents</a> ·
  <a href="./docs/colab-mcp.md">Colab GPU</a> ·
  <a href="./docs/reference.md">CLI &amp; MCP Ref</a> ·
  <a href="./CHANGELOG.md">Changelog</a>
</p>

<p>
  <a href="https://github.com/hejingzhouai/geminidock/actions/workflows/ci.yml">
    <img src="https://github.com/hejingzhouai/geminidock/actions/workflows/ci.yml/badge.svg" alt="macOS CI" />
  </a>
  <a href="./CHANGELOG.md">
    <img src="https://img.shields.io/badge/Version-v1.4.0-1a1a17?style=flat-square" alt="Version v1.4.0" />
  </a>
  <a href="./docs/setup.md">
    <img src="https://img.shields.io/badge/macOS-15%2B%20%C2%B7%20Apple%20Silicon-4e4d49?style=flat-square" alt="macOS 15+ Apple Silicon" />
  </a>
  <a href="./docs/setup.md">
    <img src="https://img.shields.io/badge/Python-3.9%2B%20%C2%B7%20Zero%20Deps-4e4d49?style=flat-square" alt="Python 3.9+ Zero Deps" />
  </a>
  <a href="https://github.com/hejingzhouai/geminidock/stargazers">
    <img src="https://img.shields.io/github/stars/hejingzhouai/geminidock?style=flat-square&color=2563eb" alt="GitHub Stars" />
  </a>
  <a href="./LICENSE">
    <img src="https://img.shields.io/github/license/hejingzhouai/geminidock?style=flat-square&color=1a1a17" alt="MIT License" />
  </a>
</p>

</div>

---

**GeminiDock** is an MIT-licensed local subagent bridge for **Antigravity**, **Codex (CLI & ChatGPT Desktop)**, **Claude Code**, **Cursor**, and **OpenClaw**. It never intercepts traffic, extracts cookies/tokens, or proxies third-party APIs — it strictly uses macOS Accessibility APIs (`AXUIElement`) with a pre-warmed **reusable conversation pool** to delegate coding, unit tests, documentation, and repo research to your locally signed-in `/Applications/Gemini.app` and collect `<project>/.gemini-task/<id>/result.md` without stealing focus or touching your clipboard.

> [!IMPORTANT]
> **Platform Requirements**: Because Google's official `/Applications/Gemini.app` is `arm64`-only on macOS 15+, the core bridge **requires Apple Silicon (M1–M4+) and macOS 15 (Sequoia)+**. Intel Macs and Windows are not supported for `Gemini.app` dispatch (Windows users can look at Gemini Web workflows like [GemLatch](https://github.com/DicSeek/gemlatch)). The optional [Colab GPU extension](./docs/colab-mcp.md) does not require `Gemini.app` and works on Intel Macs and Linux as well.

---

## Why GeminiDock

- **Zero-Popup Background Pool & Model Switching** — Native Swift helper (`ax_helper.swift`) dispatches into pre-warmed conversations without `AXRaise`, `activate`, or `ConnectedFolderNSMenu` popups; supports `--model` / `GEMINI_APP_DEFAULT_MODEL` / MCP `model` via `AXMenuBar` ("Next Model") silently in the background.
- **Concurrent Non-Blocking stdio MCP** — Zero-dependency `mcp_server.py` supports `background=true`, `wait_seconds` (hands off as `running` before 3-minute client RPC timeouts without killing the task), `timeout_min`, and `status(task_id=...)`; worker-threaded dispatch keeps `status` and `ping` responsive on the same stdio connection.
- **Anti-Cross-Talk Guardrails & Multi-Account Isolation** — Atomic `dispatch.lock` lease with live PID ownership, real-time busy/`stop_button` checks, canonical mount-path disambiguation with automatic dirty-slot disqualification, and active-account resolution via `account_config` (`user1`/`user2`/`user3`).
- **Draft Safety, No Duplicate Sends & Graceful Stop** — Skips 20h proactive restarts when an unsent composer draft exists (backs up `0600` before forced slow-app restarts), tags unconfirmed submits with `MAYBE_SENT` to prevent duplicate dispatches, bounds `pool_all_busy` retries with backoff, and stops immediately if you manually quit `Gemini.app`.
- **Zero-Dependency macOS Compatibility** — Runs on stock `/usr/bin/python3` (3.9+) or Homebrew Python while skipping stale Intel interpreters, compiles `gemini-ax-helper` locally with `swiftc` to avoid Gatekeeper prompts, supports English & Simplified Chinese Gemini UIs, and ships `setup-agent.sh` + `doctor.sh`.
- **Optional Headless Colab GPU & Local Gateway Extensions** — One-click `setup-colab.sh` installs official `google-colab-cli` (headless GPU/TPU mode — zero browser tabs after a one-time Keychain login) alongside `googlecolab/colab-mcp` (browser notebook mode) behind a unified concurrent MCP bridge (`colab_mcp_bridge.py`); `setup-mcp.sh` deploys a schema-sanitized 17-tool `desktop-commander` loopback gateway.

---

## Quick Start

```bash
# 1. Clone and install (Apple Silicon + macOS 15+, builds Swift AX helper locally)
git clone https://github.com/hejingzhouai/geminidock.git
cd geminidock
bash install.sh --add-path

# 2. Wire up Antigravity / Codex / Claude Code / Cursor idempotently (.bak backups created)
bash scripts/setup-agent.sh --agent all

# 3. Grant Accessibility permission in System Settings -> Privacy & Security -> Accessibility
#    (On macOS 27.3+, app-scoped System & App Protection Override grants limited to Gemini.app are supported)
#    Add ~/.local/share/geminidock/gemini-ax-helper AND your host app(s):
#    Antigravity.app / ChatGPT.app (Codex) / Cursor.app / Terminal / Warp / iTerm2
#    (If a host app was updated, remove with '-' and re-add with '+')

# 4. Add your parent folder (e.g. ~/projects) in Gemini App Settings -> Tasks -> Connected Folders,
#    then pre-warm 2 reusable slots and verify:
geminidock prepare-pool --dir ~/projects --count 2
bash scripts/doctor.sh
```

Restart your host app (`⌘Q` and reopen) to load the `gemini-app` MCP tools (`dispatch`, `followup`, `status`).

### Optional: Google Colab Headless GPU Extension (`google-colab-cli` + `colab-mcp`)

```bash
bash setup-colab.sh
colab whoami   # One-time OAuth login saved to macOS Keychain; 100% headless thereafter
```

Installs isolated `uv` Python 3.13 runtimes for official [google-colab-cli](https://github.com/googlecolab/google-colab-cli) (headless `colab_gpu_run`, `colab_session_new/exec/stop`, `colab_file_op` for T4/L4/A100/H100/TPU) and [colab-mcp](https://github.com/googlecolab/colab-mcp) (browser `.ipynb` editing) behind `colab_mcp_bridge.py`. For compute/ML jobs only — do not use Colab to host public LLM reverse proxies. See [docs/colab-mcp.md](./docs/colab-mcp.md).

---

## Repository Structure

```text
geminidock/
├── gemini-app-run          # Main CLI scheduler (fair lock, pool, anti-cross-talk, draft safety)
├── ax_helper.swift         # Native Swift AXUIElement helper (zero-popup dispatch & model switch)
├── mcp_server.py           # Concurrent non-blocking stdio MCP server (zero dependencies)
├── colab_mcp_bridge.py     # Dual-mode Colab MCP bridge (headless google-colab-cli + browser colab-mcp)
├── run_status.py           # Task status aggregation & terminal renderer
├── install.sh              # Local build & install script (Apple Silicon / macOS 15+ check)
├── setup-colab.sh          # Optional Google Colab GPU extension installer
├── setup-mcp.sh            # Optional desktop-commander loopback gateway installer
├── uninstall.sh            # Clean uninstaller (--dry-run / --all)
├── scripts/                # setup-agent.sh & doctor.sh (25-point diagnostics)
├── skills/                 # gemini-app & colab-gpu Agent Skills
├── docs/                   # Setup, host agents, Colab GPU, network gateway & CLI/MCP reference
├── examples/               # Brief template & host MCP config examples
└── test_*.py               # 104 zero-dependency unit tests (stock Python 3.9+ verified)
```

---

## Local Development & Verification

```bash
swiftc -O -framework Cocoa -framework ApplicationServices ax_helper.swift -o gemini-ax-helper
/usr/bin/python3 -m unittest test_colab_mcp_bridge.py test_mcp_server.py test_gemini_app_run.py
bash install.sh --dry-run && bash setup-colab.sh --dry-run
bash scripts/doctor.sh
```

---

## Documentation

- [README.md](./README.md) — Simplified Chinese full guide (default, with risk notes, model split table & FAQ)
- [docs/setup.md](./docs/setup.md) — macOS installation, Gatekeeper, TCC permission matrix & uninstall
- [docs/agents.md](./docs/agents.md) — Antigravity, Codex, Claude Code & Cursor integration guide
- [docs/colab-mcp.md](./docs/colab-mcp.md) — Google Colab GPU compute extension (`colab-mcp` + universal bridge)
- [docs/network-mcp.md](./docs/network-mcp.md) — Web access, `desktop-commander` loopback gateway & Gemini v1.153+ notes
- [docs/reference.md](./docs/reference.md) — Full CLI commands, exit codes, env vars, MCP schema & zero-popup design
- [CHANGELOG.md](./CHANGELOG.md) — Release history

---

## Star History

<a href="https://www.star-history.com/#hejingzhouai/geminidock&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=hejingzhouai/geminidock&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=hejingzhouai/geminidock&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=hejingzhouai/geminidock&type=Date" />
  </picture>
</a>

---

## License

Released under the [MIT License](./LICENSE).
