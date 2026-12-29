// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Foundation

/// Plugin Hermes Agent, chép vào `~/.hermes/plugins/lappgnotch` khi người dùng bấm Kết nối.
/// Plugin đổi sự kiện Hermes sang cùng dạng JSON với hook Claude Code, kèm `"agent": "hermes"`.
enum HermesPlugin {
    static let name = "lappgnotch"

    static let manifest = """
    name: lappgnotch
    version: "1.1.0"
    description: "Shows Hermes session status in the notch, over the local socket of the LappgNotch app."
    author: "LappgNotch contributors (GPL-3.0-or-later)"
    provides_hooks:
      - pre_llm_call
      - post_llm_call
      - post_tool_call
      - on_session_end
      - on_session_finalize
      - subagent_start
      - on_human_input_request
      - on_human_input_resolved
      - on_session_prompt
      - on_session_prompt_settled

    """

    static let code = #"""
    # SPDX-License-Identifier: GPL-3.0-or-later
    # Copyright (C) 2026 LappgNotch contributors
    """Send Hermes turn state to the LappgNotch menu bar app over its local Unix socket.

    Observer only: every hook returns None and swallows its own errors, so Hermes behaves the
    same whether or not the app is running. Managed by LappgNotch; edits are overwritten.
    """

    import json
    import os
    import pwd
    import socket
    import sqlite3
    import sys
    import threading
    from pathlib import Path

    _HERMES_APP = "com.nousresearch.hermes"
    _TEXT_LIMIT = 2000
    _lock = threading.Lock()
    _turns = {}     # turn id -> session id the turn started with (compression may change it midway)
    _replies = {}   # turn id -> final reply
    _children = {}  # subagent session id -> parent session id


    def _socket_paths():
        if os.environ.get("LAPPGNOTCH_SOCKET"):
            return [os.environ["LAPPGNOTCH_SOCKET"]]
        # Not $HOME: Hermes may point it at a per-profile folder.
        home = Path(pwd.getpwuid(os.getuid()).pw_dir)
        # The app on this machine, then every Mac connected here over SSH.
        return [str(home / "Library/Application Support/LappgNotch/hook.sock"),
                *map(str, (home / ".lappgnotch").glob("*.sock"))]


    def _origin(session_id):
        bundle = os.environ.get("__CFBundleIdentifier", "")
        # The shared gateway serves every chat, so its own environment says nothing about this one.
        shared = "gateway" in sys.argv
        if bundle and bundle != _HERMES_APP and not shared:  # a terminal, an editor or Claude
            return os.environ.get("CLAUDE_CODE_HOST_SESSION_ID", ""), bundle
        return "hermes:" + session_id, _HERMES_APP


    def _send(event, session_id, **fields):
        payload = {"hook_event_name": event, "session_id": "hermes:" + session_id, "agent": "hermes"}
        payload.update({k: v for k, v in fields.items() if v is not None})
        header = "lappg1\t%s\t%s\n" % _origin(session_id)
        data = (header + json.dumps(payload)).encode("utf-8", "replace")
        for path in _socket_paths():
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                    client.settimeout(0.3)
                    client.connect(path)
                    client.sendall(data)
            except OSError:
                pass  # that app is not running


    def _text(value):
        if isinstance(value, list):  # multimodal message
            value = "\n".join(p.get("text", "") for p in value if isinstance(p, dict) and isinstance(p.get("text"), str))
        return value[:_TEXT_LIMIT] if isinstance(value, str) else None


    def _describe(session_id):
        """Folder and title of a session, read-only from Hermes' own database."""
        home = Path(os.environ.get("HERMES_HOME") or Path.home() / ".hermes")
        try:
            from hermes_constants import get_hermes_home
            home = Path(get_hermes_home())
        except Exception:
            pass
        try:
            db = sqlite3.connect((home / "state.db").as_uri() + "?mode=ro", uri=True, timeout=0.2)
            try:
                row = db.execute("SELECT cwd, title, source FROM sessions WHERE id = ?", (session_id,)).fetchone()
            finally:
                db.close()
        except Exception:
            row = None
        return {"cwd": row[0], "session_title": row[1]} if row and row[2] != "subagent" else {}


