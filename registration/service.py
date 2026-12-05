"""Private email registration service. Run behind an HTTPS reverse proxy."""
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
from contextlib import closing, contextmanager
from http import HTTPStatus
from urllib.request import Request, urlopen
from wsgiref.simple_server import make_server

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey


class Problem(Exception):
    def __init__(self, status):
        self.status = status


def resend_sender(api_key, sender):
    def send(email, code, language):
        if language == "ru":
            subject = "Код подтверждения Aegis"
            body = f"Твой код для создания аккаунта Aegis: {code}. Он действует 10 минут. Если ты не запрашивал код, просто пропусти это письмо."
        else:
            subject = "Your Aegis confirmation code"
            body = f"Use {code} to create your Aegis account. It expires in 10 minutes. If you did not request a code, you can ignore this email."
        payload = dict(to=[email], subject=subject, text=body)
        payload["from"] = sender
        request = Request("https://api.resend.com/emails", data=json.dumps(payload).encode(),
                          headers={"Authorization": f"Bearer {api_key}", "Content-Type": "application/json",
                                   "User-Agent": "Aegis-Registration/1"})
        with urlopen(request, timeout=10) as response:
            if not json.load(response).get("id"):
                raise OSError("Mail service did not accept the message")
    return send


class Registration:
    def __init__(self, path, key, send):
        if len(key) < 32:
            raise ValueError("AEGIS_EMAIL_SECRET must contain at least 32 bytes")
        self.path, self.key, self.send = path, key, send
        with self.transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS requests
                (id TEXT PRIMARY KEY, mailbox TEXT NOT NULL, account TEXT NOT NULL,
                proof TEXT NOT NULL, issued INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0)""")
            db.execute("CREATE INDEX IF NOT EXISTS mailbox_time ON requests(mailbox, issued)")
            db.execute("""CREATE TABLE IF NOT EXISTS verified
                (account TEXT PRIMARY KEY, mailbox TEXT NOT NULL, verified_at INTEGER NOT NULL)""")

    @contextmanager
    def transaction(self):
        with closing(sqlite3.connect(self.path, timeout=5)) as db, db:
            db.execute("BEGIN IMMEDIATE")
            yield db

    def digest(self, value):
        return hmac.new(self.key, value.encode(), hashlib.sha256).hexdigest()

    def start(self, data):
        email, account = data.get("email"), data.get("account")
        if not isinstance(email, str) or len(email) > 254 or not re.fullmatch(
                r"[^\s@,;<>:\x00-\x1f]+@[^\s@,;<>:\x00-\x1f]+\.[^\s@,;<>:\x00-\x1f]+", email):
            raise Problem(400)
        if not isinstance(account, str) or not re.fullmatch("[a-f0-9]{64}", account):
            raise Problem(400)
        now = int(time.time())
        mailbox = self.digest("email:" + email.casefold())
        challenge = secrets.token_hex(24)
        code = f"{secrets.randbelow(1000000):06d}"
        with self.transaction() as db:
            db.execute("DELETE FROM requests WHERE issued <= ?", (now - 3600,))
            count, last = db.execute("SELECT COUNT(*), MAX(issued) FROM requests WHERE mailbox=?", (mailbox,)).fetchone()
            if count >= 5 or (last is not None and now - last < 60):
                raise Problem(429)
            if db.execute("SELECT COUNT(*) FROM requests").fetchone()[0] >= 100:
                raise Problem(429)
            db.execute("INSERT INTO requests(id, mailbox, account, proof, issued) VALUES (?,?,?,?,?)",
                       (challenge, mailbox, account, self.digest(challenge + code), now))
        try:
            self.send(email, code, data.get("language"))
        except (OSError, ValueError):
            with self.transaction() as db:
                db.execute("UPDATE requests SET proof='' WHERE id=?", (challenge,))
            raise Problem(503) from None
        with self.transaction() as db:
            db.execute("UPDATE requests SET proof='' WHERE mailbox=? AND account=? AND issued<?",
                       (mailbox, account, now))
        return {"challenge": challenge}

    def verify(self, data):
        challenge, code, signature = (data.get(k) for k in ("challenge", "code", "signature"))
        if not all(isinstance(s, str) for s in (challenge, code, signature)):
            raise Problem(400)
        if not (re.fullmatch("[a-f0-9]{48}", challenge) and re.fullmatch("[0-9]{6}", code)
                and re.fullmatch("[a-f0-9]{128}", signature)):
            raise Problem(400)
        now = int(time.time())
        with self.transaction() as db:
            row = db.execute("SELECT account, mailbox, proof FROM requests WHERE id=? AND issued>? AND attempts<5 AND proof!=''",
                             (challenge, now - 600)).fetchone()
            if not row:
                raise Problem(403)
            account, mailbox, proof = row
            message = json.dumps(["aegis-email-v1", challenge, code], separators=(",", ":")).encode()
            try:
                Ed25519PublicKey.from_public_bytes(bytes.fromhex(account)).verify(bytes.fromhex(signature), message)
            except InvalidSignature:
                raise Problem(403) from None
            if hmac.compare_digest(self.digest(challenge + code), proof):
                db.execute("INSERT OR REPLACE INTO verified VALUES (?,?,?)", (account, mailbox, now))
                db.execute("UPDATE requests SET proof='' WHERE id=?", (challenge,))
                return {"verified": True}
            db.execute("UPDATE requests SET attempts=attempts+1 WHERE id=?", (challenge,))
        raise Problem(403)

    def __call__(self, env, respond):
        try:
            action = {"/email/start": self.start, "/email/verify": self.verify}.get(env["PATH_INFO"])
            if action is None:
                raise Problem(404)
            if env["REQUEST_METHOD"] != "POST":
                raise Problem(405)
            if env.get("CONTENT_TYPE", "").split(";")[0] != "application/json":
                raise Problem(415)
            size = int(env.get("CONTENT_LENGTH") or "0")
            if not 0 < size <= 4096:
                raise Problem(400)
            data = json.loads(env["wsgi.input"].read(size))
            if not isinstance(data, dict):
                raise Problem(400)
            status, result = 200, action(data)
        except Problem as error:
            status, result = error.status, {}
        except (ValueError, UnicodeError, RecursionError):
            status, result = 400, {}
        except sqlite3.Error:
            status, result = 503, {}
        respond(f"{status} {HTTPStatus(status).phrase}", [("Content-Type", "application/json"), ("Cache-Control", "no-store")])
        return [json.dumps(result).encode()]


def configured():
    return Registration(os.environ["AEGIS_EMAIL_DB"], os.environ["AEGIS_EMAIL_SECRET"].encode(),
                        resend_sender(os.environ["RESEND_API_KEY"], os.environ["AEGIS_EMAIL_FROM"]))


if __name__ == "__main__":
    with make_server("127.0.0.1", int(os.getenv("AEGIS_EMAIL_PORT", "8791")), configured()) as server:
        server.serve_forever()
