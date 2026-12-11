#!/usr/bin/env python3
"""Stand-in for `plutil -extract KEY json -o DEST SRC`."""

import json
import plistlib
import sys
from pathlib import Path


def main(argv):
    if len(argv) != 6 or argv[0] != "-extract" or argv[2] != "json" or argv[3] != "-o":
        return 2
    key, destination, source = argv[1], argv[4], argv[5]
    with open(source, "rb") as handle:
        data = plistlib.load(handle)
    if key not in data:
        return 1
    Path(destination).write_text(json.dumps(data[key]), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
