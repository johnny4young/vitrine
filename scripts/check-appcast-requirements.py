#!/usr/bin/env python3
"""Fail a release whose appcast would offer the update to Macs that cannot run it.

Sparkle hosts on an older macOS or an Intel Mac stay on their last compatible build
only when every appcast item carries the deployment floor and the Apple-silicon
requirement. `generate_appcast` derives both from the app it reads, so this check
catches a build that quietly regained an Intel slice or a lower floor. An earlier item
kept during a phased rollout may have the floor it was released with.
With --phased-rollout-interval it also requires that interval on the newest item, and one
item that every rollout group can install.

    python3 scripts/check-appcast-requirements.py --minimum-system-version 15.0 \\
        --phased-rollout-interval 86400 dist/appcast.xml
    python3 scripts/check-appcast-requirements.py --self-test
"""

from __future__ import annotations

import argparse
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

from appcast_rollout import (
    SPARKLE_NAMESPACE,
    build_number,
    is_open_to_every_group,
    publication_date,
    rollout_intervals,
)


def _text(item: ElementTree.Element, tag: str) -> str:
    element = item.find(f"{{{SPARKLE_NAMESPACE}}}{tag}")
    return (element.text or "").strip() if element is not None else ""


def _rollout_problems(
    items: list[ElementTree.Element], newest: ElementTree.Element, interval: int
) -> list[str]:
    problems = []
    found = rollout_intervals(newest)
    if found != [str(interval)]:
        problems.append(
            f"newest item: phasedRolloutInterval is {', '.join(found) or 'missing'}, "
            f"expected {interval}"
        )
    # Without a date Sparkle ignores the interval and offers the update to every Mac.
    try:
        released = publication_date(newest)
        if not any(is_open_to_every_group(item, released) for item in items):
            problems.append("no item is open to every rollout group, so later groups get no update")
    except ValueError as error:
        problems.append(str(error))
    return problems


