"""AES-256-GCM for cycle vault boxes and clinician-report ciphertext.

Box layout matches the on-device CycleVault (CryptoKit AES.GCM combined):

    version (1 byte, value 1) || nonce (12) || ciphertext || tag (16)

Keys are 32 bytes from the caller, from ``os.urandom``, or from
``FORGE_CYCLE_VAULT_KEY`` (base64). This file has no key constant.
Plaintext, ciphertext, and keys are never logged.
"""

from __future__ import annotations

import base64
import hashlib
import os

CIPHER = "AES-256-GCM"
KEY_BITS = 256
BOX_VERSION = 1
NONCE_BYTES = 12
TAG_BYTES = 16

# The on-device CyclePictureMerger is the only place these sources are combined.
# The server must not accept a vote that could override a thicker one.
_FORBIDDEN_BODY_FIELDS = (
    "plaintext",
    "pdf",
    "pdfBase64",
    "key",
    "keyHex",
    "nonce",
    "nonceHex",
    "flow",
    "spotting",
    "lh",
    "lh_surge",
    "bbt",
    "bbt_shift",
    "mucus",
    "peak_mucus",
    "symptoms",
    "wrist",
    "wrist_temperature",
    "skin",
    "skin_temperature",
    "resting_heart_rate",
    "hrv",
    "healthkit",
    "sources",
    "ciphertext",
)


class CycleCryptoError(ValueError):
    """Rejected cycle ciphertext. The message never includes key or chart bytes."""


def generate_key() -> bytes:
    return os.urandom(32)


def key_from_env(environ: dict | None = None) -> bytes:
    env = os.environ if environ is None else environ
    raw = (env.get("FORGE_CYCLE_VAULT_KEY") or "").strip()
    if not raw:
        raise CycleCryptoError("FORGE_CYCLE_VAULT_KEY is not set.")
    try:
        key = base64.b64decode(raw, validate=True)
    except Exception as exc:
        raise CycleCryptoError("FORGE_CYCLE_VAULT_KEY must be base64.") from exc
    if len(key) != 32:
        raise CycleCryptoError("Cycle vault key must be 256 bits.")
    return key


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


# Document signatures. Matched at any offset, not only the first 64 bytes.
_DOCUMENT_MARKERS = (
    b"%PDF",
    b"\x1f\x8b",  # gzip
    b"PK\x03\x04",  # zip local header
    b"PK\x05\x06",  # zip end of central directory
    b"PK\x07\x08",  # zip spanned archive
)


def assert_box_structure(blob: bytes, *, key: bytes | None = None) -> None:
    """Accept only a vault box this route authenticated.

    No vault key means the tag was not checked, so the body is rejected and
    nothing is signed. With the key, the GCM tag must authenticate. Opened
    bytes are discarded and never logged. A readable report, including a PDF
    or plain text, is not stored.
    """
    if key is None:
        raise CycleCryptoError("The server cannot authenticate this report without a vault key.")
    if not _is_versioned_vault_box(blob):
        raise CycleCryptoError("Ciphertext is not an AES-256-GCM vault box.")
    opened = open_box(blob, key)
    try:
        if _is_readable_report(opened):
            raise CycleCryptoError("The server does not store a chart it can read.")
    finally:
        del opened


def _is_versioned_vault_box(blob: bytes) -> bool:
    return bool(blob) and len(blob) >= 1 + NONCE_BYTES + TAG_BYTES + 1 and blob[0] == BOX_VERSION


def _contains_document(blob: bytes) -> bool:
    return any(marker in blob for marker in _DOCUMENT_MARKERS)


def _is_readable_report(blob: bytes) -> bool:
    """True for a chart someone can read without the device key. Does not log ``blob``."""
    if not blob or _contains_document(blob):
        return True
    sample = blob[:256]
    printable = sum(1 for byte in sample if 32 <= byte < 127 or byte in (9, 10, 13))
    if printable > (len(sample) * 85) // 100:
        return True
    try:
        decoded = base64.b64decode(blob, validate=True)
    except Exception:
        return False
    return _contains_document(decoded) or _is_readable_report(decoded) if decoded != blob else False


def upload_contract(body: dict) -> dict:
    """Validate report-upload metadata.

    The phone seals the box and keeps the key. This function never opens a
    box and never reads an environment key. It does not log ``body``.
    """
    for name in _FORBIDDEN_BODY_FIELDS:
        if body.get(name) not in (None, ""):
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


def content_md5(blob: bytes) -> str:
    """S3 Content-MD5 for the sealed box.

    The header is the base64 MD5 of the object bytes. That is the checksum
    S3 requires, not a password hash.
    """
    digest = hashlib.md5(blob, usedforsecurity=False).digest()
    return base64.b64encode(digest).decode("ascii")


def _decode_ciphertext(raw: object) -> bytes:
    if isinstance(raw, bytes):
        return raw
    if not isinstance(raw, str):
        raise CycleCryptoError("ciphertext must be base64.")
    try:
        return base64.b64decode(raw, validate=True)
    except Exception as exc:
        raise CycleCryptoError("ciphertext must be base64.") from exc


def _require_key(key: bytes) -> None:
    if not isinstance(key, (bytes, bytearray)) or len(key) != 32:
        raise CycleCryptoError("Cycle vault key must be 256 bits.")


def _aesgcm(key: bytes):
    try:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    except ModuleNotFoundError as exc:
        raise CycleCryptoError("AES-256-GCM is unavailable.") from exc
    return AESGCM(bytes(key))
