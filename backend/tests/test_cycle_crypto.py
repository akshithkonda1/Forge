import base64
import hashlib
import json
import os
import unittest
from datetime import datetime, timezone
from pathlib import Path

import _bootstrap  # noqa: F401

from cycle_crypto import (  # noqa: E402
    CIPHER,
    KEY_BITS,
    CycleCryptoError,
    generate_key,
    key_from_env,
    open_box,
    seal,
    upload_contract,
)


from responses import RouteError  # noqa: E402
from routes import cycle as cycle_routes  # noqa: E402


def _sealed_body():
    key = os.urandom(32)
    os.environ["FORGE_CYCLE_VAULT_KEY"] = base64.b64encode(key).decode()
    blob = seal(bytes(range(64)), key)
    return {
        "contentType": "application/octet-stream",
        "encrypted": True,
        "cipher": CIPHER,
        "keyBits": KEY_BITS,
        "byteLength": len(blob),
        "ciphertext": base64.b64encode(blob).decode(),
    }, blob


class CycleCryptoTests(unittest.TestCase):
    def setUp(self):
        os.environ.pop("FORGE_CYCLE_VAULT_KEY", None)

    def test_round_trip_is_aes_256_gcm_and_key_is_not_constant(self):
        source = Path(__file__).resolve().parents[1].joinpath("infra/lambda/cycle_crypto.py").read_text()
        self.assertNotIn("bytes.fromhex", source)
        self.assertNotRegex(source, r"""['\"][0-9a-fA-F]{64}['\"]""")
        first = generate_key()
        second = generate_key()
        self.assertEqual(len(first), 32)
        self.assertNotEqual(first, second)
        nonce = b"0123456789ab"
        boxed = seal(b"forge-cycle-box", first, nonce=nonce)
        self.assertEqual(boxed[0], 1)
        self.assertEqual(open_box(boxed, first), b"forge-cycle-box")
        self.assertNotIn(b"forge-cycle-box", boxed)
        with self.assertRaises(CycleCryptoError):
            open_box(boxed, second)

    def test_env_key_must_be_256_bits(self):
        raw = base64.b64encode(b"k" * 32).decode()
        self.assertEqual(key_from_env({"FORGE_CYCLE_VAULT_KEY": raw}), b"k" * 32)
        with self.assertRaises(CycleCryptoError):
            key_from_env({"FORGE_CYCLE_VAULT_KEY": base64.b64encode(b"short").decode()})
        with self.assertRaises(CycleCryptoError):
            key_from_env({})

    def test_upload_contract_rejects_plaintext_and_weaker_ciphers(self):
        with self.assertRaises(CycleCryptoError) as leaked:
            upload_contract({"plaintext": "period started Tuesday", "cipher": CIPHER})
        self.assertNotIn("Tuesday", str(leaked.exception))
        with self.assertRaises(CycleCryptoError):
            upload_contract({"cipher": "AES-128-GCM", "keyBits": 128})
        with self.assertRaises(CycleCryptoError):
            upload_contract({"keyHex": "aa" * 32})
        with self.assertRaises(CycleCryptoError) as thin:
            upload_contract({"wrist_temperature": 0.2, "lh_surge": 14})
        self.assertNotIn("0.2", str(thin.exception))
        with self.assertRaises(CycleCryptoError):
            upload_contract({})
        body, blob = _sealed_body()
        contract = upload_contract(body)
        self.assertEqual(contract["cipher"], CIPHER)
        self.assertEqual(contract["keyBits"], KEY_BITS)
        self.assertEqual(contract["byteLength"], len(blob))
        self.assertEqual(contract["metadata"]["key-bits"], "256")

    def test_report_route_stamps_aes_256_without_logging_a_chart(self):
        class FakeS3:
            def __init__(self):
                self.calls = []

            def generate_presigned_url(self, ClientMethod, Params, ExpiresIn):
                self.calls.append((ClientMethod, Params, ExpiresIn))
                return f"https://uploads.test/{Params['Key']}"

        fake = FakeS3()
        body, blob = _sealed_body()
        response = cycle_routes.handle_post_cycle_report_upload(
            "user-abc",
            body,
            s3_client=fake,
            bucket_name="forge-uploads-test",
            now=datetime(2026, 9, 5, 12, 0, tzinfo=timezone.utc),
        )
        payload = json.loads(response["body"])
        self.assertEqual(payload["cipher"], "AES-256-GCM")
        self.assertEqual(payload["keyBits"], 256)
        self.assertEqual(fake.calls[0][1]["Metadata"]["cipher"], "AES-256-GCM")
        self.assertEqual(fake.calls[0][1]["Metadata"]["key-bits"], "256")
        self.assertEqual(fake.calls[0][1]["ServerSideEncryption"], "aws:kms")
        self.assertEqual(
            fake.calls[0][1]["ContentMD5"],
            base64.b64encode(hashlib.md5(blob).digest()).decode(),
        )
        os.environ["UPLOADS_BUCKET_NAME"] = "forge-uploads-test"
        with self.assertRaises(RouteError) as refused:
            cycle_routes.handle_post_cycle_report_upload(
                "user-abc",
                {
                    "contentType": "application/octet-stream",
                    "encrypted": True,
                    "plaintext": "cramps and a positive test",
                    "byteLength": 100,
                },
                s3_client=fake,
            )
        self.assertEqual(refused.exception.status_code, 400)
        self.assertNotIn("cramps", str(refused.exception))

    def test_route_key_authenticates_the_gcm_tag(self):
        key = os.urandom(32)
        os.environ["FORGE_CYCLE_VAULT_KEY"] = base64.b64encode(key).decode()
        blob = seal(bytes(range(64)), key)
        contract = upload_contract({
            "cipher": CIPHER,
            "keyBits": KEY_BITS,
            "byteLength": len(blob),
            "ciphertext": base64.b64encode(blob).decode(),
        })
        self.assertEqual(contract["byteLength"], len(blob))
        forged = bytes([1]) + (b"\x00" * 64) + b"%PDF-1.4 readable cycle report"
        with self.assertRaises(CycleCryptoError):
            upload_contract({
                "cipher": CIPHER,
                "keyBits": KEY_BITS,
                "byteLength": len(forged),
                "ciphertext": base64.b64encode(forged).decode(),
            })
        readable = seal(b"%PDF-1.4 readable cycle report", key)
        sealed_pdf = upload_contract({
            "cipher": CIPHER,
            "keyBits": KEY_BITS,
            "byteLength": len(readable),
            "ciphertext": base64.b64encode(readable).decode(),
        })
        rendered = json.dumps(sealed_pdf)
        self.assertEqual(sealed_pdf["byteLength"], len(readable))
        self.assertNotIn("readable cycle", rendered)
        self.assertNotIn("%PDF", rendered)
        self.assertNotIn(base64.b64encode(key).decode(), rendered)
        wrong = seal(b"%PDF-1.4 readable cycle report", os.urandom(32))
        with self.assertRaises(CycleCryptoError) as wrong_key:
            upload_contract({
                "cipher": CIPHER,
                "keyBits": KEY_BITS,
                "byteLength": len(wrong),
                "ciphertext": base64.b64encode(wrong).decode(),
            })
        self.assertNotIn("readable cycle", str(wrong_key.exception))


if __name__ == "__main__":
    unittest.main()
