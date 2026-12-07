#!/usr/bin/env python3
"""Scan XMGO locally. Report rule names and file locations without matching text."""

import argparse
import gzip
import io
import os
import plistlib
import re
import struct
import stat
import subprocess
import tarfile
import zipfile
from pathlib import Path, PurePosixPath

MAX_FILE = 128 * 1024 * 1024
MAX_EXPANDED = 384 * 1024 * 1024
GENERATED = {
    ".dart_tool", ".toolchain", ".upstream", ".idea", ".vscode", ".agents",
    ".codex", "build", "dist", "Pods", "DerivedData", "xcuserdata",
    ".symlinks", "__pycache__", "node_modules", "coverage",
}
BLOCKED_NAMES = {".gitmodules", ".lfsconfig", ".netrc", ".npmrc", ".gitcredentials", "id_rsa", "id_ed25519", "hosts.yml"}
BLOCKED_SUFFIXES = {
    ".p12", ".p8", ".pfx", ".key", ".pem", ".mobileprovision", ".provisionprofile",
    ".cer", ".p7b", ".p7s", ".sqlite", ".sqlite3", ".db", ".log", ".ipa", ".dSYM",
    ".DS_Store", ".xcuserstate",
}
SECRET = {
    "private-key": r"-----BEGIN (?:ENCRYPTED |RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY(?: BLOCK)?-----",
    "github-token": r"(?:gh[pousr]_[A-Za-z0-9_]{25,}|github_pat_[A-Za-z0-9_]{30,})",
    "cloud-key": r"(?:AKIA|ASIA)[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{35}|sk_(?:live|test)_[A-Za-z0-9]{20,}",
    "bearer-token": r"(?i)Bearer[ \t]+(?:eyJ[A-Za-z0-9_-]{16,}\.[\w-]{12,}\.[\w-]{12,}|[A-Za-z0-9_-]{40,})",
    "credential-in-url": r"(?:https?|ssh)://[^\s:/@]+:[^\s/@]{5,}@[^\s/]+",
    "credential-assignment": r"""(?i)\b(?:access[_-]?token|refresh[_-]?token|api[_-]?key|client[_-]?secret|password|webhook[_-]?secret)\s*['"]?\s*[:=]\s*['"][A-Za-z0-9_+/.=-]{20,}['"]""",
    "cookie-value": r"(?i)\b(?:xmly[_-]?token|ximalaya[_-]?token|1&_token)=[A-Za-z0-9_+/.=-]{20,}",
}
TEXT_ONLY = {
    "operator-home-path": r"""/(?:Users|home)/[^/\s'"\x00]+/[^\r\n'"\x00]+|[A-Za-z]:\\Users\\[^\\\r\n]+\\""",
    "lfs-pointer": r"version https://git-lfs\.github\.com/spec/v1",
    "team-signing-setting": r"\bDEVELOPMENT_TEAM\s*=\s*[A-Z0-9]{10}\s*;",
}
PRIVATE_METADATA = {
    b"eXIf", b"tEXt", b"iTXt", b"zTXt", b"tIME",
}

def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], stderr=subprocess.DEVNULL)


