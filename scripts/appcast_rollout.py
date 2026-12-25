#!/usr/bin/env python3
"""Keep earlier updates in a phased appcast until a newer one is open to every Mac.

Sparkle offers a Mac the newest item its rollout group can already install. A feed that
holds only a phased release therefore offers the later groups nothing: they lose the
version, or the urgent fix, that they were about to get. This copies items from the live
feed, newest first, up to and including the first one that is open to every group.

    python3 scripts/appcast_rollout.py --previous live-appcast.xml dist/appcast.xml
    python3 scripts/appcast_rollout.py --self-test
"""

from __future__ import annotations

import argparse
import sys
import xml.etree.ElementTree as ElementTree
from datetime import datetime, timedelta
from email.utils import parsedate_to_datetime
from pathlib import Path

SPARKLE_NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"

# NUM_UPDATE_GROUPS in Sparkle's SUPhasedUpdateGroupInfo.m.
ROLLOUT_GROUPS = 7


def rollout_intervals(item: ElementTree.Element) -> list[str]:
    elements = item.findall(f"{{{SPARKLE_NAMESPACE}}}phasedRolloutInterval")
    return [(element.text or "").strip() for element in elements]


def build_number(item: ElementTree.Element) -> int:
    return int(item.findtext(f"{{{SPARKLE_NAMESPACE}}}version") or "")


def publication_date(item: ElementTree.Element) -> datetime:
    text = (item.findtext("pubDate") or "").strip()
    try:
        date = parsedate_to_datetime(text)
    except (TypeError, ValueError):
        date = None
    if date is None or date.tzinfo is None:
        raise ValueError(f"build {build_number(item)} has no valid pubDate")
    return date


def is_open_to_every_group(item: ElementTree.Element, moment: datetime) -> bool:
    """Whether Sparkle offers `item` to the last rollout group at `moment`."""
    intervals = rollout_intervals(item)
    if not intervals:
        return True
    wait = timedelta(seconds=int(intervals[0]) * (ROLLOUT_GROUPS - 1))
    return publication_date(item) + wait <= moment


def _parse(appcast_xml: str) -> ElementTree.Element:
    if "<!DOCTYPE" in appcast_xml or "<!ENTITY" in appcast_xml:
        raise ValueError("appcast must not declare a DTD or XML entities")
    return ElementTree.fromstring(appcast_xml)


def keep_previous_updates(appcast_xml: str, previous_xml: str) -> str:
    """Return `appcast_xml`, which holds one new item, with the earlier items still needed."""
    ElementTree.register_namespace("sparkle", SPARKLE_NAMESPACE)
    root = _parse(appcast_xml)
    items = root.findall("./channel/item")
    if len(items) != 1:
        raise ValueError(f"the new appcast must have exactly one item, found {len(items)}")
    previous = sorted(
        _parse(previous_xml).findall("./channel/item"), key=build_number, reverse=True
    )
    if not previous:
        raise ValueError("the live appcast has no items")
    if build_number(previous[0]) >= build_number(items[0]):
        raise ValueError(
            f"the live appcast already offers build {build_number(previous[0])}, "
            f"so no Mac would update to build {build_number(items[0])}"
        )

    channel = root.find("channel")
    released = publication_date(items[0])
    oldest_needed = items[0]
    for item in previous:
        if is_open_to_every_group(oldest_needed, released):
            break
        channel.append(item)
        oldest_needed = item
    return ElementTree.tostring(root, encoding="unicode", xml_declaration=True)


