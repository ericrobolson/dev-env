#!/usr/bin/env python3
"""Local review-comment editor for comment-builder.sh (stdlib only).

Subcommands:
  prepare PR FILE [--replace]  validate FILE, resolve PR, merge drafts into the
                               PR's session; hand them to a live server if one
                               is running. Prints "<session dir>\\t<live|new>".
  serve SESSION                run the editor server for SESSION (blocks).
  status                       list sessions and whether their server is live.
  url SESSION                  print the running server's page URL.
  stop [SESSION]               stop one session's server, or all of them.

One session (and at most one server) exists per PR, under
${XDG_STATE_HOME:-~/.local/state}/comment-builder/<owner>__<repo>__<number>/.
The server binds 127.0.0.1 only, requires a random token on every API call,
posts only to its own PR, and exits on Done, on SIGINT/SIGTERM (closing its
terminal tab), or after COMMENT_BUILDER_IDLE_MIN minutes (default 30) without
requests. An open page pings it, so it stays up while you are using it.
"""
import hashlib
import json
import os
import re
import secrets
import signal
import subprocess
import sys
import threading
import time
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

GH = os.environ.get("COMMENT_BUILDER_GH", "gh")
STATE_ROOT = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "comment-builder"
IDLE_SECONDS = float(os.environ.get("COMMENT_BUILDER_IDLE_MIN", "30")) * 60
TYPES = ("general", "inline", "reply")


class Fail(Exception):
    pass


# ---------------------------------------------------------------- gh helpers

def gh(args, payload=None):
    """Run gh; return parsed JSON stdout. Raise Fail with gh's message."""
    try:
        proc = subprocess.run(
            [GH, *args],
            input="" if payload is None else json.dumps(payload),
            capture_output=True, text=True, timeout=60,
        )
    except FileNotFoundError:
        raise Fail(f"gh not found ({GH})")
    except subprocess.TimeoutExpired:
        raise Fail("gh timed out")
    if proc.returncode != 0:
        detail = (proc.stderr.strip() + "\n" + proc.stdout.strip()).strip()
        raise Fail(detail or f"gh exited {proc.returncode}")
    out = proc.stdout.strip()
    return json.loads(out) if out else None


def gh_pages(path):
    """GET every page; gh --paginate prints one JSON array per page."""
    try:
        proc = subprocess.run([GH, "api", "--paginate", path], input="",
                              capture_output=True, text=True, timeout=120)
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        raise Fail(f"gh failed: {e}")
    if proc.returncode != 0:
        raise Fail(proc.stderr.strip() or f"gh exited {proc.returncode}")
    out, text, pos, dec = [], proc.stdout, 0, json.JSONDecoder()
    while True:
        while pos < len(text) and text[pos].isspace():
            pos += 1
        if pos >= len(text):
            return out
        page, pos = dec.raw_decode(text, pos)
        out.extend(page if isinstance(page, list) else [page])


def gh_post(path, payload):
    return gh(["api", "--method", "POST", path, "--input", "-"], payload)


def resolve_pr(pr):
    info = gh(["pr", "view", pr, "--json", "number,url,headRefOid,title"])
    m = re.match(r"https://[^/]+/([^/]+)/([^/]+)/pull/(\d+)", info["url"])
    if not m:
        raise Fail(f"unexpected PR url: {info['url']}")
    return {
        "repo": f"{m[1]}/{m[2]}", "number": info["number"], "url": info["url"],
        "title": info.get("title", ""), "head": info["headRefOid"],
    }


# ---------------------------------------------------------------- snippets

CONTEXT_LINES = 3
HUNK = re.compile(r"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@")


def parse_patch(patch):
    """Rows of {old, new, kind, text}; kind is ' ', '+', '-' or '@'."""
    rows, old, new = [], 0, 0
    for raw in patch.splitlines():
        m = HUNK.match(raw)
        if m:
            old, new = int(m[1]), int(m[2])
            rows.append({"old": None, "new": None, "kind": "@", "text": raw})
            continue
        kind, text = (raw[:1] or " "), raw[1:]
        if kind == "\\":  # "\ No newline at end of file"
            continue
        row = {"old": None, "new": None, "kind": kind, "text": text}
        if kind in " -":
            row["old"], old = old, old + 1
        if kind in " +":
            row["new"], new = new, new + 1
        rows.append(row)
    return rows


