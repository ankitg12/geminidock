# 技术参考手册（CLI / 退出码 / MCP / 零弹窗架构）

[← 返回中文 README](../README.md) | [English README](../README.en.md)

---

## 1. CLI 子命令一览（`gemini-app-run`）

```bash
# 派发新任务（阻塞等待 result.md 末行出现 DONE 或超时）
gemini-app-run --dir <项目目录> --brief <任务书.md> [--model <模型名>] [--timeout 15] [--poll 2] [--allow-folder-menu] [--allow-open-panel]

# 在已有 Gemini App 对话中追问续做
gemini-app-run --dir <项目目录> --conv-id <conv_id> --brief <追问.md> [--model <模型名>] [--timeout 15]

# 会话复用池与目录挂载管理
gemini-app-run prepare-pool --dir <父目录> [--count 2]
gemini-app-run pool-status
gemini-app-run pool-free --dir <项目目录> [--json]
gemini-app-run resolve-mount --dir <项目目录> [--json]
gemini-app-run setup-roots [父目录 ...]
gemini-app-run connect-folder --dir <父目录>

# 状态观测与排查
gemini-app-run status [--all]
gemini-app-run check
gemini-app-run dump
gemini-app-run dismiss-backup-prompt
```

### 配套脚本一览

```bash
bash install.sh [--dry-run] [--add-path] [--skip-check] [--no-compile] [--prefix <目录>]
bash scripts/setup-agent.sh --agent <antigravity|codex|claude|cursor|all> [--dry-run] [--no-agents-md]
bash scripts/doctor.sh
bash setup-mcp.sh [--port 18765] [--dry-run] [--uninstall]
bash setup-colab.sh [--agent <antigravity|codex|claude|cursor|all|none>] [--headless-only] [--upgrade] [--install-uv] [--dry-run] [--uninstall]
bash uninstall.sh [--dry-run] [--all]
```

---

## 2. 退出码对照表

| 退出码 | 含义 | 常见原因与处理 |
| :---: | :--- | :--- |
| `0` | 成功 | `result.md` 最后一条非空行为 `DONE`；stdout 末行打印 `result.md` 绝对路径 |
| `2` | 参数错误 | 缺少 `--dir` / `--brief` 或路径不存在 |
| `10` | 缺少辅助功能权限 | 在「系统设置 → 隐私与安全性 → 辅助功能」勾选宿主应用与 `gemini-ax-helper`（macOS 27.3+ 支持在「系统与 App 保护覆盖」中仅限定授权给 `Gemini.app`；升级过的应用先 `-` 删再 `+` 加） |
| `11` | Gemini.app 不可用 | 未安装 `/Applications/Gemini.app` 或无法打开主窗口 |
| `12` | 会话或任务模式异常 | 无法新建对话或切换任务模式 |
| `13` | 目录未连或无空闲槽位 | 在 Gemini App 添加父目录并运行 `gemini-app-run prepare-pool --dir <父目录> --count 2` |
| `14` | 发送提示词失败 | 后台写入 `AXValue` 或点击发送按钮失败 |
| `15` | 助手编译或运行失败 | 执行 `xcode-select --install` 后重跑 `bash install.sh` |
| `16` | 对话提前停顿无 `DONE` | 先读已生成的 `result.md`，拿到 `conv_id` 后用 `--conv-id` 追问续做 |
| `17` | 等待人工确认超时 | 检查对应 Gemini App 对话是否存在未自动放行的确认卡片 |
| `124` | 总超时 | 调大 `--timeout`，或读 `result.md` 后用 `--conv-id` 续跑 |
| `130` | 中断退出 | 收到 `SIGINT` / `SIGTERM` |

---

## 3. MCP Server 说明（`mcp_server.py`）

极简 JSON-RPC 2.0 stdio MCP 服务（`protocolVersion: "2024-11-05"`，兼容 Python 3.9+，零第三方依赖）。

### 暴露工具

1. **`dispatch`**
   - 必填：`dir`（目标项目绝对路径）、`brief_text`（任务书正文）
   - 可选：`timeout` / `timeout_min`（后台总超时，分钟，默认 `15`；`timeout_min` 优先）、`model`（指定模型名称，如 `Neon` / `Hydrogen`）、`background`（布尔值，设为 `true` 在 2.5s 快速健康探测后直接返回 `running`）、`wait_seconds`（同步等待上限，默认 `145` 秒、上限 `165` 秒；超时不杀进程，平滑转为 `running` 避免客户端 3 分钟 RPC 超时）
   - 返回 JSON 文本：完成时 `{ "status": "done", "task_id": "...", "result_path": "...", "conv_id": "...", "result": "..." }`；仍在运行返回 `{ "status": "running", "pid": ..., "task_id": "...", "conv_id": "...", "result_path": "...", "log_path": "..." }`
2. **`followup`**
   - 必填：`conv_id`（已有对话 ID）、`dir`（项目绝对路径）、`text`（追问内容）
   - 可选：`timeout` / `timeout_min`、`model`、`background`、`wait_seconds`（含义同 `dispatch`）
   - 返回结构同 `dispatch`
