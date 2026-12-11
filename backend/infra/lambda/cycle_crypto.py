"""AES-256-GCM box layout shared with the on-device CycleVault.

Box layout matches CryptoKit AES.GCM combined:

    version (1 byte, value 1) || nonce (12) || ciphertext || tag (16)

``seal`` and ``open_box`` exist so tests can prove that layout. The report
route never calls them. It does not read a vault key, and this module has
no environment key and no key constant. Plaintext, ciphertext, and keys
are never logged.
"""

from __future__ import annotations

import base64
import os

CIPHER = "AES-256-GCM"
KEY_BITS = 256
BOX_VERSION = 1
NONCE_BYTES = 12
TAG_BYTES = 16

# The phone seals the box. The route accepts the hash contract and nothing else.
_ALLOWED_BODY_FIELDS = frozenset(
    {
        "contentType",
        "encrypted",
        "cipher",
        "keyBits",
        "boxVersion",
        "byteLength",
        "contentMd5",
    }
)


class CycleCryptoError(ValueError):
    """Rejected cycle ciphertext. The message never includes key or chart bytes."""


def generate_key() -> bytes:
    return os.urandom(32)


def seal(plaintext: bytes, key: bytes, nonce: bytes | None = None) -> bytes:
    """Seal with AES-256-GCM. ``plaintext`` is not logged."""
    _require_key(key)
    if nonce is None:
        nonce = os.urandom(NONCE_BYTES)
    if len(nonce) != NONCE_BYTES:
        raise CycleCryptoError("AES-GCM nonce must be 12 bytes.")
    body = _aesgcm(key).encrypt(nonce, plaintext, None)
    return bytes([BOX_VERSION]) + nonce + body


def open_box(boxed: bytes, key: bytes) -> bytes:
    """Open a vault box. Failures do not include the box or the key."""
    _require_key(key)
    if len(boxed) < 1 + NONCE_BYTES + TAG_BYTES or boxed[0] != BOX_VERSION:
        raise CycleCryptoError("Not an AES-256-GCM cycle box.")
    nonce = boxed[1 : 1 + NONCE_BYTES]
    body = boxed[1 + NONCE_BYTES :]
    try:
        return _aesgcm(key).decrypt(nonce, body, None)
    except Exception as exc:
        raise CycleCryptoError("AES-256-GCM open failed.") from exc


def upload_contract(body: dict) -> dict:
    """Validate report-upload metadata.

    The phone seals the box and keeps the key. This function never opens a
    box and never reads a key. Unknown fields are refused so a chart, a
    key, or a window length cannot ride along under a new name. It does
    not log ``body``.
    """
    if not isinstance(body, dict):
        raise CycleCryptoError("The server never accepts the chart or a key.")
    if any(name not in _ALLOWED_BODY_FIELDS for name in body):
        raise CycleCryptoError("The server never accepts the chart or a key.")
    cipher = str(body.get("cipher") or "").strip()
    if cipher != CIPHER:
        raise CycleCryptoError("Only AES-256-GCM ciphertext is accepted.")
    try:
        key_bits = int(body.get("keyBits") or 0)
    except (TypeError, ValueError) as exc:
        raise CycleCryptoError("keyBits must be 256.") from exc
    if key_bits != KEY_BITS:
        raise CycleCryptoError("keyBits must be 256.")
    try:
        box_version = int(body.get("boxVersion") or 0)
    except (TypeError, ValueError) as exc:
        raise CycleCryptoError("boxVersion must be 1.") from exc
    if box_version != BOX_VERSION:
        raise CycleCryptoError("boxVersion must be 1.")
    try:
        claimed = int(body.get("byteLength") or 0)
    except (TypeError, ValueError) as exc:
        raise CycleCryptoError("byteLength must be an integer.") from exc
    if claimed <= 0:
        raise CycleCryptoError("byteLength must be an integer.")
    digest = _content_md5(body.get("contentMd5"))
    return {
        "cipher": CIPHER,
        "keyBits": KEY_BITS,
        "boxVersion": BOX_VERSION,
        "byteLength": claimed,
        "contentMd5": digest,
        "metadata": {
            "cipher": CIPHER,
            "key-bits": str(KEY_BITS),
            "box-version": str(BOX_VERSION),
        },
    }


def _content_md5(raw: object) -> str:
    if not isinstance(raw, str) or not raw.strip():
        raise CycleCryptoError("contentMd5 is required.")
    try:
        digest = base64.b64decode(raw.strip(), validate=True)
    except Exception as exc:
        raise CycleCryptoError("contentMd5 must be base64.") from exc
    if len(digest) != 16:
        raise CycleCryptoError("contentMd5 must be an MD5 digest.")
    return raw.strip()


def _require_key(key: bytes) -> None:
    if not isinstance(key, (bytes, bytearray)) or len(key) != 32:
        raise CycleCryptoError("Cycle vault key must be 256 bits.")


def _aesgcm(key: bytes):
    try:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    except ModuleNotFoundError as exc:
        raise CycleCryptoError("AES-256-GCM is unavailable.") from exc
    return AESGCM(bytes(key))