def cut(rows, item):
    """Snippet around an inline target; error if the line is not in the diff."""
    side = "old" if item["side"] == "LEFT" else "new"
    lo, hi = item.get("start_line") or item["line"], item["line"]
    idx = [k for k, r in enumerate(rows) if r[side] is not None and lo <= r[side] <= hi]
    if not any(rows[k][side] == hi for k in idx):
        return {"error": f"line {hi} ({item['side']}) is not in this PR's diff; GitHub will reject it",
                "invalid": True}
    a = max(0, idx[0] - CONTEXT_LINES)
    b = min(len(rows), idx[-1] + CONTEXT_LINES + 1)
    out = []
    for k in range(a, b):
        r = dict(rows[k])
        r["hit"] = k in idx
        out.append(r)
    return {"rows": out}


def hunk_tail(diff_hunk, line_count=8):
    """A review comment's diff_hunk ends at the commented line."""
    rows = [r for r in parse_patch(diff_hunk) if r["kind"] != "@"]
    rows = rows[-line_count:]
    for r in rows:
        r["hit"] = False
    if rows:
        rows[-1]["hit"] = True
    return {"rows": rows}


class Patches:
    """Lazily fetch the PR's per-file patches once per load."""

    def __init__(self, repo, number):
        self.repo, self.number, self.files, self.error = repo, number, None, None

    def snippet(self, item):
        if self.files is None and self.error is None:
            try:
                self.files = {f["filename"]: f.get("patch") for f in
                              gh_pages(f"repos/{self.repo}/pulls/{self.number}/files?per_page=100")}
            except Fail as e:
                self.error = str(e).splitlines()[0]
        if self.error:
            return {"error": f"could not load the diff: {self.error}"}
        if item["path"] not in self.files:
            return {"error": f"{item['path']} is not changed in this PR; GitHub will reject it",
                    "invalid": True}
        patch = self.files[item["path"]]
        if not patch:
            return {"error": "GitHub has no patch for this file (binary or too large)"}
        return cut(parse_patch(patch), item)


# ---------------------------------------------------------------- drafts

def _int(v):
    return isinstance(v, int) and not isinstance(v, bool) and v > 0


def validate(raw):
    if isinstance(raw, dict) and isinstance(raw.get("comments"), list):
        raw = raw["comments"]
    if not isinstance(raw, list) or not raw:
        raise Fail('expected a non-empty JSON array (or {"comments": [...]})')
    errors, items = [], []
    for i, c in enumerate(raw):
        where = f"comment {i}"
        if not isinstance(c, dict):
            errors.append(f"{where}: not an object"); continue
        t = c.get("type")
        if t not in TYPES:
            errors.append(f"{where}: type must be one of {', '.join(TYPES)}"); continue
        body = c.get("body")
        if not isinstance(body, str) or not body.strip():
            errors.append(f"{where}: body must be a non-empty string")
        item = {"type": t, "body": body if isinstance(body, str) else ""}
        if t == "inline":
            side = c.get("side", "RIGHT")
            if not isinstance(c.get("path"), str) or not c["path"]:
                errors.append(f"{where}: inline needs path")
            if not _int(c.get("line")):
                errors.append(f"{where}: inline needs a positive integer line")
            if side not in ("LEFT", "RIGHT"):
                errors.append(f"{where}: side must be LEFT or RIGHT")
            start = c.get("start_line")
            if start is not None and not (_int(start) and _int(c.get("line")) and start < c["line"]):
                errors.append(f"{where}: start_line must be a positive integer below line")
            item.update(path=c.get("path"), line=c.get("line"), side=side)
            if start is not None:
                item.update(start_line=start, start_side=c.get("start_side", side))
        elif t == "reply":
            if not _int(c.get("in_reply_to")):
                errors.append(f"{where}: reply needs in_reply_to (a review comment id)")
            item["in_reply_to"] = c.get("in_reply_to")
        if c.get("commit_id") is not None:
            if not isinstance(c["commit_id"], str):
                errors.append(f"{where}: commit_id must be a string")
            item["commit_id"] = c["commit_id"]
        items.append(item)
    if errors:
        raise Fail("invalid comments file:\n  " + "\n  ".join(errors))
    return items


def target_key(item):
    return (item["type"], item.get("path"), item.get("line"), item.get("in_reply_to"))


