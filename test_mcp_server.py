#!/usr/bin/env python3
"""Unit tests for mcp_server.py concurrent non-blocking dispatch, model/timeout_min, and status(task_id)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

import mcp_server


MOCK_CLI_BODY = """import json
import os
import sys
import time
from pathlib import Path

args = sys.argv[1:]
if args and args[0] == "status":
    print("mock status ok")
    sys.exit(0)

def arg_val(flag, default=""):
    if flag in args:
        idx = args.index(flag)
        if idx + 1 < len(args):
            return args[idx + 1]
    return default

brief_path = arg_val("--brief")
brief_text = Path(brief_path).read_text(encoding="utf-8")
state_dir = Path(os.environ["TEST_STATE_DIR"])
res_file = Path(os.environ["TEST_WORK_DIR"]) / f"result-{os.getpid()}.md"

if "FAIL_FAST" in brief_text:
    sys.stderr.write("mock error exit 13\\n")
    sys.exit(13)

model_val = arg_val("--model")
timeout_val = arg_val("--timeout")

task_id = f"T-{os.getpid()}"
task_path = state_dir / "tasks" / f"{task_id}-{os.getpid()}.json"
meta = {
    "task_id": task_id,
    "pid": os.getpid(),
    "status": "running",
    "conv_id": "conv.mock.123",
    "dir": os.environ["TEST_WORK_DIR"],
    "result_path": str(res_file),
    "model_tier": model_val,
    "timeout": timeout_val,
    "brief_path": brief_path,
}
task_path.write_text(json.dumps(meta), encoding="utf-8")

if "SLOW" in brief_text:
    time.sleep(1.5)

if "NOISY_STDERR" in brief_text:
    sys.stderr.write("[gemini-app-run] 模拟尾部 stderr 日志\\n")

