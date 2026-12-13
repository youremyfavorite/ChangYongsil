#!/usr/bin/env python3
"""Summarize a TuyaWizard JSON export without printing Local Keys.

Usage:
  python3 tools/inspect_tuya_dump.py /path/to/tuyadevices.json

This is a read-only helper. It deliberately redacts local_key and credentials.
"""
import json
import sys
from pathlib import Path

SENSITIVE = {"local_key", "localkey", "key", "token", "secret", "access_token", "refresh_token"}

def redact(value, key=""):
    if key.lower() in SENSITIVE:
        return "<REDACTED>"
    if isinstance(value, dict):
        return {k: redact(v, k) for k, v in value.items()}
    if isinstance(value, list):
        return [redact(v) for v in value]
    return value

def main():
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python3 tools/inspect_tuya_dump.py /path/to/tuyadevices.json")
    path = Path(sys.argv[1]).expanduser()
    data = json.loads(path.read_text(encoding="utf-8"))
    records = data if isinstance(data, list) else [data]
    for index, record in enumerate(records, 1):
        if not isinstance(record, dict):
            print(f"[{index}] non-object record: {type(record).__name__}")
            continue
        print(f"--- device {index} ---")
        safe = redact(record)
        for field in ("name", "category", "biz_type", "id", "uuid", "product_id",
                      "ip", "ip_address", "version", "protocol_version", "active_time",
                      "create_time", "dps"):
            if field in safe:
                print(f"{field}: {json.dumps(safe[field], ensure_ascii=False)}")
        print("credential fields: redacted (if present)")

if __name__ == "__main__":
    main()
