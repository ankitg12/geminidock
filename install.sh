#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
SKIP_CHECK=0
NO_COMPILE=0
ADD_PATH=0
INSTALL_DIR="${GEMINIDOCK_DIR:-${GEMINI_APP_KIT_DIR:-$HOME/.local/share/geminidock}}"

usage() {
  cat <<'EOF'
用法 / Usage: bash install.sh [OPTIONS]

将 GeminiDock 安装到 ~/.local/share/geminidock，并创建 ~/.local/bin/geminidock 与 ~/.local/bin/gemini-app-run 软链。
运行前提：Apple Silicon Mac (arm64) + macOS 15 (Sequoia)+ + /Applications/Gemini.app，兼容系统自带 Python 3.9+。

选项 / Options:
  --dry-run        仅演练并打印将执行的操作，不写入磁盘、不触碰 Gemini.app
  --skip-check     安装结束后跳过 gemini-app-run check 自检
  --no-compile     即使检测到 swiftc 也跳过重编（仅限 arm64）
  --add-path       若 ~/.local/bin 不在 PATH 中，自动追加到当前 shell 配置文件
  --prefix <dir>   自定义安装目录（默认 ~/.local/share/geminidock）
  -h, --help       显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --skip-check) SKIP_CHECK=1; shift ;;
    --no-compile) NO_COMPILE=1; shift ;;
    --add-path) ADD_PATH=1; shift ;;
    --prefix)
      if [[ $# -lt 2 ]]; then
        echo "错误：--prefix 需要指定目录路径" >&2
        exit 2
      fi
      INSTALL_DIR="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "未知参数: $1（使用 --help 查看用法）" >&2
      exit 2
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
BIN_LINK="$BIN_DIR/gemini-app-run"
DOCK_LINK="$BIN_DIR/geminidock"

echo "=== GeminiDock 安装 ==="

# 1. 系统与架构检查（macOS 15+ & Apple Silicon arm64，对齐官方 Gemini.app 最低要求）
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
MACOS_VER="$(sw_vers -productVersion 2>/dev/null || echo 'unknown')"
MACOS_MAJOR="${MACOS_VER%%.*}"

if [[ "$OS_NAME" != "Darwin" ]]; then
  echo "错误：本工具仅支持 macOS（当前: ${OS_NAME}）" >&2
  exit 1
fi
if [[ "$ARCH_NAME" != "arm64" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] 警告：检测到非 Apple Silicon 架构 (${ARCH_NAME})。官方 /Applications/Gemini.app 仅支持 Apple Silicon (M 系列芯片)，不支持 Intel Mac。"
  else
    echo "错误：检测到非 Apple Silicon 架构 (${ARCH_NAME})。" >&2
    echo "官方 /Applications/Gemini.app 仅支持 Apple Silicon (M1/M2/M3/M4+)，不支持 Intel x86 Mac。" >&2
    exit 1
  fi
fi
if [[ "$MACOS_MAJOR" =~ ^[0-9]+$ && "$MACOS_MAJOR" -lt 15 ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] 警告：当前 macOS ${MACOS_VER} 低于 15.0，官方 /Applications/Gemini.app 最低要求 macOS 15 (Sequoia)。"
  else
    echo "错误：当前 macOS 版本为 ${MACOS_VER}，官方 /Applications/Gemini.app 最低要求 macOS 15 (Sequoia) 及以上。" >&2
    exit 1
  fi
fi
echo "✓ 检测到 macOS ${MACOS_VER} (${ARCH_NAME})"

resolve_python3() {
  for p in "/opt/homebrew/bin/python3" "/usr/local/bin/python3" "$(command -v python3 2>/dev/null || true)" "/usr/bin/python3"; do
    if [[ -n "$p" && -x "$p" ]] && "${p}" --version >/dev/null 2>&1; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

PYTHON_BIN="$(resolve_python3 || true)"
if [[ -z "$PYTHON_BIN" ]]; then
  echo "错误：未检测到可运行的 python3。请安装 Xcode Command Line Tools（xcode-select --install）或 Homebrew Python。" >&2
  exit 1
fi
PY_VER="$("$PYTHON_BIN" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}")' 2>/dev/null || echo 'unknown')"
echo "✓ 检测到 Python ${PY_VER} (${PYTHON_BIN})"

if [[ ! -d "/Applications/Gemini.app" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] 提示：未检测到 /Applications/Gemini.app（正式使用前请安装 Gemini 桌面版）。"
  else
    echo "错误：未找到 /Applications/Gemini.app，请先安装并登录 Gemini 桌面版。" >&2
    exit 1
  fi
else
  GEMINI_VER="$(defaults read /Applications/Gemini.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo 'unknown')"
  echo "✓ 已检测到 /Applications/Gemini.app (v${GEMINI_VER})"
fi

# 2. 复制核心文件与脚本到 $INSTALL_DIR
FILES_TO_COPY=(
  "gemini-app-run"
  "ax_helper.swift"
  "run_status.py"
  "mcp_server.py"
  "colab_mcp_bridge.py"
  "setup-mcp.sh"
  "setup-colab.sh"
  "install.sh"
  "uninstall.sh"
  "README.md"
  "README.en.md"
  "README.txt"
  "MAIN-USE.md"
  "AGENTS-snippet.md"
  "LICENSE"
)

SCRIPT_REAL="$(cd "$SCRIPT_DIR" && pwd -P)"
SAME_DIR=0
if [[ -d "$INSTALL_DIR" ]]; then
  INSTALL_REAL="$(cd "$INSTALL_DIR" && pwd -P)"
  if [[ "$SCRIPT_REAL" == "$INSTALL_REAL" ]]; then
    SAME_DIR=1
  fi
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "[dry-run] 将创建目录: $INSTALL_DIR 和 $BIN_DIR"
  if [[ "$SAME_DIR" -eq 1 ]]; then
    echo "[dry-run] 检测到在安装目录内原地运行，将跳过文件复制并直接检查权限与编译"
  else
    echo "[dry-run] 将复制核心文件、skills/ 与 scripts/ 到: $INSTALL_DIR"
  fi
else
  mkdir -p "$INSTALL_DIR" "$BIN_DIR"
  INSTALL_REAL="$(cd "$INSTALL_DIR" && pwd -P)"
  if [[ "$SCRIPT_REAL" == "$INSTALL_REAL" ]]; then
    SAME_DIR=1
  fi
  if [[ "$SAME_DIR" -eq 1 ]]; then
    echo "检测到在安装目录内原地运行，跳过文件复制（保留现有文件与子目录）"
  else
    for f in "${FILES_TO_COPY[@]}"; do
      if [[ -e "$SCRIPT_DIR/$f" ]]; then
        cp -f "$SCRIPT_DIR/$f" "$INSTALL_DIR/$f"
      fi
    done
    for d in skills scripts examples docs; do
      if [[ -d "$SCRIPT_DIR/$d" ]]; then
        rm -rf "$INSTALL_DIR/$d"
        cp -R "$SCRIPT_DIR/$d" "$INSTALL_DIR/$d"
      fi
    done
  fi
  chmod +x "$INSTALL_DIR/gemini-app-run"
  [[ -f "$INSTALL_DIR/setup-mcp.sh" ]] && chmod +x "$INSTALL_DIR/setup-mcp.sh"
  [[ -f "$INSTALL_DIR/setup-colab.sh" ]] && chmod +x "$INSTALL_DIR/setup-colab.sh"
  [[ -f "$INSTALL_DIR/install.sh" ]] && chmod +x "$INSTALL_DIR/install.sh"
  [[ -f "$INSTALL_DIR/uninstall.sh" ]] && chmod +x "$INSTALL_DIR/uninstall.sh"
  [[ -f "$INSTALL_DIR/mcp_server.py" ]] && chmod +x "$INSTALL_DIR/mcp_server.py"
  [[ -f "$INSTALL_DIR/colab_mcp_bridge.py" ]] && chmod +x "$INSTALL_DIR/colab_mcp_bridge.py"
  if [[ -d "$INSTALL_DIR/scripts" ]]; then
    chmod +x "$INSTALL_DIR/scripts/"*.sh 2>/dev/null || true
  fi
fi

# 3. 编译或复用 gemini-ax-helper（原子替换，避免继承下载包的 Gatekeeper com.apple.quarantine 属性）
HAS_SWIFTC=0
if command -v swiftc >/dev/null 2>&1; then
  HAS_SWIFTC=1
fi

if [[ "$HAS_SWIFTC" -eq 1 && "$NO_COMPILE" -eq 0 ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] 检测到 swiftc，将从 ax_helper.swift 为 ${ARCH_NAME} 干净编译 $INSTALL_DIR/gemini-ax-helper（无隔离标记）"
  else
    echo "检测到 swiftc，正在为 ${ARCH_NAME} 从源码编译 gemini-ax-helper..."
    TMP_HELPER="$INSTALL_DIR/.gemini-ax-helper.tmp.$$"
    rm -f "$TMP_HELPER"
    swiftc -O -framework Cocoa -framework ApplicationServices \
      "$INSTALL_DIR/ax_helper.swift" -o "$TMP_HELPER"
    chmod +x "$TMP_HELPER"
    rm -f "$INSTALL_DIR/gemini-ax-helper"
    mv -f "$TMP_HELPER" "$INSTALL_DIR/gemini-ax-helper"
    echo "✓ gemini-ax-helper (${ARCH_NAME}) 编译完成（本机干净构建，无 Gatekeeper 拦截）"
  fi
else
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] 未检测到 swiftc 或指定 --no-compile，将复用预编译的 arm64 gemini-ax-helper"
  else
    if [[ ! -f "$SCRIPT_DIR/gemini-ax-helper" ]]; then
      echo "错误：未检测到 swiftc 且目录中不存在预编译 gemini-ax-helper。请运行 xcode-select --install 后重试。" >&2
      exit 1
    fi
    if [[ "$SAME_DIR" -eq 0 ]]; then
      rm -f "$INSTALL_DIR/gemini-ax-helper"
      cp "$SCRIPT_DIR/gemini-ax-helper" "$INSTALL_DIR/gemini-ax-helper"
    fi
    chmod +x "$INSTALL_DIR/gemini-ax-helper"
    echo "未检测到 swiftc 或已跳过编译，已复用预编译的 gemini-ax-helper (arm64)"
    if xattr -p com.apple.quarantine "$INSTALL_DIR/gemini-ax-helper" >/dev/null 2>&1; then
      echo "提示：检测到预编译二进制带有 macOS 下载隔离标记（可能弹出「Apple 无法验证」拦截）。"
      echo "      推荐安装 Xcode Command Line Tools（xcode-select --install）后重新运行 bash install.sh 本机编译。"
    fi
  fi
fi

# 4. 创建软链 ~/.local/bin/gemini-app-run 并检测 PATH
detect_shell_rc() {
  local sh_name
  sh_name="$(basename "${SHELL:-/bin/zsh}")"
  case "$sh_name" in
    zsh) echo "$HOME/.zshrc" ;;
    bash)
      if [[ -f "$HOME/.bash_profile" ]]; then
        echo "$HOME/.bash_profile"
      else
        echo "$HOME/.bashrc"
      fi
      ;;
    fish) echo "$HOME/.config/fish/config.fish" ;;
    *) echo "$HOME/.profile" ;;
  esac
}

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "[dry-run] 将创建软链: $DOCK_LINK 与 $BIN_LINK -> $INSTALL_DIR/gemini-app-run"
  echo "[dry-run] 验证命令行入口: $SCRIPT_DIR/gemini-app-run --help"
  "$SCRIPT_DIR/gemini-app-run" --help >/dev/null
  echo "✓ [dry-run] gemini-app-run --help 正常"
else
  ln -sf "$INSTALL_DIR/gemini-app-run" "$BIN_LINK"
  ln -sf "$INSTALL_DIR/gemini-app-run" "$DOCK_LINK"
  echo "✓ 已安装命令软链: $DOCK_LINK 与 $BIN_LINK -> $INSTALL_DIR/gemini-app-run"
  if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    SHELL_RC="$(detect_shell_rc)"
    SH_NAME="$(basename "${SHELL:-/bin/zsh}")"
    if [[ "$SH_NAME" == "fish" ]]; then
      PATH_LINE='fish_add_path $HOME/.local/bin'
    else
      PATH_LINE='export PATH="$HOME/.local/bin:$PATH"'
    fi
    if [[ "$ADD_PATH" -eq 1 ]]; then
      mkdir -p "$(dirname "$SHELL_RC")"
      if ! grep -Fq "$BIN_DIR" "$SHELL_RC" 2>/dev/null && ! grep -Fq '.local/bin' "$SHELL_RC" 2>/dev/null; then
        printf '\n# GeminiDock\n%s\n' "$PATH_LINE" >> "$SHELL_RC"
        echo "✓ 已将 ~/.local/bin 写入 ${SHELL_RC}（重启终端或执行 source ${SHELL_RC} 生效）"
      fi
    else
      echo ""
      echo "提示：${BIN_DIR} 当前不在 PATH 中，请将下面这行加入 ${SHELL_RC}（或加 --add-path 重跑）："
      echo "  $PATH_LINE"
    fi
  fi
fi

# 5. 引导下一步配置
echo ""
echo "=== 下一步配置（首次使用必看） ==="
echo "1. 一键接入宿主 Agent（Antigravity / Codex / Claude Code / Cursor）："
echo "   bash $INSTALL_DIR/scripts/setup-agent.sh --agent antigravity"
echo "   bash $INSTALL_DIR/scripts/setup-agent.sh --agent codex"
echo "   # 或一次性配置全部已检测到的宿主："
echo "   bash $INSTALL_DIR/scripts/setup-agent.sh --agent all"
echo ""
echo "2. 开启 macOS 辅助功能权限（系统设置 → 隐私与安全性 → 辅助功能；macOS 27.3+ 亦可在「系统与 App 保护覆盖」中仅限定授权给 Gemini.app）："
echo "   勾选你的宿主应用（Antigravity / ChatGPT(Codex) / Warp / Terminal / iTerm2 / VS Code / Cursor）"
echo "   以及 $INSTALL_DIR/gemini-ax-helper"
echo "   小技巧：若宿主应用曾更新过版本，请先选中点「-」删除再重新添加。"
echo ""
echo "3. 在 Gemini App「设置 → 任务 → 关联的文件夹」添加你的项目父目录（如 ~/projects 或 ~/work），然后预建槽位："
echo "   gemini-app-run prepare-pool --dir ~/projects --count 2"
echo "   bash $INSTALL_DIR/scripts/doctor.sh"
echo ""

if [[ "$DRY_RUN" -eq 0 && "$SKIP_CHECK" -eq 0 ]]; then
  echo "4. 正在运行快速自检 (gemini-app-run check)..."
  set +e
  "$BIN_LINK" check
  CHECK_RC=$?
  set -e
  if [[ "${CHECK_RC}" -ne 0 ]]; then
    echo ""
    echo "提示：check 返回退出码 ${CHECK_RC}（首次安装通常尚未开启辅助功能权限或未连接父目录，按上面第 2、3 步完成后再跑 doctor.sh 即可）。"
  fi
fi

echo ""
echo "安装流程结束。"