class Audit:
    def __init__(self, private):
        self.private = private
        self.findings = set()
        self.files = 0
        self.expanded = 0

    def flag(self, name, rule, line=None):
        self.findings.add((name, rule, line or 0))

    def inspect(self, name, payload, *, distribution=False, depth=0):
        self.files += 1
        self.expanded += len(payload)
        if len(payload) > MAX_FILE or self.expanded > MAX_EXPANDED or depth > 4:
            self.flag(name, "scan-limit")
            return
        folded = payload.lower() if self.private else payload
        for value in self.private:
            variants = [value.encode(codec).lower() for codec in ("utf-8", "utf-16-le", "utf-16-be")]
            if any(part in folded for part in variants):
                self.flag(name, "private-identifier")
                break
        is_text = b"\0" not in payload[:8192]
        text = payload.decode("utf-8", errors="replace") if is_text else payload.decode("latin-1")
        patterns = SECRET.copy()
        if is_text and not distribution:
            patterns.update(TEXT_ONLY)
        if payload[:4] in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf"):
            patterns["binary-build-home-path"] = r"""(?<![A-Za-z0-9_])/(?:Users|home)/[^/\s'"\x00]+/"""
        for rule, expression in patterns.items():
            match = re.search(expression, text)
            if match:
                self.flag(name, rule, text.count("\n", 0, match.start()) + 1 if is_text else None)
        if depth == 0 and not distribution:
            if payload.startswith(b"\x89PNG\r\n\x1a\n"):
                self.inspect_png(name, payload)
            elif payload.startswith(b"\xff\xd8"):
                self.inspect_jpeg(name, payload)
        if payload[:4] in (b"PK\x03\x04", b"PK\x05\x06", b"PK\x07\x08"):
            with zipfile.ZipFile(io.BytesIO(payload)) as archive:
                seen = set()
                for entry in archive.infolist():
                    member = PurePosixPath(entry.filename)
                    member_name = f"{name}!{entry.filename}"
                    if (entry.filename in seen or member.is_absolute() or ".." in member.parts
                            or "\\" in entry.filename or stat.S_ISLNK(entry.external_attr >> 16)):
                        self.flag(name, "unsafe-archive-member")
                        continue
                    seen.add(entry.filename)
                    if entry.is_dir():
                        continue
                    if entry.file_size > MAX_FILE:
                        self.flag(member_name, "scan-limit")
                        continue
                    if PurePosixPath(entry.filename).suffix.lower() in BLOCKED_SUFFIXES or entry.filename.endswith("embedded.mobileprovision"):
                        self.flag(member_name, "forbidden-archive-member")
                    self.inspect(member_name, archive.read(entry), distribution=distribution, depth=depth + 1)
        elif payload.startswith(b"\x1f\x8b"):
            with gzip.GzipFile(fileobj=io.BytesIO(payload)) as archive:
                self.inspect(f"{name}!gzip", archive.read(MAX_FILE + 1), distribution=distribution, depth=depth + 1)
        elif payload[257:262] == b"ustar":
            with tarfile.open(fileobj=io.BytesIO(payload), mode="r:") as archive:
                for entry in archive:
                    member = PurePosixPath(entry.name)
                    if member.is_absolute() or ".." in member.parts or not (entry.isfile() or entry.isdir()):
                        self.flag(name, "unsafe-archive-member")
                    elif entry.isfile():
                        with archive.extractfile(entry) as content:
                            self.inspect(f"{name}!{entry.name}", content.read(MAX_FILE + 1), distribution=distribution, depth=depth + 1)

    def inspect_png(self, name, payload):
        offset = 8
        while offset + 12 <= len(payload):
            length, chunk = struct.unpack_from(">I4s", payload, offset)
            if chunk in PRIVATE_METADATA:
                self.flag(name, "image-metadata")
            offset += length + 12
            if chunk == b"IEND":
                return
        self.flag(name, "unrecognized-image-structure")

    def inspect_jpeg(self, name, payload):
        offset = 2
        while offset + 4 <= len(payload) and payload[offset] == 255:
            marker = payload[offset + 1]
            if marker in (0xDA, 0xD9):
                return
            size = struct.unpack_from(">H", payload, offset + 2)[0]
            if marker in (0xE1, 0xEC, 0xED, 0xFE):
                self.flag(name, "image-metadata")
            if size < 2:
                break
            offset += size + 2
        self.flag(name, "unrecognized-image-structure")

    def inspect_ipa(self, filename, bundle_id):
        ipa = Path(filename)
        with zipfile.ZipFile(ipa) as archive:
            entries = archive.namelist()
            infos = [name for name in entries if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
            if len(infos) != 1:
                self.flag(ipa.name, "unexpected-app-layout")
            else:
                info = plistlib.loads(archive.read(infos[0]))
                expected = {"CFBundleIdentifier": bundle_id, "CFBundleSupportedPlatforms": ["iPhoneOS"], "MinimumOSVersion": "15.0"}
                if any(info.get(key) != value for key, value in expected.items()):
                    self.flag(ipa.name, "unexpected-ipa-identity")
            if any(("_CodeSignature/" in name and name.startswith("Payload/")) or "embedded.mobileprovision" in name for name in entries):
                self.flag(ipa.name, "embedded-signature-or-profile")
        self.inspect(ipa.name, ipa.read_bytes(), distribution=True)


def audit_path(name):
    path = PurePosixPath(name)
    if (path.name in BLOCKED_NAMES or path.name.startswith(".env")
        or any(part in GENERATED or part == ".git" for part in path.parts)
        or path.suffix.lower() in {suffix.lower() for suffix in BLOCKED_SUFFIXES}):
        return False
    return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--staged", action="store_true")
    parser.add_argument("--private-list", type=Path)
    parser.add_argument("--ipa", type=Path)
    parser.add_argument("--bundle-id", default="com.xmgo.player")
    args = parser.parse_args()
    root = args.root.resolve()
    private_path = args.private_list or os.environ.get("XMGO_PRIVACY_LIST")
    private = []
    if private_path:
        private_path = Path(private_path).resolve()
        if private_path.is_relative_to(root):
            parser.error("Private identifiers must be kept outside the repository.")
        private = [line.strip() for line in private_path.read_text().splitlines() if line.strip() and not line.startswith("#")]
    audit = Audit(private)
    try:
        if args.ipa:
            audit.inspect_ipa(args.ipa, args.bundle_id)
        else:
            if args.staged:
                names = []
                for entry in git(root, "ls-files", "--stage", "-z").split(b"\0"):
                    if not entry:
                        continue
                    metadata, path = entry.split(b"\t", 1)
                    mode, _, stage = metadata.split()
                    name = path.decode()
                    if mode in {b"100644", b"100755"} and stage == b"0":
                        names.append(name)
                    else:
                        audit.flag(name, "invalid-index-entry")
            else:
                names = []
                for directory, folders, files in os.walk(root):
                    allowed = []
                    for name in folders:
                        target = Path(directory, name)
                        if target.is_symlink() or (name == ".git" and target.parent != root):
                            audit.flag(target.relative_to(root).as_posix(), "forbidden-source-directory")
                        elif name != ".git" and name not in GENERATED:
                            allowed.append(name)
                    folders[:] = allowed
                    names.extend((Path(directory, file).relative_to(root)).as_posix() for file in files)
            for name in names:
                target = root / name
                if not audit_path(name) or target.is_symlink():
                    audit.flag(name, "forbidden-source-file")
                    continue
                audit.inspect(name, git(root, "show", f":{name}") if args.staged else target.read_bytes())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, zipfile.BadZipFile, tarfile.TarError, struct.error) as error:
        audit.flag("audit", f"incomplete-scan-{type(error).__name__}")
    for filename, rule, line in sorted(audit.findings):
        print(f"FAIL {rule}: {filename}" + (f":{line}" if line else ""))
    print(f"{'FAIL' if audit.findings else 'PASS'} {audit.files} objects scanned, {len(audit.findings)} findings")
    return bool(audit.findings)


if __name__ == "__main__":
    raise SystemExit(main())
