"""Offline Nova Auto S3 bench analysis. No device I/O, network or raw log output."""
import argparse
import csv
import json
import math
import statistics
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "integration"))
from check_boot import validate  # noqa: E402


def require(ok, message):
    if not ok:
        raise ValueError(message)


def finite(v):
    require(type(v) in (float, int, str), "Expected numeric sample")
    try:
        n = float(v)
    except (ValueError, OverflowError):
        raise ValueError("Invalid sample") from None
    require(math.isfinite(n), "Nonfinite sample")
    return n


def power(rows, max_gap=1.0):
    """Trapezoid integration on actual time, for one uninterrupted run."""
    require(0 < max_gap <= 60, "Gap must be in (0, 60] seconds")
    previous = None
    charge = energy = 0.0
    peak = 0.0
    lowest = float("inf")
    count = 0
    for r in rows:
        t, v, ma = (finite(r[k]) for k in ("elapsed_s", "supply_v", "current_ma"))
        require(0 <= t and 0 <= v <= 100 and 0 <= ma <= 100000, "Invalid units or polarity")
        if previous is None:
            start = t
        else:
            t0, v0, ma0 = previous
            dt = t - t0
            require(0 < dt <= max_gap + 1e-8, "Time gap, duplicate or reversed time")
            charge += dt * (ma + ma0) / 2
            energy += dt * (ma * v + ma0 * v0) / 2
        previous = (t, v, ma)
        count += 1
        peak = max(peak, ma)
        lowest = min(lowest, v)
    require(count >= 2, "Need at least two samples")
    seconds = previous[0] - start
    avg = charge / seconds
    return dict(samples=count, seconds=round(seconds, 3), average_ma=round(avg, 4),
                observed_peak_ma=peak, minimum_supply_v=lowest,
                measured_mah=round(charge / 3600, 5), measured_wh=round(energy / 3600000, 6),
                projected_ah_30_days_same_duty=round(avg * 720 / 1000, 4))


def calibration(rows, tolerance_v=0.1):
    """Single gain, zero intercept, as implemented in hardware.cpp."""
    require(0 < tolerance_v <= 1, "Invalid error budget")
    values = []
    for r in rows:
        ref, pin = finite(r["reference_v"]), finite(r["ain_v"])
        require(0 < pin < 3.3 and 0 < ref <= 24, "Check input range, gain and wiring")
        values.append((ref, pin))
    require(len({x for x, _ in values}) >= 3, "Need three distinct reference voltages")
    require(len({y for _, y in values}) >= 3, "Insufficient ADC variation")
    gain = sum(x*y for x, y in values) / sum(y*y for _, y in values)
    require(0 < gain <= 100, "Gain outside firmware range")
    gain = round(gain, 6)
    errors = [abs(x - gain*y) for x, y in values]
    require(max(errors) <= tolerance_v, "Gain alone cannot fit the measurements")
    return dict(samples=len(values), measured_gain=gain, worst_error_v=round(max(errors), 6),
                tested_min_v=min(x for x, _ in values), tested_max_v=max(x for x, _ in values))


def endurance(lines):
    """Check a captured boot log followed by paired state, health snapshots."""
    validate(lines)
    require(lines.count("Nova memory board=") == 1, "Need one uninterrupted boot")
    pending = first = last = boot = identity = None
    count = mqtt = 0
    seen = set()
    mins = {k: [] for k in ("heap", "stack", "minHeap")}
    for line in lines.splitlines():
        try:
            r = json.loads(line)
        except ValueError:
            continue
        if not isinstance(r, dict):
            continue
        if "uptime" in r and "seq" in r:
            require(r.get("simulation") is False and r.get("firmware") == "0.4.0",
                    "Expected development firmware 0.4.0")
            require(pending is None, "Missing health after state")
            identity = identity or r["id"]
            require(identity == r["id"] and (" " + identity + ". USB: pair") in lines,
                    "Different module in capture")
            pending = finite(r["uptime"])
            require(pending >= 0, "Invalid uptime")
            if last is not None:
                require(0 < pending-last <= 600, "Uptime rollback or sampling gap over 10 minutes")
            for k in ("inside", "pressure", "humidity", "volts", "backup", "dbm"):
                if type(r.get(k)) in (float, int) and math.isfinite(r[k]):
                    seen.add(k)
            if r.get("gpsPresent") is True or (r.get("fix") is True and "lat" in r and "lon" in r):
                seen.add("gps")
            continue
        if "heap" not in r:
            continue
        require(pending is not None, "Missing state before health")
        boot = r["boots"] if boot is None else boot
        require(r["boots"] == boot and r["storageMounted"] is True, "Restart or unmounted history")
        require(r["flash"] == 16777216 and r["psram"] == 8388608, "Unexpected memory sizes")
        require(all(r[k] == 0 for k in ("eventsLost", "pointsLost", "tripsLost")), "Data loss reported")
        for k in mins:
            value = finite(r[k])
            require(value > 0, "Invalid heap or stack")
            mins[k].append(value)
        mqtt += int(r.get("mqtt") is True)
        if first is None:
            first = pending
        last, pending = pending, None
        count += 1
    require(pending is None and count >= 2, "Incomplete capture")
    require(last-first >= 72*3600, "Capture shorter than 72 hours")
    return dict(hours=round((last-first)/3600, 2), samples=count, mqtt_samples=mqtt,
                reported_fields=sorted(seen), minimum_bytes={k: min(v) for k, v in mins.items()},
                median_heap_bytes=statistics.median(mins["heap"]))


