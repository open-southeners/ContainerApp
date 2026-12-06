#!/usr/bin/env python3
"""Write the Sparkle appcast for one release.

    scripts/make-appcast.py <version> <zip> <ed-signature> <output.xml>

The appcast is published as the `appcast.xml` asset of each GitHub release; the app's
`SUFeedURL` points at the latest release's copy, so it always lists just the newest
version. The release notes come from that version's CHANGELOG.md section, turned into
simple HTML. `<ed-signature>` is the zip's EdDSA signature from Sparkle's
`sign_update -p` (the release workflow signs it with the `SPARKLE_PRIVATE_KEY` secret).
"""

import html
import re
import sys
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPOSITORY = "https://github.com/open-southeners/ContainerApp"
MINIMUM_SYSTEM_VERSION = "26.0"


def changelog_section(changelog: str, version: str) -> str:
    """The body of `## [version]` up to the next `## ` heading."""
    match = re.search(
        rf"^## \[{re.escape(version)}\][^\n]*\n(.*?)(?=^## |^\[[^\]]+\]: |\Z)",
        changelog,
        flags=re.M | re.S,
    )
    if not match:
        raise SystemExit(f"error: CHANGELOG.md has no section for {version}")
    return match.group(1).strip()


def inline(text: str) -> str:
    """Escapes `text` and renders `code`, **bold** and [links](url)."""
    parts = re.split(r"(`[^`]*`)", text)
    out = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) > 1:
            out.append(f"<code>{html.escape(part[1:-1])}</code>")
            continue
        part = html.escape(part, quote=False)
        part = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", part)
        part = re.sub(
            r"\[([^\]]+)\]\((https?://[^)\s]+)\)",
            lambda m: f'<a href="{html.escape(m.group(2))}">{m.group(1)}</a>',
            part,
        )
        out.append(part)
    return "".join(out)


def notes_html(markdown: str) -> str:
    """Keep a Changelog markdown (headings, bullets, paragraphs) as HTML."""
    out, in_list = [], False
    for line in markdown.splitlines():
        stripped = line.strip()
        bullet = re.match(r"^[-*] (.*)", stripped)
        if in_list and not bullet:
            out.append("</ul>")
            in_list = False
        if not stripped:
            continue
        if heading := re.match(r"^#{3,} (.*)", stripped):
            out.append(f"<h3>{inline(heading.group(1))}</h3>")
        elif bullet:
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(bullet.group(1))}</li>")
        else:
            out.append(f"<p>{inline(stripped)}</p>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def appcast(version: str, length: int, signature: str, notes: str, published: datetime) -> str:
    url = f"{REPOSITORY}/releases/download/{version}/ContainerApp-{version}.zip"
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Container</title>
    <link>{REPOSITORY}</link>
    <description>The latest version of Container.</description>
    <language>en</language>
    <item>
      <title>Version {html.escape(version)}</title>
      <pubDate>{format_datetime(published)}</pubDate>
      <sparkle:version>{html.escape(version)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{MINIMUM_SYSTEM_VERSION}</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <sparkle:fullReleaseNotesLink>{REPOSITORY}/releases/tag/{html.escape(version)}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[
{notes.replace("]]>", "]]&gt;")}
      ]]></description>
      <enclosure url="{html.escape(url)}" length="{length}" type="application/octet-stream" sparkle:edSignature="{html.escape(signature)}"/>
    </item>
  </channel>
</rss>
"""


def main() -> None:
    if len(sys.argv) != 5:
        raise SystemExit(__doc__.strip().splitlines()[2].strip())
    version, zip_path, signature, output = sys.argv[1:]
    signature = signature.strip()
    if not re.fullmatch(r"[A-Za-z0-9+/]+={0,2}", signature):
        raise SystemExit("error: the EdDSA signature should be the base64 string `sign_update -p` prints")
    length = Path(zip_path).stat().st_size
    notes = notes_html(changelog_section((ROOT / "CHANGELOG.md").read_text(), version))
    Path(output).write_text(appcast(version, length, signature, notes, datetime.now(timezone.utc)))
    print(f"Wrote {output} for {version} ({length} bytes)")


if __name__ == "__main__":
    main()