res_file.write_text(f"状态: ok\\nmodel={model_val}\\ntimeout={timeout_val}\\n\\n## 结果\\nMock OK\\n\\nDONE\\n", encoding="utf-8")
meta["status"] = "done"
task_path.write_text(json.dumps(meta), encoding="utf-8")
print(str(res_file))
"""


class McpServerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="test-geminidock-mcp-"))
        self.state_dir = self.tmp / "state"
        (self.state_dir / "tasks").mkdir(parents=True)
        self.mock_bin = self.tmp / "mock-gemini-app-run"
        self.mock_bin.write_text(f"#!{sys.executable}\n{MOCK_CLI_BODY}", encoding="utf-8")
        self.mock_bin.chmod(0o755)

        self.orig_cli = mcp_server.CLI_BIN
        self.orig_state = mcp_server.STATE_DIR
        self.orig_probe = mcp_server.BACKGROUND_PROBE_SECONDS
        self.orig_env = (os.environ.get("TEST_STATE_DIR"), os.environ.get("TEST_WORK_DIR"))

        mcp_server.CLI_BIN = self.mock_bin
        mcp_server.STATE_DIR = self.state_dir
        mcp_server.BACKGROUND_PROBE_SECONDS = 0.8
        os.environ["TEST_STATE_DIR"] = str(self.state_dir)
        os.environ["TEST_WORK_DIR"] = str(self.tmp)

    def tearDown(self) -> None:
        mcp_server.CLI_BIN = self.orig_cli
        mcp_server.STATE_DIR = self.orig_state
        mcp_server.BACKGROUND_PROBE_SECONDS = self.orig_probe
        for k, v in zip(("TEST_STATE_DIR", "TEST_WORK_DIR"), self.orig_env):
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_tools_list_schema(self) -> None:
        resp = mcp_server.handle_request({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})
        tools = {t["name"]: set(t["inputSchema"]["properties"].keys()) for t in resp["result"]["tools"]}
        self.assertEqual(set(tools.keys()), {"dispatch", "followup", "status"})
        self.assertTrue({"dir", "brief_text", "timeout", "timeout_min", "model", "background", "wait_seconds"}.issubset(tools["dispatch"]))
        self.assertTrue({"conv_id", "dir", "text", "timeout", "timeout_min", "model", "background", "wait_seconds"}.issubset(tools["followup"]))
        self.assertTrue({"all", "task_id"}.issubset(tools["status"]))

    def test_sync_fast_task_returns_done(self) -> None:
        res = mcp_server._run_dispatch(str(self.tmp), "FAST_TASK", 5, wait_seconds=5)
        self.assertFalse(res.get("isError"))
        data = json.loads(res["content"][0]["text"])
        self.assertEqual(data["status"], "done")
        self.assertEqual(data["conv_id"], "conv.mock.123")
        self.assertIn("Mock OK", data["result"])

    def test_sync_wait_seconds_hands_off_without_killing(self) -> None:
        res = mcp_server._run_dispatch(str(self.tmp), "SLOW_SYNC", 5, wait_seconds=0.4)
        self.assertFalse(res.get("isError"))
        data = json.loads(res["content"][0]["text"])
        self.assertEqual(data["status"], "running")
        self.assertTrue(data["task_id"].startswith("T-"))

        time.sleep(1.8)
        st = json.loads(mcp_server._run_status(task_id=data["task_id"])["content"][0]["text"])
        self.assertEqual(st["status"], "done")
        self.assertIn("Mock OK", st["result"])

    def test_background_dispatch_and_status_lookup(self) -> None:
        res = mcp_server._run_dispatch(str(self.tmp), "SLOW_BG", 5, background=True)
        self.assertFalse(res.get("isError"))
        data = json.loads(res["content"][0]["text"])
        self.assertEqual(data["status"], "running")
        self.assertGreater(data["pid"], 0)

        time.sleep(1.8)
        by_tid = json.loads(mcp_server._run_status(task_id=data["task_id"])["content"][0]["text"])
        by_pid = json.loads(mcp_server._run_status(task_id=str(data["pid"]))["content"][0]["text"])
        self.assertEqual(by_tid["status"], "done")
        self.assertEqual(by_pid["task_id"], data["task_id"])
        self.assertIn("Mock OK", by_tid["result"])

    def test_background_captures_fast_failure(self) -> None:
        res = mcp_server._run_dispatch(str(self.tmp), "FAIL_FAST", 5, background=True)
        self.assertTrue(res.get("isError"), res)
        self.assertIn("exit 13", res["content"][0]["text"])

    def test_status_missing_task_id_returns_error(self) -> None:
        res = mcp_server._run_status(task_id="non-existent-task-id")
        self.assertTrue(res.get("isError"))

    def test_model_and_timeout_min_and_stderr_isolation(self) -> None:
        resp = mcp_server.handle_request(
            {
                "jsonrpc": "2.0",
                "id": 9,
                "method": "tools/call",
                "params": {
                    "name": "dispatch",
                    "arguments": {
                        "dir": str(self.tmp),
                        "brief_text": "FAST_TASK NOISY_STDERR",
                        "timeout": 99,
                        "timeout_min": 22,
                        "model": "Neon",
                        "wait_seconds": 5,
                    },
                },
            }
        )
        res = resp["result"]
        self.assertFalse(res.get("isError"), res)
        data = json.loads(res["content"][0]["text"])
        self.assertEqual(data["status"], "done")
        self.assertEqual(data.get("model_tier"), "Neon")
        self.assertIn("model=Neon", data["result"])
        self.assertIn("timeout=22.0", data["result"])
        self.assertIn("Mock OK", data["result"])

    def test_same_second_background_dispatches_do_not_clobber_files(self) -> None:
        mcp_server.BACKGROUND_PROBE_SECONDS = 0.2
        r1 = mcp_server._run_dispatch(str(self.tmp), "SLOW_ONE", 5, background=True)
        r2 = mcp_server._run_dispatch(str(self.tmp), "SLOW_TWO", 5, background=True)
        d1 = json.loads(r1["content"][0]["text"])
        d2 = json.loads(r2["content"][0]["text"])
        self.assertEqual(d1["status"], "running")
        self.assertEqual(d2["status"], "running")
        self.assertNotEqual(d1["log_path"], d2["log_path"])
        self.assertNotEqual(d1["pid"], d2["pid"])
        time.sleep(1.8)

    def test_concurrent_status_not_blocked_by_long_dispatch_on_same_stdio_pipe(self) -> None:
        """Issue #5: 同一 stdio 连接上，长时 dispatch 等待期间发来的 status 必须立即返回而不排队阻塞。"""
        mcp_script = Path(__file__).resolve().parent / "mcp_server.py"
        env = os.environ.copy()
        env["GEMINI_APP_RUN_BIN"] = str(self.mock_bin)
        env["GEMINI_APP_RUN_STATE_DIR"] = str(self.state_dir)
        env["TEST_STATE_DIR"] = str(self.state_dir)
        env["TEST_WORK_DIR"] = str(self.tmp)

        proc = subprocess.Popen(
            [sys.executable, str(mcp_script)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
        )
        try:
            assert proc.stdin is not None and proc.stdout is not None
            proc.stdin.write(
                json.dumps(
                    {
                        "jsonrpc": "2.0",
                        "id": 1,
                        "method": "initialize",
                        "params": {"protocolVersion": "2024-11-05", "capabilities": {}, "clientInfo": {"name": "t", "version": "1"}},
                    }
                )
                + "\n"
            )
            proc.stdin.flush()
            init_resp = json.loads(proc.stdout.readline())
            self.assertEqual(init_resp["id"], 1)

            t0 = time.monotonic()
            proc.stdin.write(
                json.dumps(
                    {
                        "jsonrpc": "2.0",
                        "id": 2,
                        "method": "tools/call",
                        "params": {
                            "name": "dispatch",
                            "arguments": {"dir": str(self.tmp), "brief_text": "SLOW_CONCURRENT", "wait_seconds": 5},
                        },
                    }
                )
                + "\n"
            )
            proc.stdin.write(
                json.dumps(
                    {
                        "jsonrpc": "2.0",
                        "id": 3,
                        "method": "tools/call",
                        "params": {"name": "status", "arguments": {"all": False}},
                    }
                )
                + "\n"
            )
            proc.stdin.flush()

            first_msg = json.loads(proc.stdout.readline())
            t_first = time.monotonic() - t0
            second_msg = json.loads(proc.stdout.readline())
            t_second = time.monotonic() - t0

            # status (id=3) 必须抢在 1.5s 的 dispatch (id=2) 完成前返回
            self.assertEqual(first_msg["id"], 3, (first_msg, second_msg))
            self.assertLess(t_first, 0.8, f"status took too long: {t_first:.2f}s")
            self.assertEqual(second_msg["id"], 2)
            self.assertGreaterEqual(t_second, 1.3)
            self.assertEqual(json.loads(second_msg["result"]["content"][0]["text"])["status"], "done")
        finally:
            try:
                if proc.stdin:
                    proc.stdin.close()
            except Exception:
                pass
            proc.wait(timeout=5)
            for s in (proc.stdout, proc.stderr):
                if s:
                    s.close()

    def test_status_marks_dead_pid_as_exited(self) -> None:
        # 使用已退出子进程 PID 模拟后台轮询进程异常中止
        dead_proc = subprocess.Popen([sys.executable, "-c", "pass"])
        dead_proc.wait(timeout=5)
        task_path = self.state_dir / "tasks" / f"T-dead-{dead_proc.pid}.json"
        task_path.write_text(
            json.dumps(
                {
                    "task_id": "T-dead",
                    "pid": dead_proc.pid,
                    "status": "running",
                    "conv_id": "conv.dead.1",
                    "dir": str(self.tmp),
                }
            ),
            encoding="utf-8",
        )
        res = mcp_server._run_status(task_id="T-dead")
        self.assertFalse(res.get("isError"), res)
        data = json.loads(res["content"][0]["text"])
        self.assertEqual(data["status"], "exited")
        self.assertIn("异常退出", data["error"])

    def test_null_optional_params_and_missing_required_params(self) -> None:
        # 可选参数显式传 null 时应回退默认值而非抛 TypeError；status(task_id=null) 应走全量状态而非搜 "None"
        resp_ok = mcp_server.handle_request(
            {
                "jsonrpc": "2.0",
                "id": 21,
                "method": "tools/call",
                "params": {
                    "name": "dispatch",
                    "arguments": {
                        "dir": str(self.tmp),
                        "brief_text": "FAST_TASK",
                        "timeout": None,
                        "timeout_min": None,
                        "wait_seconds": None,
                        "model": None,
                    },
                },
            }
        )
        self.assertIn("result", resp_ok, resp_ok)
        self.assertFalse(resp_ok["result"].get("isError"), resp_ok)
        data = json.loads(resp_ok["result"]["content"][0]["text"])
        self.assertEqual(data["status"], "done")
        self.assertIn("timeout=15.0", data["result"])

        st_null = mcp_server.handle_request(
            {
                "jsonrpc": "2.0",
                "id": 22,
                "method": "tools/call",
                "params": {"name": "status", "arguments": {"task_id": None}},
            }
        )
        self.assertFalse(st_null["result"].get("isError"), st_null)
        self.assertIn("mock status ok", st_null["result"]["content"][0]["text"])

        # 缺失必填参数应返回 JSON-RPC -32602 Invalid params，而不是 -32603 KeyError
        bad_req = mcp_server.handle_request(
            {
                "jsonrpc": "2.0",
                "id": 23,
                "method": "tools/call",
                "params": {"name": "dispatch", "arguments": {"dir": str(self.tmp)}},
            }
        )
        self.assertEqual(bad_req["error"]["code"], -32602, bad_req)


if __name__ == "__main__":
    unittest.main()
