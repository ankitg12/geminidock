#!/usr/bin/env bash
set -euo pipefail

INSTALL_DIR="${GEMINIDOCK_DIR:-${GEMINI_APP_KIT_DIR:-$HOME/.local/share/geminidock}}"
PORT="${GEMINI_APP_DC_PORT:-18765}"
PASS=0
WARN=0
FAIL=0

ok()   { PASS=$((PASS+1)); printf "  [OK]   %s\n" "$1"; }
warn() { WARN=$((WARN+1)); printf "  [WARN] %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); printf "  [FAIL] %s\n" "$1"; }
info() { printf "  [INFO] %s\n" "$1"; }

echo "================================================================"
echo "  GeminiDock 环境检查 (doctor)"
echo "================================================================"

echo ""
echo "1. 系统与运行环境"
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
if [[ "$OS_NAME" == "Darwin" ]]; then
  MACOS_VER="$(sw_vers -productVersion 2>/dev/null || echo 'unknown')"
  MACOS_MAJOR="${MACOS_VER%%.*}"
  if [[ "$ARCH_NAME" != "arm64" ]]; then
    fail "检测到 Intel (${ARCH_NAME}) Mac：官方 /Applications/Gemini.app 仅支持 Apple Silicon (arm64)"
  elif [[ "$MACOS_MAJOR" =~ ^[0-9]+$ && "$MACOS_MAJOR" -lt 15 ]]; then
    fail "当前 macOS ${MACOS_VER} 低于 15.0：官方 /Applications/Gemini.app 最低要求 macOS 15 (Sequoia)"
  else
    ok "macOS ${MACOS_VER} (${ARCH_NAME})"
  fi
else
  fail "非 macOS 系统 (${OS_NAME})"
fi

if command -v python3 >/dev/null 2>&1; then
  PY_BIN="$(command -v python3)"
  PY_VER="$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}.{sys.version_info.micro}")')"
  ok "Python ${PY_VER} (${PY_BIN})"
else
  fail "未找到 python3"
fi

if command -v swiftc >/dev/null 2>&1; then
  ok "swiftc 可用 ($(swiftc --version 2>&1 | head -n 1))"
else
  warn "未检测到 swiftc（建议运行 xcode-select --install 以便本机编译避开 Gatekeeper 拦截）"
fi

echo ""
echo "2. 安装目录与二进制完整性"
if [[ -x "$INSTALL_DIR/gemini-app-run" ]]; then
  ok "主入口就绪: $INSTALL_DIR/gemini-app-run"
else
  fail "未安装 $INSTALL_DIR/gemini-app-run（请先运行 bash install.sh）"
fi

if [[ -L "$HOME/.local/bin/geminidock" && -L "$HOME/.local/bin/gemini-app-run" ]]; then
  ok "CLI 软链就绪: geminidock & gemini-app-run (~/.local/bin)"
elif [[ -L "$HOME/.local/bin/gemini-app-run" ]]; then
  ok "CLI 软链就绪: $HOME/.local/bin/gemini-app-run"
else
  warn "缺少软链 $HOME/.local/bin/geminidock / gemini-app-run"
fi

if [[ ":$PATH:" == *":$HOME/.local/bin:"* ]]; then
  ok "\$HOME/.local/bin 已在 PATH 中"
else
  warn "\$HOME/.local/bin 不在当前 PATH 中"
fi

HELPER_BIN="$INSTALL_DIR/gemini-ax-helper"
if [[ -x "$HELPER_BIN" ]]; then
  ARCHS="$(lipo -archs "$HELPER_BIN" 2>/dev/null || echo 'unknown')"
  if [[ "$ARCHS" == *"$ARCH_NAME"* ]]; then
    ok "gemini-ax-helper 架构匹配 (${ARCHS})"
  else
    fail "gemini-ax-helper 架构 (${ARCHS}) 与当前 Mac (${ARCH_NAME}) 不匹配，请运行 bash install.sh 重编"
  fi
  if xattr -p com.apple.quarantine "$HELPER_BIN" >/dev/null 2>&1; then
    warn "gemini-ax-helper 带有 com.apple.quarantine 隔离标记，可能触发 Gatekeeper 拦截（建议用 swiftc 重跑 bash install.sh）"
  else
    ok "gemini-ax-helper 无 Gatekeeper 隔离标记"
  fi
