#!/usr/bin/env python3
"""Check tracked publication content without printing sensitive matched values.

Default: working-tree contents of tracked files. --staged: exact index contents.
This is a publication guard, not a substitute for a full history/secret audit.
"""
import argparse
import ipaddress
from pathlib import Path
import re
import subprocess
import sys

IPV4 = re.compile(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])")
EXAMPLE_NETWORKS = tuple(map(ipaddress.ip_network, (
    "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24",
)))
UNIT_TEST_NETWORKS = tuple(map(ipaddress.ip_network, (
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16",
    "8.8.8.8/32", "1.1.1.1/32", "93.184.216.34/32",
)))
FORBIDDEN_HOST_IPS = {ipaddress.ip_address("192.168.1.225"), ipaddress.ip_address("192.168.1.228")}
HOME_PATH = re.compile(r"/(?:Users|home)/([A-Za-z0-9_.-]+)")
EXAMPLE_USERS = {"example", "user", "username", "test", "[REDACTED]", "wazir", "wazir-harness"}
TAILNET = re.compile(r"(?i)\b[\w.-]+\.(?:ts\.net|tailscale\.net)\b")
MACHINE_SUFFIX = re.compile(r"(?i)\b(?:spark|gx10|desktop|laptop)-[0-9a-f]{4,}\b")
MAC_ADDRESS = re.compile(r"(?i)(?<![\w:])(?:[0-9a-f]{2}:){5}[0-9a-f]{2}(?![\w:])")
SECRET = re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,}|AKIA[A-Z0-9]{16}|sk-(?:proj-)?(?![A-Za-z0-9_-]*(?:marker|test|fake|dummy))[A-Za-z0-9_-]{32,})\b")
REVIEWED_BINARY_SUFFIXES = (
    ".png", ".ico", ".icns", ".jpg", ".jpeg", ".webp", ".pdf", ".jar", ".apk",
)


def forbidden_path(path):
    parts = Path(path).parts
    name = Path(path).name
    return (
        any(p in {"reports", "build", ".wrangler", ".fa"} or p.startswith(".build") for p in parts)
        or name == "HANDOFF.md" or name == "hosts.json"
        or (name.startswith(".env") and name != ".env.example")
        or name.startswith(".dev.vars")
        or name.endswith((".sqlite", ".sqlite3", ".sqlite-wal", ".sqlite-shm", ".db", ".pem", ".key", ".pyc"))
    )


def is_test_path(path):
    parts = Path(path).parts
    return any(p in {"test", "tests", "__tests__"} for p in parts)


def inspect_text(text, *, test_file=False):
    for line_number, line in enumerate(text.splitlines(), 1):
        for match in IPV4.finditer(line):
            try:
                address = ipaddress.ip_address(match[0])
            except ValueError:
                continue
            allowed = (
                address.is_loopback
                or address.is_unspecified
                or any(address in network for network in EXAMPLE_NETWORKS)
                or (
                    test_file
                    and address not in FORBIDDEN_HOST_IPS
                    and any(address in network for network in UNIT_TEST_NETWORKS)
                )
            )
            if not allowed:
                yield line_number, "non-example IPv4 address"
        if any(m[1] not in EXAMPLE_USERS for m in HOME_PATH.finditer(line)):
            yield line_number, "personal home-directory path"
        patterns = [
            (TAILNET, "tailnet DNS name"),
            (MACHINE_SUFFIX, "machine-specific hostname"),
            (MAC_ADDRESS, "MAC address"),
        ]
        if not test_file:
            patterns.append((SECRET, "credential-shaped value"))
        for pattern, reason in patterns:
            if pattern.search(line):
                yield line_number, reason


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--staged", action="store_true")
    args = parser.parse_args()
    root = Path(subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip())
    paths = subprocess.check_output(["git", "ls-files", "-z"], cwd=root).decode().split("\0")
    findings = []
    for path in filter(None, paths):
        if forbidden_path(path):
            findings.append((path, 0, "local/generated artifact is tracked"))
            continue
        target = root / path
        if not args.staged and target.is_dir():
            # Skip gitlink / submodule directory entries.
            continue
        try:
            data = (subprocess.check_output(["git", "show", ":" + path], cwd=root)
                    if args.staged else target.read_bytes())
            content = data.decode("utf-8")
        except FileNotFoundError:
            findings.append((path, 0, "tracked file missing; stage its deletion"))
            continue
        except IsADirectoryError:
            continue
        except UnicodeDecodeError:
            if path.lower().endswith(REVIEWED_BINARY_SUFFIXES):
                continue
            findings.append((path, 0, "binary artifact requires privacy review"))
            continue
        if path == "scripts/check-repo-privacy.py":
            continue
        findings.extend((path, line, reason) for line, reason in inspect_text(content, test_file=is_test_path(path)))
    for path, line, reason in findings:
        print(f"{path}:{line}: {reason}")
    print(f"Repository privacy check: {len(findings)} finding(s); matched values are never printed.")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
