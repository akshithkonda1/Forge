"""Pin the stable id fragment in services.aria_context._slug.

SHA-1 here is not a security control. usedforsecurity=False keeps bandit's
high-severity check quiet. The digest must stay the same, because stored
memory and calendar ids were minted with this prefix.
"""

from __future__ import annotations

import hashlib
import inspect
import unittest

import _bootstrap

_bootstrap.load()

from services.aria_context import _slug  # noqa: E402

# sha1("sister's wedding")[:16]. Hardcoded so a switch of algorithm fails
# even if the test and the function start sharing a new hash.
SISTER_WEDDING = "3ed779e3c677a976"


class SlugTests(unittest.TestCase):
    def test_digest_matches_the_stored_sha1_prefix(self):
        self.assertEqual(_slug("sister's wedding"), SISTER_WEDDING)
        self.assertEqual(
            SISTER_WEDDING,
            hashlib.sha1(b"sister's wedding", usedforsecurity=False).hexdigest()[:16],
        )

    def test_normalization_does_not_change_existing_ids(self):
        self.assertEqual(_slug("  Sister's Wedding\n"), SISTER_WEDDING)

    def test_sha1_is_marked_not_a_security_control(self):
        source = inspect.getsource(_slug)
        self.assertIn("usedforsecurity=False", source)
        self.assertIn("hashlib.sha1", source)


if __name__ == "__main__":
    unittest.main()