else
  fail "缺少 $HELPER_BIN"
fi

echo ""
echo "3. Gemini.app 状态"
if [[ -d "/Applications/Gemini.app" ]]; then
  GVER="$(defaults read /Applications/Gemini.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo 'unknown')"
  ok "/Applications/Gemini.app 已安装 (v${GVER})"
  if pgrep -x "Gemini" >/dev/null 2>&1; then
    ok "Gemini.app 正在运行"
  else
    warn "Gemini.app 当前未运行（首次派活会自动后台拉起，也可手动先打开）"
  fi
else
  fail "未找到 /Applications/Gemini.app"
fi

echo ""
echo "4. macOS 辅助功能权限 (TCC) 与宿主进程识别"
HOST_CHAIN=""
p=$$
while [[ "$p" -gt 1 ]] 2>/dev/null; do
  comm="$(ps -o comm= -p "$p" 2>/dev/null | sed 's/^[[:space:]]*//' || true)"
  if [[ "$comm" == *".app/"* ]]; then
    app_name="$(echo "$comm" | sed -E 's#.*/([^/]+\.app)/.*#\1#')"
    HOST_CHAIN="$app_name"
  fi
  p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ' || echo 1)"
done
if [[ -n "$HOST_CHAIN" ]]; then
  ok "检测到当前宿主应用: ${HOST_CHAIN}"
fi

if [[ -x "$HELPER_BIN" ]]; then
  set +e
  CHECK_OUT="$("$INSTALL_DIR/gemini-app-run" check 2>&1)"
  CHECK_RC=$?
  set -e
  if [[ "${CHECK_RC}" -eq 0 ]]; then
    ok "辅助功能权限与 Gemini.app 状态自检通过"
  else
    fail "gemini-app-run check 返回退出码 ${CHECK_RC}"
    echo "         详情: $(echo "$CHECK_OUT" | head -n 2 | tr '\n' ' ')"
    if [[ "${CHECK_RC}" -eq 10 ]]; then
      echo "         修复：打开「系统设置 → 隐私与安全性 → 辅助功能」，勾选 ${HOST_CHAIN:-当前终端/宿主应用} 与 $HELPER_BIN"
      echo "               macOS 27.3+ 请同时检查「系统与 App 保护覆盖」分组（支持仅限定授权给 Gemini.app）。"
      echo "               若应用曾升级版本且开关已亮，请先「-」删除后重新「+」添加。"
    fi
  fi
fi

echo ""
echo "5. 已连接文件夹与会话复用池"
if [[ -x "$HELPER_BIN" ]]; then
  MOUNT_JSON="$("$HELPER_BIN" resolve-mount --dir "$HOME" 2>/dev/null || true)"
  python3 - "$MOUNT_JSON" <<'PY' || true
import json, sys
try:
    d = json.loads(sys.argv[1])
except Exception:
    print("  [WARN] 无法解析 Gemini.app 已连接文件夹")
    sys.exit(0)
folders = d.get("connected_folders") or []
alias = d.get("active_user_alias") or ""
acct_tag = f"（账号 {alias}）" if alias else ""
if folders:
    print(f"  [OK]   Gemini.app{acct_tag} 已连接 {len(folders)} 个目录: {', '.join(folders)}")
else:
    print(f"  [WARN] Gemini.app{acct_tag} 尚未连接任何项目父目录（请在 Gemini App「设置 → 任务 → 关联的文件夹」添加）")
PY
fi

if [[ -x "$INSTALL_DIR/gemini-app-run" ]]; then
  POOL_OUT="$("$INSTALL_DIR/gemini-app-run" pool-status 2>&1 || true)"
  if [[ "$POOL_OUT" == *"状态=idle"* ]]; then
    IDLE_CNT="$(echo "$POOL_OUT" | grep -c "状态=idle" || true)"
    ok "会话复用池存在 ${IDLE_CNT} 个空闲槽位"
  else
    warn "会话复用池暂无空闲槽位（运行 gemini-app-run prepare-pool --dir <已连父目录> --count 2）"
  fi
fi

echo ""
echo "6. 宿主 Agent 集成与 MCP 握手实测"
if [[ -f "$HOME/.gemini/config/mcp_config.json" ]] && grep -q '"gemini-app"' "$HOME/.gemini/config/mcp_config.json"; then
  ok "Antigravity MCP 已配置 (~/.gemini/config/mcp_config.json)"
