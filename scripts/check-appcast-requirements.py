#!/usr/bin/env python3
"""Fail a release whose appcast would offer the update to Macs that cannot run it.

Sparkle hosts on an older macOS or an Intel Mac stay on their last compatible build
only when every appcast item carries the deployment floor and the Apple-silicon
requirement. `generate_appcast` derives both from the app it reads, so this check
catches a build that quietly regained an Intel slice or a lower floor.

A phased release also republishes the items of the live feed, so every item must point to
this repository's releases and be signed, and the groups still waiting must have an update.

    python3 scripts/check-appcast-requirements.py --minimum-system-version 15.0 \\
        --phased-rollout-interval 86400 --version 2.5.0 --previous-version 2.4.0 \\
        dist/appcast.xml
    python3 scripts/check-appcast-requirements.py --self-test
"""

from __future__ import annotations

import argparse
import sys
import xml.etree.ElementTree as ElementTree
from datetime import datetime, timedelta, timezone
from pathlib import Path

SPARKLE_NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
RELEASES_URL = "https://github.com/johnny4young/vitrine/releases/"
# Anything else, such as a channel or a maximum macOS version, could hide an update.
ITEM_ELEMENTS = set(
    "item title link pubDate enclosure version shortVersionString minimumSystemVersion "
    "hardwareRequirements phasedRolloutInterval informationalUpdate belowVersion".split()
)
ENCLOSURE_ATTRIBUTES = {"url", "length", "type", f"{{{SPARKLE_NAMESPACE}}}edSignature"}
DATE_FORMAT = "%a, %d %b %Y %H:%M:%S %z"


def _text(item: ElementTree.Element, tag: str) -> str:
    element = item.find(f"{{{SPARKLE_NAMESPACE}}}{tag}")
    return (element.text or "").strip() if element is not None else ""


def _version(text: str) -> tuple[int, ...]:
    return tuple(int(part) for part in text.split("."))


def _source_problems(items: list[ElementTree.Element]) -> list[str]:
    problems = []
    for item in items:
        name = _text(item, "shortVersionString")
        tags = [element.tag.split("}")[-1] for element in item.iter()]
        unexpected = {tag for tag in tags if tag not in ITEM_ELEMENTS or tags.count(tag) > 1}
        if unexpected:
            problems.append(f"{name}: unexpected or repeated {', '.join(sorted(unexpected))}")
        if item.findtext("link") != f"{RELEASES_URL}tag/v{name}":
            problems.append(f"{name}: the link is not the page of release v{name}")
        enclosure = item.find("enclosure")
        attributes = {} if enclosure is None else enclosure.attrib
        if attributes.get("url") != f"{RELEASES_URL}download/v{name}/Vitrine-{name}.dmg":
            problems.append(f"{name}: the enclosure is not the DMG of release v{name}")
        elif set(attributes) != ENCLOSURE_ATTRIBUTES or not all(attributes.values()):
            problems.append(f"{name}: the enclosure needs only url, length, type and edSignature")
    return problems


def _rollout_problems(
    items: list[ElementTree.Element],
    newest: ElementTree.Element,
    interval: int,
    version: str,
    previous_version: str,
) -> list[str]:
    problems = []
    found_version = _text(newest, "shortVersionString")
    if found_version != version:
        problems.append(f"the newest build is {found_version}, expected {version}")
    found = _text(newest, "phasedRolloutInterval")
    if found != str(interval):
        problems.append(f"phasedRolloutInterval is {found or 'missing'}, expected {interval}")
    if interval == 0:
        if len(items) != 1:
            problems.append("an urgent release must be the only item")
        return problems
    if previous_version not in [_text(item, "shortVersionString") for item in items]:
        problems.append(
            f"the live feed does not offer {previous_version or 'the previous release'}: "
            "see 'When the feed check fails' in docs/RELEASING.md"
        )
    if all(_text(item, "phasedRolloutInterval") not in ("", "0") for item in items):
        problems.append("no item is open to every rollout group, so later groups get no update")
    return problems


