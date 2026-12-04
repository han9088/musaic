"""Single-user reference music catalog. Put an HTTPS reverse proxy in front for device use."""
import argparse
import base64
import hashlib
import hmac
import html
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import ssl
import sys
import time
from urllib.parse import parse_qs, urlencode, urlsplit

CLIENT = "musaic-record-shelf"
CALLBACK = "com.deskbtm.musaic.extension://oauth/callback"
ROOT = Path(__file__).resolve().parent


class Shelf(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass  # OAuth query strings must not enter the access log.

    def send(self, status, body=b"", mime="application/json", **headers):
        if isinstance(body, (list, dict)):
            body = json.dumps(body).encode()
        if self.server.trace_cookie_flow and self.path.startswith("/web/"):
            print("Shelf", self.command, urlsplit(self.path).path, status, file=sys.stderr, flush=True)
        self.send_response(status)
        for key, value in headers.items():
            for item in value if isinstance(value, list) else [value]:
                self.send_header(key, item)
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def ticket(self, table, value, ttl):
        now = time.monotonic()
        for key in [k for k, (until, _) in list(table.items()) if until <= now]:
            table.pop(key, None)
        key = secrets.token_urlsafe(32)
        table[key] = (now + ttl, value)
        return key

    def take(self, table, key, consume=True):
        row = table.pop(key, None) if consume else table.get(key)
        return row[1] if row and row[0] > time.monotonic() else None

    def matches_host(self, subdomain):
        domain = self.server.cookie_domain
        return not domain or self.headers.get("Host", "").lower().split(":")[0] == f"{subdomain}.{domain}"

    def finish_login(self, session, domain=None):
        cookie = f"shelf_session={session}; Path=/web/session; Max-Age=3600; HttpOnly; SameSite=Strict; Secure"
        cookies = [cookie]
        if domain:
            cookies = [cookie + "; Domain=" + domain,
                       "shelf_session=login-only; Path=/web/session; HttpOnly; Secure; SameSite=Strict"]
        page = (b'<meta name="viewport" content="width=device-width,initial-scale=1">'
                b'<h1>Signed in to Record Shelf</h1><p>Choose Done to return to Musaic.</p>')
        return self.send(200, page, "text/html; charset=utf-8", **{"Set-Cookie": cookies})

    def do_GET(self):
        path = urlsplit(self.path)
        q = {k: v[0] for k, v in parse_qs(path.query).items() if len(v) == 1}
        if path.path == "/web/complete" and self.server.cookie_domain and self.matches_host("api"):
            session = self.take(self.server.handoffs, q.get("ticket"))
            if not session:
                return self.send(403)
            return self.finish_login(session)
        if path.path == "/web/login":
            if not self.matches_host("accounts"):
                return self.send(404)
            nonce = self.ticket(self.server.forms, {"cookie_login": True}, 300)
            form = ('<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">'
                    '<title>Record Shelf Web</title><style>body{font:18px system-ui;margin:1rem}'
                    'label,input,button{display:block;font:inherit;margin:.7rem 0}input,button{padding:.5rem}'
                    '</style><h1>Record Shelf Web</h1>'
                    '<form method="post" action="/web/login">'
                    f'<input type="hidden" name="form" value="{html.escape(nonce)}">'
                    '<label>Shelf password <input type="password" name="password" autocomplete="current-password" enterkeyhint="go"></label>'
                    '<p><button>Open my library</button></p></form>')
            return self.send(200, form.encode(), "text/html; charset=utf-8")
        if path.path.startswith("/web/session/"):
            if not self.matches_host("api"):
                return self.send(404)
            raw = self.headers.get("Cookie", "")
            if sum(pair.strip().startswith("shelf_session=") for pair in raw.split(";")) != 1:
                return self.send(401)
            cookies = SimpleCookie(raw)
            session = cookies.get("shelf_session")
            if not session or not self.take(self.server.sessions, session.value, False):
                return self.send(401)
            if path.path == "/web/session/me":
                return self.send(200, {"uid":"shelf-web", "display_name":"Shelf Listener"})
            if path.path == "/web/session/playlists":
                return self.send(200, {"results": self.server.library["playlists"]})
            return self.send(404)
        if path.path == "/oauth/authorize":
            if (q.get("client_id") != CLIENT or q.get("redirect_uri") != CALLBACK or
                q.get("response_type") != "code" or q.get("code_challenge_method") != "S256" or
                q.get("scope") != "library.read" or not q.get("state") or not q.get("code_challenge")):
                return self.send(400)
            nonce = self.ticket(self.server.forms, q, 300)
            page = ('<!doctype html><html lang="en"><meta charset="utf-8">'
                    '<meta name="viewport" content="width=device-width,initial-scale=1">'
                    '<title>Record Shelf</title><style>body {font: 18px system-ui; margin: 2rem} '
                    'input, button {display:block;font:inherit;margin:0.8rem 0;padding:0.5rem}</style>'
                    '<h1>Record Shelf</h1><form method="post" action="/authorize">'
                    f'<input type="hidden" name="form" value="{html.escape(nonce)}">'
                    '<label>Library password <input type="password" name="password" autocomplete="current-password" enterkeyhint="go"></label>'
                    '<button>Authorize read access</button></form>')
            return self.send(200, page.encode(), "text/html; charset=utf-8")
        if path.path == "/images/dawn.svg":
            return self.send(200, b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120"><rect width="120" height="120" fill="#2d2644"/><circle cx="60" cy="78" r="35" fill="#e99d67"/></svg>', 'image/svg+xml')
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer ") or not self.take(self.server.access, auth[7:], False):
            return self.send(401)
        if path.path == "/v1/me":
            return self.send(200, {"uid": "listener", "display_name": "Shelf Listener"})
        resource = path.path.removeprefix("/v1/")
        if resource not in self.server.library or not path.path.startswith("/v1/"):
            return self.send(404)
        rows = self.server.library[resource]
        if "id" in q:
            rows = [r for r in rows if r["key"] == q["id"]]
        if "parent_type" in q:
            owner = q.get("parent_id")
            if q["parent_type"] == "playlist" and resource == "tracks":
                ids = next((p["tracks"] for p in self.server.library["playlists"] if p["key"] == owner), [])
                rows = [r for i in ids for r in rows if r["key"] == i]
            else:
                rows = [r for r in rows if r.get(q["parent_type"] + "_id") == owner]
        rows = [r for r in rows if q.get("q", "").casefold() in r.get("label", r["key"]).casefold()]
        try:
            start, limit = int(q.get("cursor", "0")), int(q.get("limit", "20"))
            if start < 0 or not 1 <= limit <= 50:
                raise ValueError()
        except ValueError:
            return self.send(400)
        return self.send(200, {"results": rows[start:start+limit], "next": str(start+limit) if start+limit < len(rows) else None})

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", 0))
        except ValueError:
            return self.send(400)
        if not 0 < length <= 8192:
            return self.send(400)
        q = {k:v[0] for k,v in parse_qs(self.rfile.read(length).decode()).items() if len(v)==1}
        if self.path == "/web/login":
            if not self.matches_host("accounts"):
                return self.send(404)
            form = self.take(self.server.forms, q.get("form"))
            if not form or not form.get("cookie_login") or not hmac.compare_digest(q.get("password", "").encode(), self.server.password):
                return self.send(403)
            session = self.ticket(self.server.sessions, True, 3600)
            mode = next(self.server.cookie_modes, "shared")
            if self.server.cookie_domain and mode == "api":
                ticket = self.ticket(self.server.handoffs, session, 60)
                return self.send(303, Location="https://api." + self.server.cookie_domain +
                                 "/web/complete?" + urlencode({"ticket": ticket}))
            domain = self.server.cookie_domain if mode == "shared" else None
            return self.finish_login(session, domain)
        if self.path == "/authorize":
            form = self.take(self.server.forms, q.get("form"))
            if not form or "code_challenge" not in form or not hmac.compare_digest(q.get("password","").encode(), self.server.password):
                return self.send(403)
            code = self.ticket(self.server.codes, form["code_challenge"], 120)
            return self.send(302, Location=CALLBACK+"?"+urlencode({"code":code,"state":form["state"]}))
        if self.path != "/oauth/token" or q.get("client_id") != CLIENT:
            return self.send(400)
        grant = q.get("grant_type")
        if grant == "authorization_code":
            challenge = self.take(self.server.codes, q.get("code"))
            computed = base64.urlsafe_b64encode(hashlib.sha256(q.get("code_verifier","").encode()).digest()).decode().rstrip("=")
            valid = q.get("redirect_uri") == CALLBACK and challenge and hmac.compare_digest(challenge, computed)
        else:
            valid = grant == "refresh_token" and self.take(self.server.refresh, q.get("refresh_token"))
        if not valid:
            return self.send(400, {"error":"invalid_grant"})
        ttl = self.server.token_ttl
        return self.send(200, {"access_token": self.ticket(self.server.access, True, ttl),
            "refresh_token": self.ticket(self.server.refresh, True, 86400), "token_type":"Bearer","expires_in":ttl})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8976)
    parser.add_argument("--token-ttl", type=int, default=3600)
    parser.add_argument("--library", type=Path, default=ROOT/"library.json")
    parser.add_argument("--cookie-domain", help="parent domain served by accounts and api subdomains")
    parser.add_argument("--cookie-mode", action="append", choices=["shared", "login-only", "api"],
                        help="cookie issuance per successive sign-in, default shared")
    parser.add_argument("--trace-cookie-flow", action="store_true", help="print cookie endpoint paths and status codes")
    parser.add_argument("--cert", type=Path)
    parser.add_argument("--key", type=Path)
    args = parser.parse_args()
    if bool(args.cert) != bool(args.key):
        parser.error("--cert and --key must be supplied together")
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Shelf)
    server.sessions = {}
    server.trace_cookie_flow = args.trace_cookie_flow
    server.cookie_domain = args.cookie_domain
    server.cookie_modes = iter(args.cookie_mode or [])
    server.handoffs = {}
    if args.cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(args.cert, args.key)
        # A browser can preconnect and leave a tunnel idle. Begin TLS on the
        # request worker's first read so other connections can still be accepted.
        server.socket = context.wrap_socket(server.socket, server_side=True,
                                            do_handshake_on_connect=False)
    server.library = json.loads(args.library.read_text())
    server.password = os.environ["RECORD_SHELF_PASSWORD"].encode()
    if not server.password:
        raise ValueError("Set a non-empty library password")
    server.token_ttl = args.token_ttl
    server.forms, server.codes, server.access, server.refresh = {}, {}, {}, {}
    print(server.server_port, flush=True)
    server.serve_forever()