else
  warn "Antigravity MCP 未配置（运行 bash scripts/setup-agent.sh --agent antigravity）"
fi

if [[ -f "$HOME/.agents/skills/gemini-app/SKILL.md" ]]; then
  ok "通用 Skill 已安装 (~/.agents/skills/gemini-app/SKILL.md)"
else
  warn "通用 Skill 未安装"
fi

if [[ -d "$HOME/.gemini/config/skills/gemini-app" ]]; then
  warn "检测到 ~/.gemini/config/skills/gemini-app（可能导致 Gemini App 误读，建议移至 ~/.agents/skills/gemini-app）"
fi

if [[ -f "$HOME/.codex/config.toml" ]] && grep -q '\[mcp_servers\.gemini-app\]' "$HOME/.codex/config.toml"; then
  ok "Codex MCP 已配置 (~/.codex/config.toml)"
else
  warn "Codex MCP 未配置（运行 bash scripts/setup-agent.sh --agent codex）"
fi

if [[ -f "$INSTALL_DIR/mcp_server.py" ]]; then
  set +e
  MCP_TEST="$(python3 - "$INSTALL_DIR/mcp_server.py" <<'PY' 2>&1
import json, subprocess, sys
reqs = [
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"doctor","version":"1.0"}}},
    {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}},
]
p = subprocess.run([sys.executable, sys.argv[1]], input="\n".join(json.dumps(r) for r in reqs)+"\n", text=True, capture_output=True, timeout=10)
if p.returncode != 0:
    print(p.stderr.strip()); sys.exit(1)
resps = [json.loads(l) for l in p.stdout.strip().splitlines()]
tools = [t["name"] for t in resps[1]["result"]["tools"]]
print(",".join(tools))
PY
)"
  MCP_RC=$?
  set -e
  if [[ "${MCP_RC}" -eq 0 ]]; then
    ok "mcp_server.py stdio 握手通过，暴露工具: ${MCP_TEST}"
  else
    fail "mcp_server.py 握手失败: ${MCP_TEST}"
  fi
fi

echo ""
echo "7. 可选联网网关 (desktop-commander)"
if launchctl list "com.gemini-app.mcp-gateway" >/dev/null 2>&1; then
  ok "LaunchAgent com.gemini-app.mcp-gateway 运行中"
  KEY_FILE="$INSTALL_DIR/mcp-gateway/apikey"
  if [[ -f "$KEY_FILE" ]]; then
    KEY="$(tr -d '\r\n' < "$KEY_FILE")"
    if python3 - "$PORT" "$KEY" <<'PY' >/dev/null 2>&1
import json, sys, urllib.request
req = urllib.request.Request(
    f"http://127.0.0.1:{sys.argv[1]}/mcp",
    data=json.dumps({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"doctor","version":"1.0"}}}).encode(),
    headers={"Authorization": f"Bearer {sys.argv[2]}", "Content-Type": "application/json", "Accept": "application/json, text/event-stream"},
    method="POST",
)
with urllib.request.urlopen(req, timeout=5) as r:
    assert r.status == 200
PY
    then
      ok "desktop-commander HTTP 网关 127.0.0.1:${PORT}/mcp 握手通过 (HTTP 200)"
    else
      warn "desktop-commander 网关端口 127.0.0.1:${PORT} 未响应 HTTP 200"
    fi
  fi
  if [[ -x "$INSTALL_DIR/mcp-gateway/dc-bridge.sh" ]]; then
    ok "Gemini App 本地 MCP stdio 桥接就绪: $INSTALL_DIR/mcp-gateway/dc-bridge.sh"
  fi
else
  warn "未安装可选 desktop-commander 网关（如需宿主机联网命令可运行 bash setup-mcp.sh）"
fi

