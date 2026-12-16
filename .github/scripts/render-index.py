#!/usr/bin/env python3
"""Render the gh-pages landing page (index.html) from the README markdown.

    render-index.py <README.md>  > index.html

The page is generated from the same text as the README, so the two cannot
drift. It supports exactly the markdown used in docs/gh-pages-README.md:
headings (#, ##), paragraphs, bullet and numbered lists (with indented
continuation text and fenced code inside an item), fenced code, inline code,
bold and links. Anything else is shown as plain escaped text. Static HTML only,
no JavaScript.
"""
import html
import re
import sys


def inline(text):
    """Escape, then apply inline code, bold and links (code is protected first)."""
    parts = re.split(r"(`[^`]+`)", text)
    out = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) >= 2:
            out.append("<code>" + html.escape(part[1:-1]) + "</code>")
            continue
        esc = html.escape(part)
        esc = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", esc)
        esc = re.sub(
            r"\[([^\]]+)\]\(([^)\s]+)\)",
            lambda m: '<a href="%s">%s</a>' % (html.escape(m.group(2), quote=True), m.group(1)),
            esc,
        )
        out.append(esc)
    return "".join(out)


def render(lines):
    title = None
    body = []
    i = 0
    n = len(lines)

    def fence_block(start, indent):
        """Collect a fenced block starting at lines[start] (which is the opening fence)."""
        code = []
        j = start + 1
        while j < n:
            raw = lines[j]
            if raw.strip().startswith("```"):
                return code, j + 1
            code.append(raw[indent:] if raw[:indent].strip() == "" else raw.lstrip())
            j += 1
        return code, j

    while i < n:
        line = lines[i]
        stripped = line.strip()
        if not stripped:
            i += 1
            continue
        if stripped.startswith("```"):
            indent = len(line) - len(line.lstrip())
            code, i = fence_block(i, indent)
            body.append("<pre><code>%s</code></pre>" % html.escape("\n".join(code)))
            continue
        if line.startswith("# "):
            text = line[2:].strip()
            if title is None:
                title = text
            body.append("<h1>%s</h1>" % inline(text))
            i += 1
            continue
        if line.startswith("## "):
            body.append("<h2>%s</h2>" % inline(line[3:].strip()))
            i += 1
            continue
        m_ul = re.match(r"^(-|\*) +(.*)", line)
        m_ol = re.match(r"^(\d+)\. +(.*)", line)
        if m_ul or m_ol:
            tag = "ul" if m_ul else "ol"
            items = []
            while i < n:
                cur = lines[i]
                if not cur.strip():
                    # A blank line may separate items or end the list.
                    nxt = lines[i + 1] if i + 1 < n else ""
                    if nxt.startswith("   ") or re.match(r"^(\d+)\. +", nxt) or re.match(r"^(-|\*) +", nxt):
                        i += 1
                        continue
                    break
                mu = re.match(r"^(-|\*) +(.*)", cur)
                mo = re.match(r"^(\d+)\. +(.*)", cur)
                if (tag == "ul" and mu) or (tag == "ol" and mo):
                    text = (mu or mo).group(2 if mu else 2)
                    parts = [inline(text)]
                    i += 1
                    # Continuation lines and fenced code belong to this item.
                    while i < n and (lines[i].startswith("   ") or not lines[i].strip()):
                        if not lines[i].strip():
                            nxt = lines[i + 1] if i + 1 < n else ""
                            if nxt.startswith("   "):
                                i += 1
                                continue
                            break
                        sub = lines[i].strip()
                        if sub.startswith("```"):
                            indent = len(lines[i]) - len(lines[i].lstrip())
                            code, i = fence_block(i, indent)
                            parts.append("<pre><code>%s</code></pre>" % html.escape("\n".join(code)))
                            continue
                        parts.append(inline(sub))
                        i += 1
                    items.append("<li>%s</li>" % " ".join(parts))
                    continue
                break
            body.append("<%s>%s</%s>" % (tag, "".join(items), tag))
            continue
        # Paragraph: consecutive plain lines.
        para = [stripped]
        i += 1
        while i < n and lines[i].strip() and not re.match(r"^(#|-|\*|\d+\.|```)", lines[i].strip()):
            para.append(lines[i].strip())
            i += 1
        body.append("<p>%s</p>" % inline(" ".join(para)))
    return title or "SBFspot Debian packages", body


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: render-index.py <README.md>")
    with open(sys.argv[1], encoding="utf-8") as f:
        lines = f.read().splitlines()
    title, body = render(lines)
    print("<!DOCTYPE html>")
    print('<html lang="en">')
    print("<head>")
    print('<meta charset="utf-8">')
    print('<meta name="viewport" content="width=device-width, initial-scale=1">')
    print("<title>%s</title>" % html.escape(title))
    print("<style>body{font-family:system-ui,sans-serif;max-width:48em;margin:2em auto;padding:0 1em;line-height:1.5}"
          "code,pre{font-family:ui-monospace,monospace}pre{background:#f4f4f4;padding:.6em;overflow-x:auto}</style>")
    print("</head>")
    print("<body>")
    print("\n".join(body))
    print("<p><small>Generated from README.md on each publish.</small></p>")
    print("</body>")
    print("</html>")


if __name__ == "__main__":
    main()