def run_self_test() -> int:
    def expect(condition: bool, label: str) -> None:
        if not condition:
            raise RuntimeError(f"appcast-rollout self-test failed: {label}")

    def item(build: int, day: int, interval: int | None = 86400) -> str:
        phased = (
            f"<sparkle:phasedRolloutInterval>{interval}</sparkle:phasedRolloutInterval>"
            if interval is not None
            else ""
        )
        return (
            f"<item><pubDate>{day:02} Dec 2026 12:00:00 +0000</pubDate>"
            f"<sparkle:version>{build}</sparkle:version>{phased}"
            f'<enclosure url="https://example.invalid/{build}.dmg"'
            f' sparkle:edSignature="signature+{build}/=="/></item>'
        )

    def feed(*items: str) -> str:
        return (
            f'<rss xmlns:sparkle="{SPARKLE_NAMESPACE}" version="2.0"><channel>'
            f"{''.join(items)}</channel></rss>"
        )

    def builds(new: str, *previous: str) -> list[int]:
        kept = ElementTree.fromstring(keep_previous_updates(feed(new), feed(*previous)))
        return [build_number(entry) for entry in kept.findall("./channel/item")]

    def fails(new_feed: str, previous_feed: str) -> bool:
        try:
            keep_previous_updates(new_feed, previous_feed)
        except ValueError:
            return True
        return False

    phasing, open_to_all = item(9, 8), item(8, 1)
    expect(builds(item(10, 10), phasing, open_to_all) == [10, 9, 8], "a phasing update stays")
    expect(builds(item(10, 10), open_to_all, phasing) == [10, 9, 8], "order does not matter")
    expect(builds(item(10, 14), phasing, open_to_all) == [10, 9], "day 6 opens the last group")
    expect(builds(item(10, 13), phasing, open_to_all) == [10, 9, 8], "day 5 does not")
    urgent = item(9, 8, interval=0)
    expect(builds(item(10, 8), urgent, open_to_all) == [10, 9], "an urgent fix stays")
    expect(builds(item(10, 8), item(9, 8, None), open_to_all) == [10, 9], "no interval is open")
    expect(builds(item(10, 9, interval=0), phasing) == [10], "an urgent fix replaces the rest")

    kept = keep_previous_updates(feed(item(10, 10)), feed(phasing))
    entry = ElementTree.fromstring(kept).findall("./channel/item")[1]
    original = ElementTree.fromstring(feed(phasing)).find("./channel/item")
    expect(
        ElementTree.tostring(entry) == ElementTree.tostring(original),
        "a kept item is not changed",
    )

    expect(fails(feed(item(9, 10)), feed(phasing)), "a build that is already live fails")
    expect(fails(feed(item(8, 10)), feed(phasing)), "an older build fails")
    expect(fails(feed(item(10, 10)), feed()), "an empty live feed fails")
    expect(fails(feed(), feed(phasing)), "an empty new feed fails")
    expect(fails(feed(item(10, 10), item(11, 10)), feed(phasing)), "two new items fail")
    undated = phasing.replace("08 Dec 2026 12:00:00 +0000", "soon")
    expect(fails(feed(item(10, 10)), feed(undated, open_to_all)), "an invalid pubDate fails")
    doctype = '<!DOCTYPE rss [<!ENTITY a "a">]>' + feed(phasing)
    expect(fails(feed(item(10, 10)), doctype), "a DTD is rejected")
    print("Appcast rollout checks passed.")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("appcast", nargs="?", type=Path, help="the new appcast, rewritten")
    parser.add_argument("--previous", type=Path, help="the live appcast")
    parser.add_argument("--self-test", action="store_true")
    arguments = parser.parse_args(argv)

    if arguments.self_test:
        return run_self_test()
    if arguments.appcast is None or arguments.previous is None:
        parser.error("an appcast and --previous are required unless --self-test is given")

    try:
        merged = keep_previous_updates(
            arguments.appcast.read_text(encoding="utf-8"),
            arguments.previous.read_text(encoding="utf-8"),
        )
    except (ValueError, ElementTree.ParseError) as error:
        print(f"::error title=Appcast rollout::{error}")
        return 1
    arguments.appcast.write_text(merged, encoding="utf-8")
    kept = ElementTree.fromstring(merged).findall("./channel/item")[1:]
    builds = ", ".join(str(build_number(item)) for item in kept) or "none"
    print(f"Earlier builds kept in {arguments.appcast}: {builds}.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