def merge(state, items, replace, head):
    """Append new drafts; skip exact duplicates. --replace drops old drafts."""
    if replace:
        state["items"] = [i for i in state["items"] if i["status"] in ("posted", "posting")]
    seen = {(target_key(i), i["body"].strip()) for i in state["items"]}
    patches = Patches(state["repo"], state["number"])
    added = 0
    for item in items:
        key = (target_key(item), item["body"].strip())
        if key in seen:
            continue
        seen.add(key)
        state["next_id"] += 1
        item = dict(item, id=state["next_id"], status="draft", posted_url=None, error=None)
        if item["type"] == "inline":
            item.setdefault("commit_id", head)
            item["snippet"] = patches.snippet(item)
        if item["type"] == "reply":
            item["context"] = reply_context(state["repo"], item["in_reply_to"])
        state["items"].append(item)
        added += 1
    return added


def reply_context(repo, cid):
    try:
        c = gh(["api", f"repos/{repo}/pulls/comments/{cid}"])
        ctx = {"author": c["user"]["login"], "body": c["body"], "url": c["html_url"],
               "path": c.get("path"), "line": c.get("line") or c.get("original_line"),
               "outdated": c.get("line") is None}
        if c.get("diff_hunk"):
            ctx["snippet"] = hunk_tail(c["diff_hunk"])
        return ctx
    except Fail as e:
        return {"error": str(e).splitlines()[0]}


# ---------------------------------------------------------------- sessions

def session_dir(repo, number):
    return STATE_ROOT / f"{repo.replace('/', '__')}__{number}"