    def _adopt(kw):
        """A turn already running when the plugin was loaded: pick it up at its next tool call."""
        sid, turn, tool = kw.get("session_id"), kw.get("turn_id"), str(kw.get("tool_name"))
        # Background reviews share the session id but only use memory and skill tools.
        if not sid or not turn or sid in _children or tool.startswith(("memory", "skill")):
            return None
        about = _describe(sid)
        if not about:  # subagent or unknown session
            return None
        with _lock:
            _turns[turn] = sid
        _send("PostToolUse", sid, tool_name=tool, **about)
        return sid


    def _quiet(function):
        def hook(**kwargs):
            try:
                function(kwargs)
            except Exception:
                pass
        hook.__name__ = function.__name__
        return hook


    @_quiet
    def _turn_started(kw):
        sid, turn = kw.get("session_id"), kw.get("turn_id")
        if not sid or not turn or sid in _children:
            return
        with _lock:
            _turns[turn] = sid
        _send("UserPromptSubmit", sid, prompt=_text(kw.get("user_message")), **_describe(sid))


    @_quiet
    def _replied(kw):
        with _lock:
            if kw.get("turn_id") in _turns:
                _replies[kw["turn_id"]] = _text(kw.get("assistant_response"))


    @_quiet
    def _turn_ended(kw):
        turn = kw.get("turn_id")
        with _lock:
            if not turn:  # shutdown reports only the session
                turn = next((t for t, s in _turns.items() if s == kw.get("session_id")), None)
            sid, reply = _turns.pop(turn, None), _replies.pop(turn, None)
        if not sid:
            return  # subagent, or a turn already reported
        if kw.get("interrupted"):
            _send("Interrupt", sid)
        elif kw.get("failed"):
            _send("StopFailure", sid, error=kw.get("failure_class") or "unknown")
        else:
            _send("Stop", sid, last_assistant_message=reply, **_describe(sid))


    @_quiet
    def _tool_finished(kw):
        with _lock:  # background reviews reuse the session id, but never a live turn id
            sid = _turns.get(kw.get("turn_id"))
        sid = sid or _adopt(kw)
        if not sid:
            return
        tool = kw.get("tool_name")
        if tool in ("todo_list", "todo"):
            result = kw.get("result")
            todos = (json.loads(result) if isinstance(result, str) else result)["todos"]
            _send("TaskList", sid, tasks=[
                {"id": str(t["id"]), "subject": str(t["content"])[:200], "done": t["status"] == "completed"}
                for t in todos if t["status"] != "cancelled"])
        else:
            _send("PostToolUse", sid, tool_name=tool)


    @_quiet
    def _session_closed(kw):
        sid = kw.get("session_id")
        if sid and _children.pop(sid, None) is None:
            _send("SessionEnd", sid)


    @_quiet
    def _subagent_started(kw):
        child, parent = kw.get("child_session_id"), kw.get("parent_session_id")
        if child and parent:
            _children[child] = parent


    def _asking_session(sid):
        """The visible session a prompt belongs to; subagent prompts belong to their parent."""
        while sid in _children:
            sid = _children[sid]
        with _lock:
            live = list(_turns.values())
        return sid if sid in live else (live[-1] if live else None)


    def _prompt_event(event, kw):
        sid = _asking_session(kw.get("session_id"))
        if sid:
            _send(event, sid, tool_name=str(kw.get("kind")), message=_text(kw.get("prompt")))


    @_quiet
    def _input_requested(kw):
        _prompt_event("PermissionRequest", kw)


    @_quiet
    def _input_resolved(kw):
        _prompt_event("PostToolUse", kw)


    # The gateway also reports approvals and questions here; those already came through above.
    @_quiet
    def _prompt_opened(kw):
        if kw.get("kind") not in ("approval", "clarify"):
            _prompt_event("PermissionRequest", kw)


    @_quiet
    def _prompt_settled(kw):
        if kw.get("kind") not in ("approval", "clarify"):
            _prompt_event("PostToolUse", kw)


    def register(ctx):
        ctx.register_hook("pre_llm_call", _turn_started)
        ctx.register_hook("post_llm_call", _replied)
        ctx.register_hook("post_tool_call", _tool_finished)
        ctx.register_hook("on_session_end", _turn_ended)
        ctx.register_hook("on_session_finalize", _session_closed)
        ctx.register_hook("subagent_start", _subagent_started)
        ctx.register_hook("on_human_input_request", _input_requested)
        ctx.register_hook("on_human_input_resolved", _input_resolved)
        ctx.register_hook("on_session_prompt", _prompt_opened)
        ctx.register_hook("on_session_prompt_settled", _prompt_settled)

    """#
}
