#!/usr/bin/env python3
"""Inspect the actual objects being pushed, including intermediate snapshots."""

import os
import subprocess
import sys

from pathlib import Path

from privacy_audit import Audit, audit_path, git


def verify():
    root = Path.cwd()
    local, remote = sys.argv[1:]
    zero = "0" * 40
    # Read through the trusted local repository configuration only.
    owner = git(root, "config", "--local", "--get", "xmgo.publisher").decode().strip()
    email = git(root, "config", "--local", "--get", "xmgo.publisherEmail").decode().strip()
    privacy_path = Path(git(root, "config", "--local", "--get", "xmgo.privacyList").decode().strip()).resolve()
    if privacy_path.is_relative_to(root.resolve()):
        raise ValueError("The private identifier list belongs outside the repository.")
    private = [line.strip() for line in privacy_path.read_text().splitlines()
               if line.strip() and not line.startswith("#")]
    if not private:
        raise ValueError("The private identifier list is empty.")
    args = [local] if remote == zero else [f"{remote}..{local}"]
    commits = git(root, "rev-list", *args).decode().splitlines()
    scanner = os.environ.get("XMGO_GITLEAKS_BIN", "gitleaks")
    log_revision = local if remote == zero else f"{remote}..{local}"
    subprocess.run([scanner, "git", f"--log-opts={log_revision}", "--redact=100", "--no-banner"], check=True)
    objects = set()
    for commit in commits:
        metadata = git(root, "show", "-s", "--format=%an%x00%ae%x00%cn%x00%ce%x00%G?", commit).decode().rstrip("\n")
        if metadata.split("\0") != [owner, email, owner, email, "N"]:
            raise ValueError("A commit has an unapproved author, committer, or signature.")
        audit = Audit(private)
        audit.inspect("commit-message", git(root, "show", "-s", "--format=%B", commit))
        for entry in git(root, "ls-tree", "-rz", commit).split(b"\0"):
            if not entry:
                continue
            mode_type_oid, path = entry.split(b"\t", 1)
            mode, object_type, oid = mode_type_oid.decode().split()
            name = path.decode()
            if mode not in {"100644", "100755"} or object_type != "blob" or not audit_path(name):
                raise ValueError("A commit includes a prohibited file, link, or submodule.")
            key = (oid, name)
            if key not in objects:
                audit.inspect(name, git(root, "cat-file", "blob", oid))
                objects.add(key)
        if audit.findings:
            for name, rule, line in sorted(audit.findings):
                print(f"FAIL {rule}: {name}:{line}", file=sys.stderr)
            return 1
    print(f"PASS {len(commits)} pushed commit(s) and {len(objects)} file revisions")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(verify())
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"Publish verification failed ({type(error).__name__}). Check the isolated configuration and the proposed commits.",
              file=sys.stderr)
        raise SystemExit(1)
