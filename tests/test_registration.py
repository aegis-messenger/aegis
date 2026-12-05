import io
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from registration.service import Registration, resend_sender


class RegistrationFlow(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "registration.db"
        self.last = {}
        self.service = Registration(self.path, b"x" * 32, self.capture)
        self.private = Ed25519PrivateKey.generate()
        self.account = self.private.public_key().public_bytes_raw().hex()

    def capture(self, email, code, language):
        self.last = dict(email=email, code=code, language=language)

    def post(self, path, **params):
        body = json.dumps(params).encode()
        statuses = []
        response = self.service(dict(PATH_INFO="/email/" + path, REQUEST_METHOD="POST",
            CONTENT_LENGTH=str(len(body)), CONTENT_TYPE="application/json",
            **{"wsgi.input": io.BytesIO(body)}), lambda status, _: statuses.append(status))
        return int(statuses[0][:3]), json.loads(response[0])

    def start(self):
        return self.post("start", email="anya@example.com", account=self.account, language="ru")

    def verify(self, challenge, code, key=None):
        value = json.dumps(["aegis-email-v1", challenge, code], separators=(",", ":")).encode()
        signature = (key or self.private).sign(value).hex()
        return self.post("verify", challenge=challenge, code=code, signature=signature)

    def test_delivery_binding_expiry_and_replay(self):
        status, response = self.start()
        self.assertEqual(status, 200)
        self.assertEqual(set(response), {"challenge"})
        challenge = response["challenge"]
        self.assertEqual(self.last["email"], "anya@example.com")
        self.assertEqual(self.last["language"], "ru")
        code = self.last["code"]
        self.assertRegex(code, r"^[0-9]{6}$")
        self.assertEqual(self.start()[0], 429)
        self.assertEqual(self.verify(challenge, code, Ed25519PrivateKey.generate())[0], 403)
        self.assertEqual(self.verify(challenge, code), (200, {"verified": True}))
        self.assertEqual(self.verify(challenge, code)[0], 403)
        with sqlite3.connect(self.path) as db:
            self.assertEqual(db.execute("SELECT account FROM verified").fetchone()[0], self.account)
            self.assertNotIn("anya@example.com", "\n".join(db.iterdump()))
        with patch("registration.service.time.time", return_value=2000000000):
            _, new = self.start()
        with patch("registration.service.time.time", return_value=2000000601):
            self.assertEqual(self.verify(new["challenge"], self.last["code"])[0], 403)

    def test_wrong_code_budget(self):
        _, issued = self.start()
        id_ = issued["challenge"]
        code = self.last["code"]
        wrong = f"{(int(code)+1)%1000000:06d}"
        for _ in range(5):
            self.assertEqual(self.verify(id_, wrong)[0], 403)
        self.assertEqual(self.verify(id_, code)[0], 403)

    def test_failed_delivery_and_invalid_email(self):
        self.assertEqual(self.post("start", email="a@b.c,b@c.d", account=self.account)[0],400)
        self.service.send = lambda *_: (_ for _ in ()).throw(OSError())
        self.assertEqual(self.start(), (503, {}))

    def test_resend_request(self):
        with patch("registration.service.urlopen") as send:
            send.return_value.__enter__.return_value = io.BytesIO(b'{"id":"mail-id"}')
            resend_sender("test-key", "Aegis <mail@example.com>")("anya@example.com","098765","ru")
        req = send.call_args.args[0]
        self.assertEqual(req.full_url, "https://api.resend.com/emails")
        self.assertEqual(req.get_header("Authorization"),"Bearer test-key")
        body = json.loads(req.data)
        self.assertEqual(body["to"],["anya@example.com"])
        self.assertIn("098765",body["text"])
