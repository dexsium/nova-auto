"""Check a captured USB boot log for one S3 N16R8. Never opens a device."""
import argparse
import json
from pathlib import Path
import re
import sys
import unittest

BOARD = "ESP32-S3-DevKitC-1-N16R8"
CAPACITY = (16 << 20, 8 << 20)
BOOT = re.compile(
    r"Nova memory board=(\S+) flash=(\d+) psram=(\d+) checkpoint=(\d+) status=(\S+)"
)


def validate(text):
    # Only the last boot may satisfy the check. Never print the log or passkey.
    offset = text.rfind("Nova memory board=")
    latest = text[offset:] if offset >= 0 else ""
    boot = BOOT.match(latest)
    if not boot or boot[1] != BOARD or boot[5] != "OK":
        raise ValueError("Missing or failed S3 boot check")
    if (int(boot[2]), int(boot[3])) != CAPACITY or int(boot[4]) <= 0:
        raise ValueError("Unexpected Flash, PSRAM or checkpoint")
    if not re.search(r"Nova Auto 0\.3\.0 ESP32-S3-DevKitC-1-N16R8 nova-[0-9a-f]{12}\. USB: pair", latest):
        raise ValueError("Expected 0.3.0 DEVELOPMENT hardware, not a simulator")
    if re.search(r"Guru Meditation|Brownout detector|rst:0x|ESP-ROM:|abort\(\)", latest):
        raise ValueError("Device reset or abort after memory check")
    health = None
    for line in latest.splitlines():
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and "heap" in row:
            health = row
    if not health or (health.get("flash"), health.get("psram")) != CAPACITY:
        raise ValueError("Missing or mismatched health report")
    if health.get("storageMounted") is not True:
        raise ValueError("History volume unavailable")
    return "S3 memory OK, 16 MiB Flash, 8 MiB PSRAM, history mounted"


class Fixtures(unittest.TestCase):
    # Synthetic protocol fixtures only. Do not treat as physical measurements.
    sample = (
        "Nova memory board=ESP32-S3-DevKitC-1-N16R8 flash=16777216 psram=8388608 checkpoint=8192 status=OK\n"
        "Nova Auto 0.3.0 ESP32-S3-DevKitC-1-N16R8 nova-0123456789ab. USB: pair\n"
        '{"heap":100000,"flash":16777216,"psram":8388608,"storageMounted":true}\n'
    )

    def test_valid(self):
        self.assertIn("8 MiB", validate(self.sample))

    def test_incomplete_or_wrong_board(self):
        for old, new in [("16777216", "4194304"), ("8388608", "0"),
                         ("N16R8", "N8"), ("OK", "FAIL"), ("true", "false"),
                         ("nova-0123456789ab", "NOVA-DEMO-001")]:
            with self.subTest(field=old), self.assertRaises(ValueError):
                validate(self.sample.replace(old, new, 1))

    def test_do_not_reuse_prior_boot(self):
        for tail in ["ESP-ROM:esp32s3", "Nova memory board=unknown", "Guru Meditation"]:
            with self.assertRaises(ValueError):
                validate(self.sample + tail)


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
    else:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("log", type=Path)
        args = parser.parse_args()
        try:
            print(validate(args.log.read_text(encoding="utf-8-sig", errors="replace")))
        except (ValueError, OSError) as exc:
            sys.exit("FAIL: " + str(exc))