def load_json(path, default=None):
    try:
        return json.loads(Path(path).read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return default


def save_json(path, data):
    tmp = Path(f"{path}.tmp")
    tmp.write_text(json.dumps(data, indent=2))
    tmp.replace(path)


def live_server(session):
    """Return server.json if its server answers, else clear it and return None."""
    info = load_json(session / "server.json")
    if not info:
        return None
    for attempt in range(3):
        try:
            call(info, "/api/ping")
            return info
        except Exception:
            time.sleep(0.3)
    try:
        os.kill(info["pid"], 0)  # alive but not answering: leave it be
    except (OSError, KeyError):
        (session / "server.json").unlink(missing_ok=True)
    return None


def call(info, path, payload=None):
    req = urllib.request.Request(
        f"http://127.0.0.1:{info['port']}{path}",
        data=None if payload is None else json.dumps(payload).encode(),
        headers={"X-Token": info["token"], "Content-Type": "application/json"},
        method="GET" if payload is None else "POST",
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read() or b"null")


def page_url(info):
    return f"http://127.0.0.1:{info['port']}/?t={info['token']}"


def open_browser(url):
    if os.environ.get("COMMENT_BUILDER_NO_BROWSER"):
        return
    webbrowser.open(url)


def cmd_prepare(pr, file, replace):
    try:
        raw = json.loads(Path(file).read_text())
    except (OSError, json.JSONDecodeError) as e:
        raise Fail(f"cannot read {file}: {e}")
    items = validate(raw)
    meta = resolve_pr(pr)
    session = session_dir(meta["repo"], meta["number"])
    session.mkdir(parents=True, exist_ok=True)
    info = live_server(session)
    if info:
        res = call(info, "/api/load", {"items": items, "replace": replace})
        open_browser(page_url(info))
        print(f"added {res['added']} comment(s) to the running editor", file=sys.stderr)
        print(f"{session}\tlive")
        return
    state = load_json(session / "state.json") or {"next_id": 0, "items": []}
    state.update(meta)
    added = merge(state, items, replace, meta["head"])
    save_json(session / "state.json", state)
    print(f"added {added} comment(s)", file=sys.stderr)
    print(f"{session}\tnew")


def cmd_status():
    found = False
    for s in sorted(STATE_ROOT.glob("*__*__*")):
        state = load_json(s / "state.json") or {}
        info = live_server(s)
        counts = {}
        for i in state.get("items", []):
            counts[i["status"]] = counts.get(i["status"], 0) + 1
        summary = ", ".join(f"{v} {k}" for k, v in sorted(counts.items())) or "empty"
        where = page_url(info) if info else "stopped"
        print(f"{state.get('url', s.name)}  [{summary}]  {where}")
        found = True
    if not found:
        print("no sessions")


def cmd_stop(target):
    sessions = [Path(target)] if target else sorted(STATE_ROOT.glob("*__*__*"))
    for s in sessions:
        info = live_server(s)
        if info:
            try:
                call(info, "/api/shutdown", {})
            except Exception:
                os.kill(info["pid"], signal.SIGTERM)
            print(f"stopped {s.name}")


# ---------------------------------------------------------------- server

def file_link(state, item):
    anchor = hashlib.sha256(item["path"].encode()).hexdigest()
    s = "L" if item["side"] == "LEFT" else "R"
    lines = f"{s}{item['line']}"
    if item.get("start_line"):
        ss = "L" if item.get("start_side") == "LEFT" else "R"
        lines = f"{ss}{item['start_line']}-{s}{item['line']}"
    return f"{state['url']}/files#diff-{anchor}{lines}"


def inline_payload(item):
    p = {k: item[k] for k in ("path", "line", "side", "body")}
    if item.get("start_line"):
        p.update(start_line=item["start_line"], start_side=item["start_side"])
    return p


class App:
    def __init__(self, session):
        self.session = session
        self.state_path = session / "state.json"
        self.state = load_json(self.state_path)
        if not self.state:
            raise Fail(f"no state in {session}; run comment-builder.sh first")
        self.lock = threading.Lock()
        self.last_seen = time.monotonic()
        self.token = secrets.token_urlsafe(24)

    def save(self):
        save_json(self.state_path, self.state)

    def view(self):
        out = []
        for i in self.state["items"]:
            v = dict(i)
            if i["type"] == "inline":
                v["link"] = file_link(self.state, i)
                v["stale"] = i.get("commit_id") != self.state["head"]
            elif i["type"] == "reply":
                v["link"] = (i.get("context") or {}).get("url") or f"{self.state['url']}#discussion_r{i['in_reply_to']}"
            else:
                v["link"] = self.state["url"]
            out.append(v)
        return {k: self.state[k] for k in ("repo", "number", "url", "title", "head")} | {"items": out}

    def item(self, iid):
        for i in self.state["items"]:
            if i["id"] == iid:
                return i
        raise Fail(f"no comment {iid}")

    def claim(self, ids):
        """Mark drafts as posting (under the lock) so nothing posts twice."""
        with self.lock:
            items = [self.item(i) for i in ids]
            for i in items:
                if i["status"] != "draft":
                    raise Fail(f"comment {i['id']} is {i['status']}, not a draft")
                if not i["body"].strip():
                    raise Fail(f"comment {i['id']} is empty")
            for i in items:
                i["status"], i["error"] = "posting", None
            return [dict(i) for i in items]

    def finish(self, results):
        with self.lock:
            for iid, url, err in results:
                i = self.item(iid)
                i["status"] = "draft" if err else "posted"
                i["posted_url"], i["error"] = url, err
            self.save()

    def post_one(self, iid):
        (item,) = self.claim([iid])
        self.post_item(item)

    def post_item(self, item):
        iid = item["id"]
        repo, n = self.state["repo"], self.state["number"]
        try:
            if item["type"] == "general":
                r = gh_post(f"repos/{repo}/issues/{n}/comments", {"body": item["body"]})
            elif item["type"] == "reply":
                r = gh_post(f"repos/{repo}/pulls/{n}/comments/{item['in_reply_to']}/replies",
                            {"body": item["body"]})
            else:
                r = gh_post(f"repos/{repo}/pulls/{n}/comments",
                            inline_payload(item) | {"commit_id": item["commit_id"]})
            self.finish([(iid, r.get("html_url"), None)])
        except Fail as e:
            self.finish([(iid, None, str(e))])

    def post_review(self, body):
        with self.lock:
            ids = [i["id"] for i in self.state["items"]
                   if i["type"] == "inline" and i["status"] == "draft"]
            bad = [i["id"] for i in self.state["items"] if i["id"] in ids
                   and (i.get("snippet") or {}).get("invalid")]
        if not ids:
            raise Fail("no inline drafts to post")
        if bad:
            raise Fail(f"GitHub would reject the whole review: comment(s) {bad} are not "
                       "on lines in the diff. Fix or skip them first.")
        items = self.claim(ids)
        if len({i["commit_id"] for i in items}) > 1:
            self.finish([(i["id"], None, None) for i in items])
            raise Fail("inline drafts target different commits; post them one at a time")
        self.post_inline_review(items, body)

    def submit(self, ids):
        if not isinstance(ids, list) or not ids or any(type(i) is not int for i in ids):
            raise Fail("select at least one draft to submit")
        items = self.claim(dict.fromkeys(ids))
        inline = {}
        for i in items:
            if i["type"] != "inline":
                self.post_item(i)
            elif (i.get("snippet") or {}).get("invalid"):
                self.finish([(i["id"], None, "This comment is not on a line in the diff.")])
            else:
                inline.setdefault(i["commit_id"], []).append(i)
        for group in inline.values():
            self.post_inline_review(group)

    def post_inline_review(self, items, body=""):
        repo, n = self.state["repo"], self.state["number"]
        payload = {"event": "COMMENT", "commit_id": items[0]["commit_id"],
                   "comments": [inline_payload(i) for i in items]}
        if body.strip():
            payload["body"] = body
        try:
            r = gh_post(f"repos/{repo}/pulls/{n}/reviews", payload)
        except Fail as e:
            self.finish([(i["id"], None, str(e)) for i in items])
            return
        urls = {}
        try:  # per-comment links; fall back to the review's link
            posted = gh(["api", f"repos/{repo}/pulls/{n}/reviews/{r['id']}/comments"])
            urls = {(c["path"], c["body"]): c["html_url"] for c in posted}
        except (Fail, KeyError, TypeError):
            pass
        self.finish([(i["id"], urls.get((i["path"], i["body"]), r.get("html_url")), None)
                     for i in items])

    def handle(self, path, data):
        if path == "/api/ping":
            return {"ok": True}
        if path == "/api/state":
            with self.lock:
                return self.view()
        if path == "/api/edit":
            with self.lock:
                i = self.item(data["id"])
                if i["status"] not in ("draft", "skipped"):
                    raise Fail("only drafts can be edited")
                if "body" in data:
                    i["body"] = str(data["body"])
                if data.get("skip") is not None:
                    i["status"] = "skipped" if data["skip"] else "draft"
                self.save()
            return {"ok": True}
        if path == "/api/post":
            self.post_one(int(data["id"]))
            return self.view()
        if path == "/api/post-review":
            self.post_review(str(data.get("body", "")))
            return self.view()
        if path == "/api/submit":
            self.submit(data["ids"])
            with self.lock:
                return self.view()
        if path == "/api/load":
            items = validate(data["items"])
            with self.lock:
                added = merge(self.state, items, bool(data.get("replace")), self.state["head"])
                self.save()
            return {"added": added}
        if path == "/api/shutdown":
            threading.Thread(target=self.httpd.shutdown, daemon=True).start()
            return {"ok": True}
        raise Fail(f"unknown endpoint {path}")

    def serve(self):
        app = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, fmt, *args):
                pass

            def reply(self, code, body, ctype="application/json"):
                data = body if isinstance(body, bytes) else json.dumps(body).encode()
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(data)

            def route(self, data):
                app.last_seen = time.monotonic()
                host = self.headers.get("Host", "")
                if host not in (f"127.0.0.1:{app.port}", f"localhost:{app.port}"):
                    return self.reply(403, {"error": "bad host"})
                path = self.path.split("?")[0]
                if path == "/" and data is None:
                    return self.reply(200, PAGE.encode(), "text/html; charset=utf-8")
                if not secrets.compare_digest(self.headers.get("X-Token", ""), app.token):
                    return self.reply(403, {"error": "bad token"})
                try:
                    self.reply(200, app.handle(path, data or {}))
                except Fail as e:
                    self.reply(400, {"error": str(e)})
                except (KeyError, TypeError, ValueError) as e:
                    self.reply(400, {"error": f"bad request: {e}"})

            def do_GET(self):
                self.route(None)

            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                try:
                    data = json.loads(self.rfile.read(n) or b"{}")
                except json.JSONDecodeError:
                    return self.reply(400, {"error": "bad json"})
                self.route(data if isinstance(data, dict) else {})

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.port = self.httpd.server_address[1]
        info = {"pid": os.getpid(), "port": self.port, "token": self.token}
        server_json = self.session / "server.json"
        save_json(server_json, info)
        server_json.chmod(0o600)

        def watchdog():
            while True:
                time.sleep(min(30, IDLE_SECONDS))
                if time.monotonic() - self.last_seen > IDLE_SECONDS:
                    print("idle timeout; stopping")
                    self.httpd.shutdown()
                    return

        def on_signal(*_):
            threading.Thread(target=self.httpd.shutdown, daemon=True).start()

        signal.signal(signal.SIGTERM, on_signal)
        signal.signal(signal.SIGHUP, on_signal)
        threading.Thread(target=watchdog, daemon=True).start()
        url = page_url(info)
        print(f"comment-builder: {self.state['url']}\n{url}\n"
              f"Stops on Done, Ctrl-C, closing this tab, or {IDLE_SECONDS / 60:g} idle minutes.")
        open_browser(url)
        try:
            self.httpd.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            if load_json(server_json, {}).get("pid") == os.getpid():
                server_json.unlink(missing_ok=True)
            print("stopped")