class SyntheticTests(unittest.TestCase):
    def test_irregular_sampling(self):
        rows = [dict(elapsed_s=s, supply_v=12, current_ma=i) for s, i in [(0, 1), (.5, 3), (1.5, 5)]]
        report = power(rows)
        self.assertAlmostEqual(report["average_ma"], 10/3, places=4)
        self.assertEqual(report["observed_peak_ma"], 5)
        self.assertEqual(report["measured_wh"], 0.000017)
        for t in (0.5, 9, -1, "NaN"):
            with self.assertRaises(ValueError):
                power(rows[:2] + [dict(rows[2], elapsed_s=t)])

    def test_gain(self):
        r = [dict(ain_v=v, reference_v=6*v) for v in [1.5, 2, 2.5]]
        self.assertEqual(calibration(r)["measured_gain"], 6)
        for v in (0, 1, 3.3, "inf"):
            with self.assertRaises(ValueError):
                calibration(r[:2] + [dict(r[2], ain_v=v)])

    def test_capture(self):
        from check_boot import Fixtures
        header = Fixtures.sample.splitlines()[:2]
        health = dict(boots=2, heap=80000, minHeap=60000, stack=1024, eventsLost=0,
                      pointsLost=0, tripsLost=0, flash=16777216, psram=8388608, storageMounted=True)
        snapshots = []
        for n in range(433):
            snapshots.extend([json.dumps(dict(simulation=False, firmware="0.4.0",
                              id="nova-0123456789ab", seq=n, uptime=n*600)), json.dumps(health)])
        capture = "\n".join(header + snapshots)
        self.assertEqual(endurance(capture)["hours"], 72)
        for bad in (capture.replace('"boots": 2', '"boots": 3', 1),
                    capture.replace('"pointsLost": 0', '"pointsLost": 1', 1),
                    capture.replace('"simulation": false', '"simulation": true', 1),
                    "\n".join(header + snapshots[:-2]), capture + capture):
            with self.assertRaises(ValueError):
                endurance(bad)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["power", "calibration", "endurance", "self-test"])
    parser.add_argument("file", type=Path, nargs="?")
    parser.add_argument("--max-gap", type=float, default=1.0)
    parser.add_argument("--tolerance-v", type=float, default=0.1)
    args = parser.parse_args()
    if args.mode == "self-test":
        result = unittest.TextTestRunner().run(unittest.defaultTestLoader.loadTestsFromTestCase(SyntheticTests))
        return 0 if result.wasSuccessful() else 1
    if not args.file:
        parser.error("Provide a local file")
    try:
        with args.file.open(encoding="utf-8-sig", newline="") as src:
            if args.mode == "power":
                data = power(csv.DictReader(src, strict=True), args.max_gap)
            elif args.mode == "calibration":
                data = calibration(csv.DictReader(src, strict=True), args.tolerance_v)
            else:
                data = endurance(src.read())
        print(json.dumps(data, allow_nan=False, indent=2))
    except (ValueError, KeyError, TypeError, OSError, csv.Error, OverflowError) as err:
        print("Rejected capture:", str(err) if type(err) is ValueError else "check file and format", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