3. **`status`**
   - 可选：`all`（布尔值，默认 `false`）、`task_id`（指定任务 ID 或 PID，返回该任务结构化状态与最新 `result.md` 正文）
   - 说明：`mcp_server.py` 对 `tools/call` 采用并发工作线程分发，长时 `dispatch` / `followup` 等待期间同一 stdio 连接上的 `status` 与 `ping` 立即响应不阻塞。

---

## 4. 环境变量

| 变量名 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `GEMINIDOCK_DIR` | `~/.local/share/geminidock` | 安装根目录 |
| `GEMINI_APP_RUN_BIN` | `<脚本目录>/gemini-app-run` | 覆盖 `mcp_server.py` 调用的 CLI 路径 |
| `GEMINI_APP_RUN_STATE_DIR` | `/tmp/gemini-app-run-state` | 任务状态、派发公平锁（`dispatch.lock`）与槽位池（`conv_pool.json`）目录 |
| `GEMINI_APP_RUN_HELPER_BIN` | `<脚本目录>/gemini-ax-helper` | 覆盖原生 Swift 助手路径（测试用） |
| `GEMINI_APP_RUN_PLIST` | `~/Library/Preferences/com.google.GeminiMacOS.plist` | 覆盖 Gemini App 配置 plist 路径（测试用） |
| `GEMINI_APP_RUN_ACCOUNT_CONFIG` | `~/Library/Application Support/com.google.GeminiMacOS/account_config` | 覆盖 Gemini App 当前账号配置文件路径（多账号解析与测试用） |
| `GEMINI_APP_RUN_USER_ALIAS` | 自动从 `account_config` 读取 | 强制指定 Gemini App 账号别名（如 `user2`、`user3`），覆盖自动检测 |
| `GEMINI_APP_DEFAULT_MODEL` | 空（沿用界面当前模型） | 派发/追问时的默认模型名（如 `Neon`）；未传 `--model` 时生效，零弹窗自动切换 |
| `GEMINI_APP_RUN_PREPARE_IDLE_WAIT_SEC` | `25` | `prepare-pool` 建槽后等待初始化回复完成并进入空闲状态的最大秒数 |
| `GEMINI_APP_MAX_POOL_BUSY_RETRIES` | `3` | 派发遇 `pool_all_busy` 时的最大重试次数，超限即快速退出 `13` |
| `GEMINI_APP_POOL_BUSY_RETRY_WAIT_SECS` | `10` | 派发遇 `pool_all_busy` 时每次重试前的退避等待秒数（等待期间若手动关闭 Gemini.app 会立即中止） |
| `GEMINI_APP_RUN_ALLOW_OPEN_PANEL` | `0` | 设为 `1` 允许未连目录时回退系统文件选择框 |
| `GEMINI_APP_DC_PORT` | `18765` | 可选 `desktop-commander` HTTP 网关监听端口 |
| `GEMINIDOCK_COLAB_CLI_BIN` | `~/.local/share/geminidock/colab-mcp/.cli-venv/bin/colab` | 覆盖 `colab_mcp_bridge.py` 调用的官方无头 `google-colab-cli` 路径 |
| `GEMINIDOCK_COLAB_AUTH` | `oauth2` | 无头 `google-colab-cli` 鉴权方式（`oauth2` 钥匙串默认，或 `adc`） |
| `GEMINIDOCK_COLAB_MCP_BIN` | `~/.local/share/geminidock/colab-mcp/.venv/bin/colab-mcp` | 覆盖 `colab_mcp_bridge.py` 启动的浏览器版 `colab-mcp` 路径 |
| `GEMINIDOCK_COLAB_STARTUP_TIMEOUT_SEC` | `20` | `colab_mcp_bridge.py` 等待上游 `colab-mcp` 初始化握手的最大秒数 |

---

## 5. 零弹窗纯后台架构原理

### 为什么直接点「文件夹」会抢焦点？

每次新建对话点击文件夹按钮都会触发 `ConnectedFolderNSMenu`（`NSMenu.popUpMenuPositioningItem:atLocation:inView:`）：
- 主窗口在后台时，`NSMenu.popUp` 会执行 `orderFront` 直接把 Gemini 窗口顶到屏幕最顶层盖住用户正在看的窗口；
- 即使隐藏（`⌘H`）或最小化，菜单浮层（`layer=101`）仍会短暂弹出，内嵌搜索框会抢走键盘焦点。

### `GeminiDock` 如何实现 0 浮窗、0 升层、0 抢焦点？

- **零弹窗会话复用池（`conv_pool.json`）**：默认派发全程仅做侧边栏 `AXPress` 切换 → `AXValue` 写入提示词 → `AXPress(send_button)`，代码中彻底移除 `AXRaise` / `activate` / `unhide` 与不带 `-g` 的 `open`。
- **四重防串话护栏**：
  1. `fcntl.flock`（`dispatch.lock`）下原子租用 `conv_id` 并绑定存活进程 PID，进程退出自动回收；
  2. 实时检查侧边栏「进行中 / 需要注意」状态与正文 `stop_button`；
  3. 跳过侧边栏 `AXOutline` 检查正文精确 `mount_dir` 路径与自动化特征，防止混淆同名目录（如 `~/work` 与 `~/Projects/work`）并杜绝误用用户私聊；
  4. 每次派发独立生成 `<项目>/.gemini-task/<task_id>/` 目录，并在开场词附带「独立新任务：忽略本对话此前所有历史消息」隔离声明。