def appcast_problems(
    appcast_xml: str,
    minimum_system_version: str,
    expected_bundle_identifier: str | None = None,
    phased_rollout_interval: int | None = None,
    version: str = "",
    previous_version: str = "",
) -> list[str]:
    if "<!DOCTYPE" in appcast_xml or "<!ENTITY" in appcast_xml:
        return ["appcast must not declare a DTD or XML entities"]
    root = ElementTree.fromstring(appcast_xml)
    channel = root.find("./channel")
    if channel is None or len(root) != 1:
        return ["appcast must have one channel"]
    items = channel.findall("./item")
    if not items:
        return ["appcast has no items"]
    try:
        builds = [int(_text(item, "version")) for item in items]
        floors = [_version(_text(item, "minimumSystemVersion")) for item in items]
        dates = [datetime.strptime(item.findtext("pubDate") or "", DATE_FORMAT) for item in items]
        for item in items:
            _version(_text(item, "shortVersionString"))
    except ValueError:
        return ["every item needs a pubDate and numeric versions and minimumSystemVersion"]
    if len(set(builds)) != len(builds):
        return ["two items have the same sparkle:version"]
    newest = items[builds.index(max(builds))]
    problems = _source_problems(items)
    for item, floor in zip(items, floors):
        name = _text(item, "shortVersionString") or _text(item, "version")
        # An earlier item keeps the floor it was released with, which may be lower.
        expected_floor = _version(minimum_system_version)
        if floor > expected_floor or (item is newest and floor != expected_floor):
            problems.append(
                f"{name}: minimumSystemVersion is {_text(item, 'minimumSystemVersion')}, "
                f"expected {minimum_system_version}"
            )
        requirements = [
            value.strip().lower() for value in _text(item, "hardwareRequirements").split(",")
        ]
        if "arm64" not in requirements:
            problems.append(f"{name}: hardwareRequirements must include arm64")
    if phased_rollout_interval is not None:
        # An old date, kept from an item already in the live feed, opens every group at once.
        now = datetime.now(timezone.utc)
        if max(dates) > now or now - dates[items.index(newest)] > timedelta(days=1):
            problems.append("a pubDate is in the future, or the newest is over a day old")
        problems += _rollout_problems(
            items, newest, phased_rollout_interval, version, previous_version
        )
    if expected_bundle_identifier is not None:
        expected = expected_bundle_identifier.strip()
        if not expected:
            problems.append("expected bundleIdentifier must not be empty")
        else:
            elements = channel.findall(f"{{{SPARKLE_NAMESPACE}}}bundleIdentifier")
            values = [(element.text or "").strip() for element in elements]
            if not elements:
                problems.append(f"channel: bundleIdentifier is missing, expected {expected}")
            elif any(not value for value in values) or set(values) != {expected}:
                found = ", ".join(value or "<empty>" for value in values)
                problems.append(f"channel: bundleIdentifier is {found}, expected {expected}")
    return problems


SAMPLE_APPCAST = """<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <sparkle:bundleIdentifier>com.johnny4young.vitrine</sparkle:bundleIdentifier>
        <item>
            <title>1.4.0</title>
            <link>https://github.com/johnny4young/vitrine/releases/tag/v1.4.0</link>
            <pubDate>Sat, 19 Dec 2026 16:12:42 +0000</pubDate>
            <sparkle:version>40</sparkle:version>
            <sparkle:shortVersionString>1.4.0</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
            <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
            <enclosure length="1" type="application/octet-stream" sparkle:edSignature="c2ln//=="
        url="https://github.com/johnny4young/vitrine/releases/download/v1.4.0/Vitrine-1.4.0.dmg"/>
        </item>
    </channel>
</rss>
"""