echo ""
echo "8. 可选 Colab GPU 扩展 (无头 google-colab-cli + 浏览器 colab-mcp)"
COLAB_CLI="$INSTALL_DIR/colab-mcp/.cli-venv/bin/colab"
COLAB_BIN="$INSTALL_DIR/colab-mcp/.venv/bin/colab-mcp"
COLAB_BRIDGE="$INSTALL_DIR/colab_mcp_bridge.py"
if [[ ( -x "$COLAB_CLI" || -x "$COLAB_BIN" ) && -f "$COLAB_BRIDGE" ]]; then
  if [[ -x "$COLAB_CLI" ]]; then
    CLI_VER="$("$COLAB_CLI" version 2>/dev/null | head -n 1 || echo 'ok')"
    ok "无头 google-colab-cli 运行时就绪: $COLAB_CLI (${CLI_VER})"
  else
    warn "未安装无头 google-colab-cli（运行 bash setup-colab.sh 升级即可启用无头 GPU 模式）"
  fi
  if [[ -x "$COLAB_BIN" ]]; then
    ok "浏览器版 colab-mcp 运行时就绪: $COLAB_BIN"
  fi
  if [[ -f "$HOME/.gemini/config/mcp_config.json" ]] && grep -q '"colab-mcp"' "$HOME/.gemini/config/mcp_config.json"; then
    ok "Antigravity colab-mcp 已配置"
  fi
  if [[ -f "$HOME/.codex/config.toml" ]] && grep -q '\[mcp_servers\.colab-mcp\]' "$HOME/.codex/config.toml"; then
    ok "Codex colab-mcp 已配置"
  fi
  if [[ -f "$HOME/.agents/skills/colab-gpu/SKILL.md" ]]; then
    ok "colab-gpu Skill 已安装 (~/.agents/skills/colab-gpu/SKILL.md)"
  fi
  set +e
  COLAB_TEST="$(python3 - "$COLAB_BRIDGE" "$COLAB_BIN" "$COLAB_CLI" <<'PY' 2>&1
import json, os, subprocess, sys
bridge, colab_bin, colab_cli = sys.argv[1], sys.argv[2], sys.argv[3]
env = os.environ.copy()
env["GEMINIDOCK_COLAB_MCP_BIN"] = colab_bin
env["GEMINIDOCK_COLAB_CLI_BIN"] = colab_cli
p = subprocess.Popen([sys.executable, bridge], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
try:
    def rpc(obj):
        p.stdin.write(json.dumps(obj) + "\n")
        p.stdin.flush()
        return json.loads(p.stdout.readline())
    rpc({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"doctor","version":"2.0"}}})
    p.stdin.write(json.dumps({"jsonrpc":"2.0","method":"notifications/initialized"}) + "\n")
    p.stdin.flush()
    r2 = rpc({"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}})
    tools = [t["name"] for t in r2["result"]["tools"]]
    r3 = rpc({"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"colab_headless_status","arguments":{}}})
    hs = json.loads(r3["result"]["content"][0]["text"])
    if os.access(colab_bin, os.X_OK):
        r4 = rpc({"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"colab_status","arguments":{}}})
        bs = json.loads(r4["result"]["content"][0]["text"])
        if not bs.get("upstream_running"):
            print(bs.get("error") or "upstream not running"); sys.exit(1)
    auth_flag = "AUTH_OK" if hs.get("authenticated") else "AUTH_NEEDED"
    print(f"{auth_flag}|{len(tools)}|{','.join(tools)}")
finally:
    p.terminate()
    try:
        p.wait(timeout=3)
    except Exception:
        p.kill()
PY
)"
  COLAB_RC=$?
  set -e
  if [[ "${COLAB_RC}" -eq 0 ]]; then
    AUTH_FLAG="${COLAB_TEST%%|*}"
    REST="${COLAB_TEST#*|}"
    TOOL_CNT="${REST%%|*}"
    ok "colab_mcp_bridge.py stdio 握手通过（暴露 ${TOOL_CNT} 个双模式工具）"
    if [[ "$AUTH_FLAG" == "AUTH_OK" ]]; then
      ok "无头 Colab CLI 已登录授权（可直接无头申请 GPU/TPU）"
    else
      info "无头 Colab CLI 尚未完成一次性登录（首次使用在终端跑一次 colab whoami 即可永久无头免登）"
    fi
  else
    fail "colab_mcp_bridge.py 握手失败: ${COLAB_TEST}"
  fi
else
  info "未安装可选 Colab GPU 扩展（如需将 GPU/Python 算力任务无头卸载到 Colab 可运行 bash setup-colab.sh）"
fi

echo ""
echo "================================================================"
echo "  体检汇总: PASS=${PASS}  WARN=${WARN}  FAIL=${FAIL}"
echo "================================================================"
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
exit 0
