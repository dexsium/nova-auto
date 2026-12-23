"""Opt-in Windows bench recorder. Send only state/health on verified S3 0.3.0."""
import argparse
import io
import json
from pathlib import Path
import re
import secrets
import sys
import time
import unittest

from bench_report import endurance, require, validate
from check_boot import BOARD, BOOT, CAPACITY

HEALTH = ("schemaVersion", "boots", "heap", "minHeap", "stack", "eventsLost", "pointsLost",
          "tripsLost", "flash", "psram", "storageMounted", "ip", "mqtt", "canFrames")
STATE = ("v", "seq", "firmware", "simulation", "uptime", "inside", "pressure",
         "humidity", "volts", "backup", "dbm")
BAD = re.compile(r"Guru Meditation|Brownout detector|rst:0x|ESP-ROM:|abort\(\)|Nova memory board=")


def receive(port, timeout, accept, *, starting=False):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        data = port.read_until(b"\n", 1024)
        if not data:
            continue
        line = data.decode("ascii", "ignore").strip()
        if not starting and BAD.search(line):
            raise ValueError("Unexpected reboot or crash")
        if accept(line):
            return line
    raise ValueError("Required response not received")


def snapshot(port, key):
    require(key in ("state", "health"), "Unsupported operation")
    port.write((key + "\n").encode("ascii"))
    line = receive(port, 10, lambda s: s.startswith("{"))
    obj = json.loads(line)
    require(isinstance(obj, dict), "Unexpected packet")
    return obj


def select(row, fields):
    return {k: row[k] for k in fields if k in row and type(row[k]) in (int, float, bool)}


def record(port, expected, out, *, pause=time.sleep):
    # No command is written until the board has independently identified itself.
    memory = receive(port, 90, lambda s: "Nova memory board=" in s, starting=True)
    found = BOOT.fullmatch(memory)
    require(found and found[1] == BOARD and found[5] == "OK" and
            (int(found[2]), int(found[3])) == CAPACITY and int(found[4]) > 0,
            "Wrong board or memory layout")
    banner = receive(port, 30, lambda s: s.startswith("Nova Auto "))
    require(banner == f"Nova Auto 0.3.0 {BOARD} {expected}. USB: pair", "Unexpected board identity")
    alias = "nova-" + secrets.token_hex(6)
    out.write(memory + "\n" + banner.replace(expected, alias) + "\n")
    first = last = boot = None
    while True:
        state = snapshot(port, "state")
        require(state.get("id") == expected and state.get("simulation") is False
                and state.get("firmware") == "0.3.0" and state.get("v") == 1, "Module changed")
        uptime = state["uptime"]
        require(type(uptime) is int and uptime >= 0 and
                (last is None or 0 < uptime-last <= 600), "Uptime discontinuity")
        first = uptime if first is None else first
        last = uptime
        health = snapshot(port, "health")
        boot = health["boots"] if boot is None else boot
        require(boot == health["boots"] and health.get("schemaVersion") == 1, "Unexpected restart")
        require(all(health[k] == 0 for k in ("eventsLost", "pointsLost", "tripsLost")),
                "Loss counters increased")
        clean = select(state, STATE)
        clean.update(id=alias, firmware="0.3.0",
                     gpsPresent=state.get("fix") is True and "lat" in state and "lon" in state)
        line = json.dumps(select(health, HEALTH), allow_nan=False)
        validate(memory + "\n" + banner + "\n" + line)
        out.write(json.dumps(clean, allow_nan=False) + "\n" + line + "\n")
        out.flush()
        if uptime-first >= 72*3600:
            return
        pause(300)


class MockSerial:
    def __init__(self):
        from check_boot import Fixtures
        self.queue = Fixtures.sample.splitlines()[:2]
        self.writes = []
        self.t = 0

    def read_until(self, *_):
        return self.queue.pop(0).encode()

    def write(self, data):
        self.writes.append(data)
        if data == b"state\n":
            response = dict(v=1, seq=self.t, id="nova-0123456789ab", firmware="0.3.0", uptime=self.t,
                            simulation=False, lat=50.02, lon=70.05, fix=True, other="sensitive")
            self.t += 300
        elif data == b"health\n":
            response = dict(boots=1, schemaVersion=1, flash=16777216, psram=8388608,
                            storageMounted=True, heap=40000, minHeap=30000, stack=1024, eventsLost=0,
                            pointsLost=0, tripsLost=0)
        else:
            raise AssertionError("Unexpected writes")
        self.queue.append(json.dumps(response))


class SerialTests(unittest.TestCase):
    def test_wrong_device(self):
        for i, bad in [(0, "Nova memory board=other"), (1, "Nova Auto 0.3.0 other"),
                       (1, "Nova Auto 0.3.0 " + BOARD + " NOVA-DEMO-001. USB: pair")]:
            port = MockSerial()
            port.queue[i] = bad
            with self.assertRaises(ValueError):
                record(port, "nova-0123456789ab", io.StringIO(), pause=lambda _: None)
            self.assertEqual(port.writes, [])

    def test_72_hours_without_identifiers(self):
        stream, port = io.StringIO(), MockSerial()
        record(port, "nova-0123456789ab", stream, pause=lambda _: None)
        data = stream.getvalue()
        self.assertEqual(endurance(data)["hours"], 72)
        self.assertEqual(port.writes, [b"state\n", b"health\n"] * 865)
        for word in ("0123456789ab", "sensitive", '"lat"', '"lon"'):
            self.assertNotIn(word, data)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port")
    parser.add_argument("id")
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    require(re.fullmatch("COM[1-9][0-9]{0,3}", args.port), "Expected an explicit Windows COM port")
    require(re.fullmatch("nova-[0-9a-f]{12}", args.id), "Expected the S3 ID")
    import serial
    print("Dedicated Nova S3 only. Opening a port may reset the board. Disconnect other devices.")
    require(input("Type NOVA " + args.port + " to start: ") == "NOVA " + args.port, "Cancelled")
    with args.log.open("x", encoding="utf-8") as file:
        with serial.Serial(args.port, 115200, timeout=1, write_timeout=3) as port:
            print("Waiting for boot. Press EN on the bench board once if needed.")
            record(port, args.id, file)
    print(json.dumps(endurance(args.log.read_text(encoding="utf-8")), indent=2))


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        unittest.main(argv=[sys.argv[0]])
    else:
        try:
            main()
        except (ValueError, KeyError, TypeError, OSError, ImportError, KeyboardInterrupt):
            sys.exit("Capture stopped. Check port, ID, log path, dependencies and bench state.")
