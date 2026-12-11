#!/usr/bin/env python3
"""Stand-in for `defaults` used by the input-source list test.

Understands `export`, `write -array`, and `write -array-add`, with an optional
leading `-currentHost`. The store is a directory of XML plists, not the real
preference domains.
"""

import os
import plistlib
import sys
from pathlib import Path

STORE = Path(os.environ["KINFX_DEFAULTS_STORE"])
LOG = Path(os.environ.get("KINFX_DEFAULTS_LOG", str(STORE / "log")))


def scope_and_args(argv):
    if argv and argv[0] == "-currentHost":
        return "host", argv[1:]
    return "any", argv


def domain_path(scope, domain):
    return STORE / scope / (domain + ".plist")


def load(path):
    if not path.exists():
        return None
    with path.open("rb") as handle:
        return plistlib.load(handle)


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as handle:
        plistlib.dump(data, handle, fmt=plistlib.FMT_XML)


def log(line):
    LOG.parent.mkdir(parents=True, exist_ok=True)
    with LOG.open("a", encoding="utf-8") as handle:
        handle.write(line + "\n")


def parse_fragment(fragment):
    wrapped = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0">\n' + fragment + "\n</plist>\n"
    ).encode()
    return plistlib.loads(wrapped)


def main(argv):
    scope, args = scope_and_args(argv)
    if not args:
        return 2
    command = args[0]
    if command == "export":
        data = load(domain_path(scope, args[1]))
        if data is None:
            return 1
        destination = Path(args[2])
        destination.parent.mkdir(parents=True, exist_ok=True)
        with destination.open("wb") as handle:
            plistlib.dump(data, handle, fmt=plistlib.FMT_XML)
        return 0
    if command == "write":
        domain, key, operation = args[1], args[2], args[3]
        path = domain_path(scope, domain)
        data = load(path) or {}
        if operation == "-array":
            data[key] = []
            log("write " + scope + " " + domain + " " + key + " -array")
        elif operation == "-array-add":
            data.setdefault(key, [])
            data[key].append(parse_fragment(args[4]))
            log("write " + scope + " " + domain + " " + key + " -array-add")
        else:
            return 2
        save(path, data)
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
