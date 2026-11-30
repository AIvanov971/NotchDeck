#!/usr/bin/env python3
"""Adds one release to NotchDeck's Sparkle appcast (or replaces it if it's already there).

Used by .github/workflows/appcast.yml after a release is published:

    Scripts/update-appcast.py --appcast pages/appcast.xml \\
        --archive NotchDeck-macOS-v0.3.0.zip --signature "<sign_update -p output>" \\
        --short-version 0.3.0 --build 30099 --url https://github.com/.../NotchDeck-macOS-v0.3.0.zip \\
        --notes-file notes.md [--channel beta]

Newest release first; at most --keep items. The feed is signed afterwards with
`sign_update appcast.xml`; rewriting the file drops the old signature comment.
"""
import argparse
import email.utils
import os
import sys
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
FEED_URL = "https://aivanov971.github.io/NotchDeck/appcast.xml"


def s(tag: str) -> str:
    return f"{{{SPARKLE}}}{tag}"


def load(path: str) -> ET.ElementTree:
    if os.path.exists(path):
        return ET.parse(path)
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "NotchDeck"
    ET.SubElement(channel, "link").text = FEED_URL
    ET.SubElement(channel, "description").text = "Updates for NotchDeck for macOS"
    ET.SubElement(channel, "language").text = "en"
    return ET.ElementTree(rss)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--appcast", required=True)
    p.add_argument("--archive", required=True, help="the release zip (for its size)")
    p.add_argument("--signature", required=True, help="EdDSA signature from `sign_update -p`")
    p.add_argument("--short-version", required=True)
    p.add_argument("--build", required=True, help="CFBundleVersion")
    p.add_argument("--url", required=True, help="download URL of the zip")
    p.add_argument("--notes-file", help="release notes (Markdown)")
    p.add_argument("--channel", help="e.g. beta; omit for stable")
    p.add_argument("--min-os", default="14.0")
    p.add_argument("--pub-date", help="RFC 2822 date (default: now)")
    p.add_argument("--keep", type=int, default=30)
    a = p.parse_args()

    if not a.build.isdigit():
        sys.exit(f"--build must be a number, got {a.build!r}")
    signature = a.signature.strip()
    if not signature or " " in signature:
        sys.exit("--signature must be the bare signature (use `sign_update -p`)")

    tree = load(a.appcast)
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"{a.appcast} has no <channel>")

    # Replace an existing item for the same build (re-publishing a release).
    for item in channel.findall("item"):
        if item.findtext(s("version")) == a.build:
            channel.remove(item)

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {a.short_version}"
    ET.SubElement(item, "pubDate").text = a.pub_date or email.utils.formatdate(usegmt=True)
    ET.SubElement(item, s("version")).text = a.build
    ET.SubElement(item, s("shortVersionString")).text = a.short_version
    ET.SubElement(item, s("minimumSystemVersion")).text = a.min_os
    if a.channel:
        ET.SubElement(item, s("channel")).text = a.channel
    if a.notes_file:
        with open(a.notes_file, encoding="utf-8") as f:
            notes = f.read().strip()
        if notes:
            ET.SubElement(item, "description", {s("format"): "markdown"}).text = notes
    ET.SubElement(item, "enclosure", {
        "url": a.url,
        "length": str(os.path.getsize(a.archive)),
        "type": "application/octet-stream",
        s("edSignature"): signature,
    })

    # Insert after the channel's own elements, before older items.
    items = channel.findall("item")
    index = list(channel).index(items[0]) if items else len(channel)
    channel.insert(index, item)

    # Newest build first, then trim.
    items = sorted(channel.findall("item"), key=lambda i: int(i.findtext(s("version")) or 0), reverse=True)
    for old in channel.findall("item"):
        channel.remove(old)
    for kept in items[: a.keep]:
        channel.append(kept)

    ET.indent(tree, space="  ")
    tree.write(a.appcast, encoding="utf-8", xml_declaration=True)
    print(f"appcast: {a.short_version} (build {a.build}){' [' + a.channel + ']' if a.channel else ''} "
          f"-> {a.appcast}, {len(items[: a.keep])} item(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
