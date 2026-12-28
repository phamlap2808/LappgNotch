# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 LappgNotch contributors
"""Gọi các hook của plugin Hermes theo thứ tự một lượt thật, không cần cài Hermes."""

import importlib.util
import json
import sys

spec = importlib.util.spec_from_file_location("lappgnotch", sys.argv[1])
plugin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(plugin)
hooks = {}
plugin.register(type("Context", (), {"register_hook": lambda self, name, hook: hooks.__setitem__(name, hook)})())


def todos(first):
    return json.dumps({"todos": [{"id": "1", "content": "Đọc mã nguồn", "status": first}, {"id": "2", "content": "Viết", "status": "pending"}]})


turn = {"session_id": "p1", "turn_id": "t1"}
hooks["pre_llm_call"](**turn, user_message="Tổng hợp số liệu")
hooks["post_tool_call"](**turn, tool_name="todo_list", result=todos("in_progress"))
hooks["post_tool_call"](**turn, tool_name="todo_list", result=todos("completed"))
hooks["on_human_input_request"](session_id="p1", kind="approval", prompt="xoá build/cache")
hooks["on_human_input_resolved"](session_id="p1", kind="approval")
hooks["post_llm_call"](**turn, assistant_response="Đã tổng hợp xong")
hooks["on_session_end"](**turn)
