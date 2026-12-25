import base64
import hashlib
import json
import os
import unittest
from datetime import datetime, timezone
from pathlib import Path

import _bootstrap

_bootstrap.load()

from cycle_crypto import (  # noqa: E402
    CIPHER,
    KEY_BITS,
    CycleCryptoError,
    generate_key,
    open_box,
    seal,
    upload_contract,
)


from http_responses import RouteError  # noqa: E402
from routes import cycle as cycle_routes  # noqa: E402


def _metadata_body(blob: bytes | None = None):
    blob = blob if blob is not None else bytes(range(64))
    return {
        "contentType": "application/octet-stream",
        "encrypted": True,
        "cipher": CIPHER,
        "keyBits": KEY_BITS,
        "boxVersion": 1,
        "byteLength": len(blob),
        "contentMd5": base64.b64encode(hashlib.md5(blob, usedforsecurity=False).digest()).decode(),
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

    def test_seal_matches_the_phone_box_and_there_is_no_server_key(self):
        key = bytes(range(32))
        boxed = seal(b"forge-cycle-box", key, nonce=b"0123456789ab")
        self.assertEqual(
            boxed.hex(),
            "01303132333435363738396162517e2014330aea7ef4533696ca04f2d3fc5880db5979a5fc14c2090fc9e02c",
        )
        self.assertEqual(open_box(boxed, key), b"forge-cycle-box")
        source = Path(__file__).resolve().parents[1].joinpath("infra/lambda/cycle_crypto.py").read_text()
        route = Path(__file__).resolve().parents[1].joinpath("infra/lambda/routes/cycle.py").read_text()
        for name in ("FORGE_CYCLE_VAULT_KEY", "key_from_env", "assert_box_structure"):
            self.assertNotIn(name, source)
            self.assertNotIn(name, route)
        with self.assertRaises(CycleCryptoError):
            seal(b"forge-cycle-box", b"short")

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
        with self.assertRaises(CycleCryptoError) as chart:
            upload_contract({"ciphertext": base64.b64encode(b"period started").decode(), "cipher": CIPHER})
        self.assertNotIn("period started", str(chart.exception))
        with self.assertRaises(CycleCryptoError) as window:
            upload_contract({**_metadata_body()[0], "windowMonths": 12})
        self.assertNotIn("12", str(window.exception))
        body, blob = _metadata_body()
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
        body, blob = _metadata_body()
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
            base64.b64encode(hashlib.md5(blob, usedforsecurity=False).digest()).decode(),
        )
        self.assertEqual(fake.calls[0][1]["ContentLength"], len(blob))
        self.assertNotIn("windowMonths", fake.calls[0][1]["Metadata"])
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

    def test_route_never_opens_a_phone_sealed_box(self):
        route = Path(__file__).resolve().parents[1].joinpath("infra/lambda/routes/cycle.py").read_text()
        crypto = Path(__file__).resolve().parents[1].joinpath("infra/lambda/cycle_crypto.py").read_text()
        self.assertNotIn("open_box", route)
        self.assertNotIn("seal(", route)
        contract = crypto.split("def upload_contract", 1)[1].split("\ndef ", 1)[0]
        self.assertNotIn("open_box", contract)
        self.assertNotIn("seal(", contract)
        body, blob = _metadata_body()
        os.environ.pop("FORGE_CYCLE_VAULT_KEY", None)
        contract_body = upload_contract(body)
        self.assertEqual(contract_body["byteLength"], len(blob))
        self.assertEqual(contract_body["contentMd5"], body["contentMd5"])


if __name__ == "__main__":
    unittest.main()
