#!/usr/bin/env python3
"""Require a reviewed version and license fingerprint for every dependency."""

import argparse
import hashlib
import json
import re
from pathlib import Path
from urllib.parse import unquote, urlparse


def inventory(root):
    config = root / ".dart_tool" / "package_config.json"
    package_data = json.loads(config.read_text())
    lock = (root / "pubspec.lock").read_text()
    versions = dict(re.findall(r'^  (\w+):\n(?:(?: {4,}[^\n]*|)\n)*?    version: "([^"]+)"$', lock, re.M))
    licenses = {}
    package_paths = {}
    for package in package_data["packages"]:
        name = package["name"]
        if name == "xmgo":
            continue
        uri = urlparse(package["rootUri"])
        if uri.scheme not in ("", "file") or uri.netloc:
            raise ValueError("Unexpected package location.")
        directory = (config.parent / unquote(uri.path)).resolve()
        package_paths[name] = directory
        if name in {"flutter_localizations", "flutter_test", "flutter_web_plugins"}:
            directory = directory.parent.parent
        licenses[f"dart/{name}@{versions[name]}"] = fingerprints(directory)
    pods = (root / "ios" / "Podfile.lock").read_text()
    pod_names = dict(re.findall(r"^  - ([\w]+) \(([^)]+)\):?$", pods.split("\nDEPENDENCIES:", 1)[0], re.M))
    for name, version in pod_names.items():
        if name == "Flutter":
            flutter_root = package_paths["flutter"].parent.parent
            version_pin = (root / "tool" / "flutter-version").read_text().strip()
            licenses[f"ios/{name}@{version}/{version_pin}"] = fingerprints(
                flutter_root / "bin" / "cache" / "artifacts" / "engine" / "ios-release"
            )
        else:
            directory = package_paths.get(name, root / "ios" / "Pods" / name)
            licenses[f"ios/{name}@{version}"] = fingerprints(directory)
    extra = root / "licenses" / "upstream" / "LICENSE.Archive-extra.md"
    digest = hashlib.sha256(extra.read_bytes()).hexdigest()
    if digest != licenses[f"dart/archive@{versions['archive']}"]["LICENSE-other.md"]:
        raise ValueError("The published archive supplement must match the reviewed package.")
    return licenses


def fingerprints(directory):
    pattern = re.compile(r"^(?:LICEN[CS]E|COPYING|COPYRIGHT)(?:[._-].*)?$", re.I)
    sources = {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
               for path in directory.iterdir() if path.is_file()
               and pattern.fullmatch(path.name)}
    if not sources:
        raise ValueError(f"No copyright or license file at the root of a dependency: {directory.name}")
    return dict(sorted(sources.items()))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path.cwd())
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--candidate", action="store_true", help="Print candidate fingerprints for manual review.")
    args = parser.parse_args()
    root = args.root
    try:
        actual = inventory(root)
        if args.candidate:
            print(json.dumps(actual, indent=2, sort_keys=True))
            return 0
        approved = json.loads((root / "licenses" / "dependency-fingerprints.json").read_text())
        if actual != approved:
            changed = sorted(name for name in actual.keys() | approved.keys() if actual.get(name) != approved.get(name))
            print("License review required for " + ", ".join(changed))
            return 1
    except (OSError, KeyError, ValueError) as error:
        print(f"License inventory incomplete ({type(error).__name__}).")
        if args.candidate and isinstance(error, KeyError):
            print(f"Missing lock entry for dependency {error.args[0]}")
        return 1
    print(f"PASS {len(actual)} reviewed dependency license entries")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
