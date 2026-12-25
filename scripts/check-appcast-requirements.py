#!/usr/bin/env python3
"""Fail a release whose appcast would offer the update to Macs that cannot run it.

Sparkle hosts on an older macOS or an Intel Mac stay on their last compatible build
only when every appcast item carries the deployment floor and the Apple-silicon
requirement. `generate_appcast` derives both from the app it reads, so this check
catches a build that quietly regained an Intel slice or a lower floor.
With --phased-rollout-interval it also requires that interval on the newest item only.

    python3 scripts/check-appcast-requirements.py --minimum-system-version 15.0 \\
        --phased-rollout-interval 86400 dist/appcast.xml
    python3 scripts/check-appcast-requirements.py --self-test
"""

from __future__ import annotations

import argparse
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

SPARKLE_NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def _text(item: ElementTree.Element, tag: str) -> str:
    element = item.find(f"{{{SPARKLE_NAMESPACE}}}{tag}")
    return (element.text or "").strip() if element is not None else ""


def _rollout_problems(items: list[ElementTree.Element], interval: int) -> list[str]:
    try:
        newest = max(items, key=lambda item: int(_text(item, "version")))
    except ValueError:
        return ["every item needs an integer sparkle:version to find the newest one"]
    problems = []
    for item in items:
        name = _text(item, "shortVersionString") or _text(item, "version")
        elements = item.findall(f"{{{SPARKLE_NAMESPACE}}}phasedRolloutInterval")
        found = [(element.text or "").strip() for element in elements]
        expected = [str(interval)] if item is newest else []
        if found != expected:
            problems.append(
                f"{name}: phasedRolloutInterval is {', '.join(found) or 'missing'}, "
                f"expected {interval if item is newest else 'none on an older item'}"
            )
    # Without a date Sparkle ignores the interval and offers the update to every Mac.
    if not (newest.findtext("pubDate") or "").strip():
        problems.append("newest item: pubDate is missing, so the rollout would not be phased")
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
    problems = []
    for item in items:
        name = _text(item, "shortVersionString") or _text(item, "version") or "item"
        found_floor = _text(item, "minimumSystemVersion")
        if found_floor != minimum_system_version:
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
        problems += _rollout_problems(items, phased_rollout_interval)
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
    expect(rollout_problems(phased, 86400) == [], "the expected interval passes")
    expect(rollout_problems(immediate, 0) == [], "an expected zero interval passes")
    expect(len(rollout_problems(dated, 86400)) == 1, "a missing interval fails")
    expect(len(rollout_problems(immediate, 86400)) == 1, "a different interval fails")
    expect(len(rollout_problems(phased, 0)) == 1, "a phased urgent release fails")
    expect(len(rollout_problems(dated, 0)) == 1, "a missing zero interval fails")
    duplicated = phased.replace(day, day + day)
    expect(len(rollout_problems(duplicated, 86400)) == 1, "a duplicated interval fails")
    undated = phased.replace(pub_date, "")
    expect(len(rollout_problems(undated, 86400)) == 1, "a missing pubDate fails")
    unversioned = phased.replace("<sparkle:version>40<", "<sparkle:version>4.0<")
    expect(len(rollout_problems(unversioned, 86400)) == 1, "a non-integer build fails")
    expect(
        rollout_problems(phased, None) == [] and rollout_problems(dated, None) == [],
        "the interval is not checked without the option",
    )

    for value in ("-1", "1.5", "one day", ""):
        try:
            _seconds(value)
        except argparse.ArgumentTypeError:
            continue
        expect(False, f"the interval {value!r} is a usage error")

    # Builds 9 and 10 catch an alphabetical comparison.
    def feed(*items: str) -> str:
        return phased[: phased.index("<item>")] + "".join(items) + "</channel></rss>"

    def item(source: str, build: int) -> str:
        body = source[source.index("<item>") : source.index("</item>") + len("</item>")]
        return body.replace("<sparkle:version>40<", f"<sparkle:version>{build}<")

    for order in (1, -1):
        only_newest = [item(dated, 9), item(phased, 10)][::order]
        expect(rollout_problems(feed(*only_newest), 86400) == [], "only the newest is phased")
        only_older = [item(phased, 9), item(dated, 10)][::order]
        expect(len(rollout_problems(feed(*only_older), 86400)) == 2, "a phased older item fails")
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
