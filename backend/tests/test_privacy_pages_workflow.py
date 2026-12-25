"""The privacy page workflow publishes one file, and only from main."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

import _bootstrap

_bootstrap.load()

_WORKFLOW = Path(__file__).resolve().parents[2] / ".github" / "workflows" / "privacy-pages.yml"


def _code(text: str) -> str:
    return re.sub(r"(?m)^\s*#.*$", "", text)


class PrivacyPagesWorkflowTests(unittest.TestCase):
    def setUp(self):
        self.text = _code(_WORKFLOW.read_text(encoding="utf-8"))

    def test_a_pull_request_cannot_publish(self):
        self.assertNotIn("pull_request:", self.text)
        self.assertIn("branches: [main]", self.text)
        self.assertIn("github.ref == 'refs/heads/main'", self.text)

    def test_the_artifact_is_the_privacy_page_only(self):
        self.assertNotIn("path: docs", self.text)
        self.assertIn("path: _privacy_site", self.text)
        self.assertIn("docs/privacy.html", self.text)
        self.assertNotIn("contents: write", self.text)

    def test_pages_tokens_stay_on_the_deploy_job(self):
        workflow, _, jobs = self.text.partition("jobs:")
        self.assertNotIn("pages: write", workflow)
        self.assertNotIn("id-token: write", workflow)
        self.assertIn("pages: write", jobs)
        self.assertIn("id-token: write", jobs)


if __name__ == "__main__":
    unittest.main()