PAGE = r"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Comment builder</title>
<style>
:root{color-scheme:light dark;--b:#8884;--muted:#888;--ok:#2a7d3f;--err:#c0392b;--acc:#2f6feb}
body{font:15px/1.5 system-ui,sans-serif;max-width:900px;margin:0 auto;padding:1rem 1.25rem 4rem}
header{position:sticky;top:0;background:Canvas;padding:.5rem 0;border-bottom:1px solid var(--b);z-index:1}
h1{font-size:1.15rem;margin:.2rem 0}h1 a{color:inherit}
.bar{display:flex;gap:.5rem;flex-wrap:wrap;align-items:center}
.card{border:1px solid var(--b);border-radius:8px;padding:.75rem;margin:1rem 0}
.card.posted{border-color:var(--ok)}.card.skipped{opacity:.55}
.meta{display:flex;gap:.5rem;align-items:baseline;flex-wrap:wrap;font-size:.9rem}
.tag{font-size:.75rem;text-transform:uppercase;letter-spacing:.04em;border:1px solid var(--b);border-radius:4px;padding:0 .35rem}
code{font-size:.85rem}
textarea{width:100%;box-sizing:border-box;min-height:6rem;font:14px/1.45 ui-monospace,monospace;margin:.5rem 0;resize:vertical}
blockquote{margin:.5rem 0;padding:.25rem .75rem;border-left:3px solid var(--b);white-space:pre-wrap;font-size:.9rem;color:var(--muted)}
button{font:inherit;padding:.25rem .8rem;border-radius:6px;border:1px solid var(--b);background:ButtonFace;cursor:pointer}
button.primary{background:var(--acc);color:#fff;border-color:var(--acc)}
button:disabled{opacity:.5;cursor:default}
.err{color:var(--err);white-space:pre-wrap;font-size:.85rem}.ok{color:var(--ok)}.warn{color:#b7791f;font-size:.85rem}
.muted{color:var(--muted);font-size:.85rem}
.snip{margin:.5rem 0;border:1px solid var(--b);border-radius:6px;overflow:auto;font:12.5px/1.45 ui-monospace,monospace}
.snip div{display:flex;white-space:pre}.snip span{flex:none;width:3.2em;text-align:right;padding-right:.6em;color:var(--muted);user-select:none}
.snip .add{background:#2ea04326}.snip .del{background:#f8514926}.snip .hunk{color:var(--muted);background:#8881}
.snip .hit{box-shadow:inset 3px 0 var(--acc);background:#2f6feb33}
.snip-err{color:#b7791f;font-size:.85rem;margin:.4rem 0}
</style></head><body>
<header>
 <h1 id="title">Loading…</h1>
 <div class="bar">
  <span id="counts" class="muted"></span>
  <span style="flex:1"></span>
  <label><input id="select-all" type="checkbox" disabled> Select all drafts</label>
  <button id="submit" class="primary" disabled>Submit all</button>
  <button id="review" disabled>Post inline drafts as one review</button>
  <button id="done">Done (stop server)</button>
 </div>
 <div id="banner" class="err" role="status"></div>
</header>
<main id="list"></main>
<template id="card">
 <div class="card">
  <div class="meta"><span class="tag"></span><a class="where" target="_blank" rel="noopener"></a><span class="warn"></span></div>
  <div class="ctx"></div>
  <textarea></textarea>
  <div class="bar"><label><input class="select" type="checkbox"> Include in batch</label><button class="post primary">Post</button><button class="skip">Skip</button><span class="status"></span></div>
  <div class="err"></div>
 </div>
</template>
<script>
const token = new URLSearchParams(location.search).get("t");
history.replaceState(null, "", "/");
const $ = s => document.querySelector(s);
const selected = new Set(), edits = new Map(), saving = new Map();
let busy = false, drafts = [];

async function api(path, body) {
  const r = await fetch(path, {method: body ? "POST" : "GET",
    headers: {"X-Token": token, "Content-Type": "application/json"},
    body: body ? JSON.stringify(body) : undefined});
  const data = await r.json().catch(() => ({error: r.statusText}));
  if (!r.ok) throw new Error(data.error || r.statusText);
  return data;
}

function where(i) {
  if (i.type === "inline") {
    const lines = i.start_line ? `${i.start_line}-${i.line}` : i.line;
    return `${i.path}:${lines}${i.side === "LEFT" ? " (old)" : ""}`;
  }
  if (i.type === "reply") return `reply to comment ${i.in_reply_to}`;
  return "PR conversation";
}

function snippet(sn) {
  const box = document.createElement("div");
  if (!sn) return box;
  if (sn.error) { box.className = "snip-err"; box.textContent = "⚠ " + sn.error; return box; }
  box.className = "snip";
  for (const r of sn.rows) {
    const d = document.createElement("div");
    d.className = {"+": "add", "-": "del", "@": "hunk"}[r.kind] || "";
    if (r.hit) d.classList.add("hit");
    const o = document.createElement("span"), n = document.createElement("span");
    o.textContent = r.old ?? ""; n.textContent = r.new ?? "";
    d.append(o, n, (r.kind === "@" ? "" : r.kind) + r.text);
    box.append(d);
  }
  requestAnimationFrame(() => box.querySelector(".hit")?.scrollIntoView({block: "nearest"}));
  return box;
}

function render(s) {
  $("#title").innerHTML = "";
  const a = Object.assign(document.createElement("a"), {href: s.url, target: "_blank", textContent: `${s.repo}#${s.number}`});
  $("#title").append(a, ` — ${s.title}`);
  const c = {draft: 0, posted: 0, skipped: 0};
  s.items.forEach(i => c[i.status] = (c[i.status] || 0) + 1);
  $("#counts").textContent = `${c.draft} draft · ${c.posted} posted · ${c.skipped} skipped`;
  drafts = s.items.filter(i => i.status === "draft");
  const draftIds = new Set(drafts.map(i => i.id));
  for (const id of selected) if (!draftIds.has(id)) selected.delete(id);
  for (const [id, edit] of edits) {
    if (!draftIds.has(id)) {
      clearTimeout(edit.timer);
      edits.delete(id);
    }
  }
  updateControls();
  const list = $("#list");
  const focused = document.activeElement?.dataset?.id;
  list.innerHTML = "";
  for (const i of s.items) {
    const n = $("#card").content.firstElementChild.cloneNode(true);
    n.classList.add(i.status);
    n.querySelector(".tag").textContent = i.type;
    const w = n.querySelector(".where");
    w.textContent = where(i); w.href = i.link;
    if (i.stale && i.status === "draft") n.querySelector(".warn").textContent = "⚠ drafted against an older commit";
    const ctx = n.querySelector(".ctx");
    if (i.context) {
      const c = i.context;
      if (c.error) ctx.append(snippet({error: `could not load the original comment: ${c.error}`}));
      else {
        if (c.path) {
          const a = Object.assign(document.createElement("a"), {href: c.url, target: "_blank", rel: "noopener",
            textContent: `${c.path}:${c.line}${c.outdated ? " (outdated)" : ""}`});
          const m = Object.assign(document.createElement("div"), {className: "muted"});
          m.append("on ", a); ctx.append(m);
          ctx.append(snippet(c.snippet));
        }
        const q = document.createElement("blockquote");
        q.textContent = `@${c.author}:\n${c.body}`;
        ctx.append(q);
      }
    }
    if (i.type === "inline") ctx.append(snippet(i.snippet));
    const ta = n.querySelector("textarea");
    ta.value = edits.get(i.id)?.body ?? i.body; ta.dataset.id = i.id;
    ta.readOnly = i.status !== "draft";
    ta.addEventListener("input", () => {
      clearTimeout(edits.get(i.id)?.timer);
      const edit = {body: ta.value};
      edit.timer = setTimeout(() => saveEdit(i.id).catch(showErr), 400);
      edits.set(i.id, edit);
    });
    const select = n.querySelector(".select");
    select.dataset.id = i.id;
    select.disabled = i.status !== "draft";
    select.checked = selected.has(i.id);
    select.onchange = () => {
      if (select.checked) selected.add(i.id);
      else selected.delete(i.id);
      updateControls();
    };
    const post = n.querySelector(".post"), skip = n.querySelector(".skip");
    post.disabled = i.status !== "draft";
    skip.disabled = i.status === "posted" || i.status === "posting";
    skip.textContent = i.status === "skipped" ? "Unskip" : "Skip";
    post.onclick = () => run(() => api("/api/post", {id: i.id}));
    skip.onclick = () => run(async () => { await api("/api/edit", {id: i.id, skip: i.status !== "skipped"}); return api("/api/state"); });
    const st = n.querySelector(".status");
    if (i.status === "posted") {
      st.className = "status ok"; st.textContent = "✓ posted ";
      if (i.posted_url) st.append(Object.assign(document.createElement("a"), {href: i.posted_url, target: "_blank", textContent: "view"}));
    } else if (i.status === "posting") st.textContent = "posting…";
    n.querySelector(".err").textContent = i.error || "";
    list.append(n);
  }
  if (focused) list.querySelector(`textarea[data-id="${focused}"]`)?.focus();
}

async function saveEdit(id) {
  const edit = edits.get(id);
  if (!edit) return;
  clearTimeout(edit.timer);
  if (edit.request) return edit.request;
  edit.request = (saving.get(id) || Promise.resolve()).catch(() => {}).then(async () => {
    await api("/api/edit", {id, body: edit.body});
    if (edits.get(id) === edit) edits.delete(id);
  });
  saving.set(id, edit.request);
  try {
    await edit.request;
  } finally {
    if (saving.get(id) === edit.request) saving.delete(id);
    delete edit.request;
  }
}

function updateControls() {
  const all = $("#select-all");
  all.disabled = busy || !drafts.length;
  all.checked = drafts.length > 0 && selected.size === drafts.length;
  all.indeterminate = selected.size > 0 && !all.checked;
  $("#submit").disabled = busy || !selected.size;
  $("#submit").textContent = selected.size ? `Submit all (${selected.size})` : "Submit all";
  $("#review").disabled = busy || !drafts.some(i => i.type === "inline");
  $("#done").disabled = busy;
  $("#list").inert = busy;
}

function showErr(e) { $("#banner").textContent = String(e.message || e); }

async function run(fn) {
  if (busy) return false;
  busy = true;
  $("#banner").textContent = "";
  updateControls();
  try {
    await Promise.all([...edits.keys()].map(saveEdit));
    const state = await fn();
    if (state) render(state);
    return true;
  } catch (e) {
    showErr(e);
    await api("/api/state").then(render).catch(() => {});
    return false;
  } finally {
    busy = false;
    updateControls();
  }
}

$("#select-all").onchange = () => {
  const checked = $("#select-all").checked;
  selected.clear();
  for (const box of document.querySelectorAll(".select:not(:disabled)")) {
    box.checked = checked;
    if (checked) selected.add(+box.dataset.id);
  }
  updateControls();
};
$("#submit").onclick = () => run(async () => {
  const ids = drafts.filter(i => selected.has(i.id)).map(i => i.id);
  const state = await api("/api/submit", {ids});
  const failed = state.items.filter(i => selected.has(i.id) && i.status === "draft" && i.error).length;
  if (failed) showErr(`${failed} of ${ids.length} selected comments failed to post. See the errors below.`);
  return state;
});
$("#review").onclick = () => run(async () => {
  const body = prompt("Optional review summary (leave empty for none).", "");
  if (body === null) return api("/api/state");
  return api("/api/post-review", {body});
});
$("#done").onclick = async () => {
  if (await run(async () => { await api("/api/shutdown", {}); })) {
    document.body.innerHTML = "<p>Server stopped. Drafts are saved. Rerun comment-builder.sh to reopen.</p>";
  }
};
setInterval(() => api("/api/ping").catch(() => showErr("server is not responding (stopped?)")), 30000);
api("/api/state").then(render).catch(showErr);
</script></body></html>
"""


def main(argv):
    if len(argv) >= 3 and argv[0] == "prepare":
        rest = [a for a in argv[1:] if a != "--replace"]
        if len(rest) != 2:
            raise Fail("usage: prepare PR FILE [--replace]")
        return cmd_prepare(rest[0], rest[1], "--replace" in argv)
    if len(argv) == 2 and argv[0] == "serve":
        return App(Path(argv[1])).serve()
    if len(argv) == 2 and argv[0] == "url":
        info = live_server(Path(argv[1]))
        if not info:
            raise Fail("no running server")
        return print(page_url(info))
    if argv == ["status"]:
        return cmd_status()
    if argv and argv[0] == "stop" and len(argv) <= 2:
        return cmd_stop(argv[1] if len(argv) == 2 else None)
    raise Fail(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Fail as e:
        print(f"comment-builder: {e}", file=sys.stderr)
        sys.exit(1)