def appcast_problems(
    appcast_xml: str,
    minimum_system_version: str,
    expected_bundle_identifier: str | None = None,
    phased_rollout_interval: int | None = None,
) -> list[str]:
    if "<!DOCTYPE" in appcast_xml or "<!ENTITY" in appcast_xml:
        return ["appcast must not declare a DTD or XML entities"]
    root = ElementTree.fromstring(appcast_xml)
    channel = root.find("./channel")
    if channel is None:
        return ["appcast has no channel"]
    items = channel.findall("./item")
    if not items:
        return ["appcast has no items"]
    try:
        builds = [build_number(item) for item in items]
    except ValueError:
        return ["every item needs an integer sparkle:version to find the newest one"]
    newest = items[builds.index(max(builds))]
    problems = []
    if len(set(builds)) != len(builds):
        problems.append("two items have the same sparkle:version")
    for item in items:
        name = _text(item, "shortVersionString") or _text(item, "version") or "item"
        found_floor = _text(item, "minimumSystemVersion")
        if (item is newest and found_floor != minimum_system_version) or not found_floor:
            problems.append(
                f"{name}: minimumSystemVersion is {found_floor or 'missing'}, "
                f"expected {minimum_system_version}"
            )
        requirements = [
            value.strip().lower() for value in _text(item, "hardwareRequirements").split(",")
        ]
        if "arm64" not in requirements:
            problems.append(f"{name}: hardwareRequirements must include arm64")
    if phased_rollout_interval is not None:
        problems += _rollout_problems(items, newest, phased_rollout_interval)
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
            <sparkle:version>40</sparkle:version>
            <sparkle:shortVersionString>1.4.0</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
            <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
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

    def rollout_problems(appcast_xml: str, interval: int | None) -> list[str]:
        return appcast_problems(appcast_xml, "15.0", phased_rollout_interval=interval)

    pub_date = "<pubDate>Sat, 19 Dec 2026 16:12:42 +0000</pubDate>"
    day = "<sparkle:phasedRolloutInterval>86400</sparkle:phasedRolloutInterval>"
    dated = SAMPLE_APPCAST.replace("<item>", f"<item>{pub_date}")
    phased = dated.replace("<item>", f"<item>{day}")
    immediate = phased.replace("86400", "0")

    # Builds 9 and 10 catch an alphabetical comparison.
    def feed(*items: str) -> str:
        return phased[: phased.index("<item>")] + "".join(items) + "</channel></rss>"

    def item(source: str, build: int) -> str:
        body = source[source.index("<item>") : source.index("</item>") + len("</item>")]
        return body.replace("<sparkle:version>40<", f"<sparkle:version>{build}<")

    def after(older: str, newest: str) -> str:
        return feed(item(newest, 10), item(older, 9))

    expect(rollout_problems(after(dated, phased), 86400) == [], "the expected interval passes")
    expect(rollout_problems(immediate, 0) == [], "an expected zero interval passes")
    expect(len(rollout_problems(after(dated, dated), 86400)) == 1, "a missing interval fails")
    expect(len(rollout_problems(immediate, 86400)) == 1, "a different interval fails")
    expect(len(rollout_problems(after(dated, phased), 0)) == 1, "a phased urgent release fails")
    expect(len(rollout_problems(dated, 0)) == 1, "a missing zero interval fails")
    duplicated = after(dated, phased.replace(day, day + day))
    expect(len(rollout_problems(duplicated, 86400)) == 1, "a duplicated interval fails")
    undated = after(dated, phased.replace(pub_date, ""))
    expect(len(rollout_problems(undated, 86400)) == 1, "a missing pubDate fails")
    unversioned = phased.replace("<sparkle:version>40<", "<sparkle:version>4.0<")
    expect(len(rollout_problems(unversioned, 86400)) == 1, "a non-integer build fails")
    expect(
        rollout_problems(phased, None) == [] and rollout_problems(dated, None) == [],
        "the interval is not checked without the option",
    )

    expect(len(rollout_problems(phased, 86400)) == 1, "a phased update alone fails")
    expect(len(rollout_problems(after(phased, phased), 86400)) == 1, "two phasing updates fail")
    expect(rollout_problems(after(immediate, phased), 86400) == [], "a kept urgent fix passes")
    earlier = phased.replace("19 Dec", "13 Dec").replace("Sat, ", "")
    expect(rollout_problems(after(earlier, phased), 86400) == [], "a finished rollout passes")
    reverse = feed(item(dated, 9), item(phased, 10))
    expect(rollout_problems(reverse, 86400) == [], "the newest is found in any order")
    same_build = feed(item(phased, 9), item(dated, 9))
    expect(len(rollout_problems(same_build, 86400)) == 1, "a repeated build fails")
    old_floor = dated.replace(">15.0<", ">14.0<")
    expect(rollout_problems(after(old_floor, phased), 86400) == [], "a kept floor passes")
    expect(len(rollout_problems(after(dated, old_floor), None)) == 1, "a lower new floor fails")
    no_floor = dated.replace(">15.0<", "><")
    expect(len(rollout_problems(after(no_floor, phased), 86400)) == 1, "a kept item has a floor")

    for value in ("-1", "1.5", "one day", ""):
        try:
            _seconds(value)
        except argparse.ArgumentTypeError:
            continue
        expect(False, f"the interval {value!r} is a usage error")
    print("Appcast requirement checks passed.")
    return 0


def _seconds(value: str) -> int:
    if not (value.isascii() and value.isdigit()):
        raise argparse.ArgumentTypeError(f"{value!r} is not a whole number of seconds")
    return int(value)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("appcast", nargs="?", type=Path)
    parser.add_argument("--minimum-system-version")
    parser.add_argument("--bundle-identifier")
    parser.add_argument("--phased-rollout-interval", type=_seconds, metavar="SECONDS")
    parser.add_argument("--self-test", action="store_true")
    arguments = parser.parse_args(argv)

    if arguments.self_test:
        return run_self_test()
    if arguments.appcast is None or not arguments.minimum_system_version:
        parser.error("an appcast path and --minimum-system-version are required")
    if arguments.bundle_identifier is not None and not arguments.bundle_identifier.strip():
        parser.error("--bundle-identifier must not be empty")

    problems = appcast_problems(
        arguments.appcast.read_text(encoding="utf-8"),
        arguments.minimum_system_version,
        arguments.bundle_identifier,
        arguments.phased_rollout_interval,
    )
    for problem in problems:
        print(f"::error title=Appcast requirements::{problem}")
    if problems:
        return 1
    print(f"Every appcast item requires macOS {arguments.minimum_system_version}+ on arm64.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
