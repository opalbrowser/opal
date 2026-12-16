#!/usr/bin/env python3
"""Accept only the documented opt-in MailCore blocks in development CI."""
import json
from pathlib import Path
import sys

KNOWN_OPT_INS = {
    "MailCoreTests.ICloudWireTests/iCloudsRealServersRefuseAMadeUpPasswordAsAPassword()",
    "MailCoreTests.MailStoreLagBench/readsDuringABackfill()",
}


def expected_block(record):
    skipped = {row["id"] for shard in record.get("shards", [])
               for row in shard.get("observed", []) if row.get("status") == "skipped"}
    return (record.get("blocked") is True and record.get("ok") is False
            and record.get("planned_exactly_once") is True and record.get("source_unchanged") is True
            and bool(skipped) and skipped <= KNOWN_OPT_INS
            and all(shard.get("ok") or shard.get("blocked") for shard in record.get("shards", [])))


if __name__ == "__main__":
    try:
        admitted = expected_block(json.loads(Path(sys.argv[1]).read_text()))
    except (OSError, ValueError, KeyError, IndexError, TypeError):
        admitted = False
    if not admitted:
        print("MailCore block is missing, malformed or includes an unexpected skip.", file=sys.stderr)
    sys.exit(0 if admitted else 1)