def run_self_test() -> int:
    def expect(condition: bool, label: str) -> None:
        if not condition:
            raise RuntimeError(f"appcast-requirements self-test failed: {label}")

    expect(
        appcast_problems(SAMPLE_APPCAST, "15.0", "com.johnny4young.vitrine") == [],
        "a compliant channel and item passes",
    )
    expect(len(appcast_problems(SAMPLE_APPCAST, "26.0")) == 1, "a different floor fails")
    expect(
        len(appcast_problems(SAMPLE_APPCAST, "15.0", "com.example.other")) == 1,
        "a different bundle identifier fails",
    )
    expect(
        len(appcast_problems(SAMPLE_APPCAST, "15.0", "")) == 1,
        "an empty expected bundle identifier fails",
    )
    missing_bundle_id = SAMPLE_APPCAST.replace(
        "<sparkle:bundleIdentifier>com.johnny4young.vitrine</sparkle:bundleIdentifier>", ""
    )
    expect(
        len(appcast_problems(missing_bundle_id, "15.0", "com.johnny4young.vitrine")) == 1,
        "a missing bundle identifier fails",
    )
    empty_bundle_id = SAMPLE_APPCAST.replace(
        "<sparkle:bundleIdentifier>com.johnny4young.vitrine</sparkle:bundleIdentifier>",
        "<sparkle:bundleIdentifier>   </sparkle:bundleIdentifier>",
    )
    expect(
        len(appcast_problems(empty_bundle_id, "15.0", "com.johnny4young.vitrine")) == 1,
        "an empty channel bundle identifier fails",
    )
    extra_bundle_id = SAMPLE_APPCAST.replace(
        "<sparkle:bundleIdentifier>com.johnny4young.vitrine</sparkle:bundleIdentifier>",
        "<sparkle:bundleIdentifier>com.johnny4young.vitrine</sparkle:bundleIdentifier>\n"
        "        <sparkle:bundleIdentifier>com.example.other</sparkle:bundleIdentifier>",
    )
    expect(
        len(appcast_problems(extra_bundle_id, "15.0", "com.johnny4young.vitrine")) == 1,
        "an extra mismatched channel bundle identifier fails",
    )
    intel = SAMPLE_APPCAST.replace(
        "<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>", ""
    )
    expect(len(appcast_problems(intel, "15.0")) == 1, "a missing arm64 requirement fails")
    empty = SAMPLE_APPCAST[: SAMPLE_APPCAST.index("<item>")] + "</channel>\n</rss>\n"
    expect(appcast_problems(empty, "15.0") == ["appcast has no items"], "no items fails")
    doctype = SAMPLE_APPCAST.replace("<rss", '<!DOCTYPE rss [<!ENTITY a "a">]>\n<rss', 1)
    expect(len(appcast_problems(doctype, "15.0")) == 1, "a DTD is rejected")

    head, rest = SAMPLE_APPCAST.split("<item>")
    sample, tail = rest.split("</channel>")
    sample = f"<item>{sample}"

    def feed(*items: str) -> str:
        return f"{head}{''.join(items)}</channel>{tail}"

    sample_date = "Sat, 19 Dec 2026 16:12:42 +0000"

    def date(days: int) -> str:
        return (datetime.now(timezone.utc) + timedelta(days=days)).strftime(DATE_FORMAT)

    def item(build: int, minor: int, interval: str | None = "86400", days: int = 0) -> str:
        body = sample.replace(">40<", f">{build}<").replace("1.4.0", f"1.{minor}.0")
        body = body.replace(sample_date, date(days))
        if interval is None:
            return body
        tag = "sparkle:phasedRolloutInterval"
        return body.replace("<pubDate>", f"<{tag}>{interval}</{tag}><pubDate>")

    def passes(label: str, *items: str, interval: int = 86400, count: int = 0) -> None:
        problems = appcast_problems(feed(*items), "15.0", None, interval, "1.10.0", "1.9.0")
        expect(len(problems) == count, f"{label}: expected {count} problems, got {problems}")

    def fails(label: str, *items: str, interval: int = 86400) -> None:
        passes(label, *items, interval=interval, count=1)

    # Builds 9 and 10 catch an alphabetical comparison.
    new, old, urgent = item(10, 10), item(9, 9, None), item(10, 10, "0")
    passes("a phased release after an open one", new, old)
    passes("a phased release after an urgent one, in any order", item(9, 9, "0"), new)
    passes("several phased releases", new, item(9, 9), item(8, 8, None))
    passes("an urgent release alone", urgent, interval=0)
    fails("an urgent release with an earlier item", urgent, old, interval=0)
    fails("a phased urgent release", new, interval=0)
    fails("a missing interval", item(10, 10, None), old)
    fails("a different interval", item(10, 10, "60"), old)
    fails("a missing date", new.replace("pubDate>", "title>"), old)
    fails("a new item with an old date", item(10, 10, days=-2), old)
    fails("a new item with a future date", item(10, 10, days=1), old)
    fails("an earlier item with a future date", new, item(9, 9, None, days=1))
    passes("an earlier item with an old date", new, item(9, 9, None, days=-300))
    fails("a feed without the previous release", new, item(8, 8, None))
    fails("a feed that is phased throughout", new, item(9, 9))
    fails("a build that is not the newest", item(8, 10), item(9, 9), item(7, 7, None))
    fails("a repeated build", new, item(10, 9, None))
    fails("a build that is not a number", new, old.replace(">9<", ">9.x<"))
    fails("a missing floor", new, old.replace(">15.0<", "><"))
    fails("an earlier item with a higher floor", new, old.replace(">15.0<", ">15.1<"))
    passes("an earlier item with a lower floor", new, old.replace(">15.0<", ">14.0<"))
    fails("a new item with a lower floor", new.replace(">15.0<", ">14.0<"), old)
    fails("an unsigned item", new, old.replace('sparkle:edSignature="c2ln//=="', ""))
    fails("an empty signature", new, old.replace("c2ln//==", ""))
    fails("a file of another release", new, old.replace("/v1.9.0/", "/v1.8.0/"))
    fails("an item without a file", new, old[: old.index("<enclosure")] + "</item>")
    marker = "<sparkle:informationalUpdate><sparkle:belowVersion>34</sparkle:belowVersion>"
    marked = old.replace("<pubDate>", f"{marker}</sparkle:informationalUpdate><pubDate>")
    passes("an informational marker", new, marked)
    for extra in (
        "<sparkle:channel>beta</sparkle:channel>",
        "<sparkle:maximumSystemVersion>10.0</sparkle:maximumSystemVersion>",
        "<sparkle:releaseNotesLink>//example.com/</sparkle:releaseNotesLink>",
        "<title>1.9.0</title>",
    ):
        fails(f"an item with {extra}", new, old.replace("<pubDate>", f"{extra}<pubDate>"))
    for page in ("//example.com/", f"{RELEASES_URL}../../../example/tag/v1.9.0"):
        fails(f"a link to {page}", new, old.replace(f"{RELEASES_URL}tag/v1.9.0", page))
    fails("a file outside its release", new, old.replace("/v1.9.0/V", "/v1.9.0/../../V"))
    fails("an enclosure for another system", new, old.replace("length=", 'sparkle:os="x" length='))
    fails("a path as a version", new, old, item(8, 8, None).replace("1.8.0", "../1.8.0"))
    fails("a second channel", new, old, f"</channel><channel>{old}")
    print("Appcast requirement checks passed.")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("appcast", nargs="?", type=Path)
    parser.add_argument("--minimum-system-version")
    parser.add_argument("--bundle-identifier")
    parser.add_argument("--phased-rollout-interval", type=int, metavar="SECONDS")
    parser.add_argument("--version", help="the release that the newest item must be")
    parser.add_argument("--previous-version", default="", help="needed unless the interval is 0")
    parser.add_argument("--self-test", action="store_true")
    arguments = parser.parse_args(argv)

    if arguments.self_test:
        return run_self_test()
    if arguments.appcast is None or not arguments.minimum_system_version:
        parser.error("an appcast path and --minimum-system-version are required")
    if arguments.bundle_identifier is not None and not arguments.bundle_identifier.strip():
        parser.error("--bundle-identifier must not be empty")
    if arguments.phased_rollout_interval is None or not arguments.version:
        parser.error("--phased-rollout-interval and --version are required")

    problems = appcast_problems(
        arguments.appcast.read_text(encoding="utf-8"),
        arguments.minimum_system_version,
        arguments.bundle_identifier,
        arguments.phased_rollout_interval,
        arguments.version,
        arguments.previous_version,
    )
    for problem in problems:
        print(f"::error title=Appcast requirements::{problem}")
    if problems:
        return 1
    print(f"Every appcast item requires macOS {arguments.minimum_system_version}+ on arm64.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
