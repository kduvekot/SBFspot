#!/usr/bin/env python3
"""Tests for render-index.py: run with `python3 -I .github/scripts/test-render-index.py`.

Checks the rendering contract (static HTML, no script, escaped text, links
kept, one page title) and that the landing page built from docs/gh-pages-README.md
contains every link and code span of that README.
"""
import html
import importlib.util
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
README = os.path.join(ROOT, "docs", "gh-pages-README.md")

spec = importlib.util.spec_from_file_location("render_index", os.path.join(HERE, "render-index.py"))
ri = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ri)


def render_text(text):
    title, body = ri.render(text.splitlines())
    return title, "\n".join(body)


class RenderTests(unittest.TestCase):
    def test_no_script_and_escaped(self):
        _, body = render_text("# T\n\n<script>alert(1)</script> & more")
        self.assertNotIn("<script>", body)
        self.assertIn("&lt;script&gt;", body)
        self.assertIn("&amp;", body)

    def test_link_and_code(self):
        _, body = render_text("# T\n\nSee [docs](https://example.org/x) and `apt update`.")
        self.assertIn('<a href="https://example.org/x">docs</a>', body)
        self.assertIn("<code>apt update</code>", body)

    def test_title_from_heading(self):
        title, _ = render_text("# My Title\n\ntext")
        self.assertEqual(title, "My Title")


class ReadmeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with open(README, encoding="utf-8") as f:
            cls.text = f.read()
        cls.title, cls.body = render_text(cls.text)

    def test_every_link_is_rendered(self):
        for label, url in re.findall(r"\[([^\]]+)\]\(([^)\s]+)\)", self.text):
            self.assertIn('href="%s"' % html.escape(url, quote=True), self.body, url)

    def test_every_code_span_is_rendered(self):
        prose = re.sub(r"```.*?```", "", self.text, flags=re.DOTALL)
        for span in re.findall(r"`([^`\n]+)`", prose):
            self.assertIn("<code>%s</code>" % html.escape(span), self.body, span)

    def test_no_script(self):
        self.assertNotIn("<script", self.body.lower())


if __name__ == "__main__":
    unittest.main()
