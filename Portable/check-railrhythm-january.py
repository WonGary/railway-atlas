"""Compare the two public January stop lists with the pinned originating-day calendar, offline."""
import argparse
import collections
import csv
import datetime as dt
import gzip
import hashlib
import importlib.util
import io
import json
import re
from pathlib import Path


def sibling(stem):
    spec = importlib.util.spec_from_file_location(stem, Path(__file__).with_name(stem + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


rr = sibling("archive-railrhythm-january")
cal = sibling("build-passport-calendar")
KEY = re.compile(r"[A-Za-z0-9]{12}")


def local_snapshot(folder, day):
    """Never use the fetch path in the archiver, even if a local file is missing."""
    data = []
    for kind, size, blob in rr.FILES[day]:
        with gzip.open(folder / day / (kind + "_list" + day + ".json.gz"), "rb") as f:
            raw = f.read(size + 1)
        if len(raw) != size or hashlib.sha1(f"blob {size}\0".encode() + raw).hexdigest() != blob:
            raise ValueError("stop-list file differs from pinned Git blob")
        data.append(json.loads(raw, object_pairs_hook=rr.no_duplicates))
    return data


def rows_on(calendars):
    stations = collections.defaultdict(set)
    for row in csv.reader(io.StringIO(cal.read(calendars, "station.min.csv"))):
        if len(row) >= 2:
            stations[row[1]].add(row[0])
    station = {k: next(iter(v)) for k, v in stations.items() if len(v) == 1}
    start, end = cal.calday("250105"), cal.calday("250410")
    all_ids = set()
    rows = collections.defaultdict(set)
    unknown = set()
    bulletins = json.loads(Path(__file__).with_name("calendar-bulletins.json").read_bytes())
    if any(b["period"] == start.isoformat() for b in bulletins):
        raise ValueError("a new January bulletin must be applied before testing")
    for block in cal.read(calendars, "cr250105.min.csv").replace("\r\n", "\n").strip().split("\n\n"):
        lines = list(csv.reader(io.StringIO(block)))
        heads = [x for x in lines if x and KEY.fullmatch(x[0])]
        if not heads:
            continue
        all_ids.update(h[0] for h in heads)
        try:
            timetable = tuple(map(tuple, cal.timetable([x for x in lines if x and x not in heads], station)))
        except ValueError:
            unknown.update(h[0] for h in heads)
            continue
        for h in heads:
            try:
                if len(h) < 2 or not cal.names(h):
                    raise ValueError("no train label")
                days = cal.calendar(h[2] if len(h) > 2 else "", start, end)
                rows[h[0]].add((days, tuple(cal.names(h)), timetable))
            except ValueError:
                unknown.add(h[0])
    return start, all_ids, rows, unknown


def stop_profile(seq):
    if not isinstance(seq, list) or not 2 <= len(seq) <= 250:
        raise ValueError("bad sequence")
    out, previous, number = [], -1, 0
    for i, s in enumerate(seq):
        raw_no, raw_day = str(s["station_no"]), str(s["arrive_day_diff"])
        if not raw_no.isascii() or not raw_no.isdigit() or not raw_day.isascii() or not raw_day.isdigit():
            raise ValueError("bad stop or day number")
        name, j, day = s["station_name"], int(raw_no), int(raw_day)
        if not isinstance(name, str) or not name.strip() or j <= number or day > 14 or (i == 0 and day):
            raise ValueError("unordered stops or days")
        number = j
        def minute(value):
            if not cal.CLOCK.fullmatch(value):
                raise ValueError("invalid time")
            return day * 1440 + cal.clock(value)
        a = None if i == 0 else minute(s["arrive_time"])
        d = None if i == len(seq) - 1 else minute(s["start_time"])
        if a is not None and a <= previous:
            raise ValueError("nonmonotone arrival")
        if a is not None and d is not None and d < a:
            d += 1440
        out.append((name, a, d))
        previous = d if d is not None else a
    return tuple(out)


def audit(folder, calendars):
    start, all_ids, rows, unknown = rows_on(calendars)
    report = {
        "stopListCommit": rr.COMMIT, "originDayCalendarCommit": cal.sources.COMMIT,
        "checks": "exact service ID, public train label, active originating day, unique full station order and arrival/departure minutes including midnight",
        "limitations": "The publisher reports mixed dates for 2025-01-22. Counts describe listed keys. An exact match corroborates a published timetable, not track geometry or actual operation.",
        "publisherNote": f"https://github.com/{rr.REPO}/blob/{rr.COMMIT}/README.md",
        "dates": {},
    }
    for day in sorted(rr.FILES):
        labels, schedules = local_snapshot(folder, day)
        names = collections.defaultdict(set)
        for label, key in labels.items():
            if not isinstance(key, str) or not KEY.fullmatch(key):
                raise ValueError("bad service ID in published list")
            names[key].add(label)
        date = dt.datetime.strptime(day, "%Y%m%d").date()
        offset = (date - start).days
        counts, spotlight = collections.Counter(), {}
        for key, ns in names.items():
            profile = None
            if key in schedules:
                try:
                    profile = stop_profile(schedules[key])
                except (KeyError, TypeError, ValueError):
                    pass
            if key not in schedules:
                reason = "missingStopList"
            elif profile is None:
                reason = "unusableStopList"
            elif key not in all_ids:
                reason = "keyAbsentFromCalendar"
            elif key in unknown:
                reason = "calendarUnresolved"
            else:
                active = {(aliases, times) for mask, aliases, times in rows[key] if mask[offset] == "1"}
                matched = {times for aliases, times in active if ns.intersection(aliases)}
                if not active:
                    reason = "noActiveRowAtSampledOrigin"
                elif not matched:
                    reason = "publicNumberConflict"
                elif len({times for _, times in active}) > 1:
                    reason = "conflictingActiveProfiles"
                elif profile not in matched:
                    reason = "stopOrTimeMismatch"
                else:
                    reason = "exactDatedSchedule"
            counts[reason] += 1
            for label in {"K610", "K1666"} & ns:
                spotlight[label] = {"publicKey": key, "stops": len(profile or ()), "result": reason}
        if sum(counts.values()) != len(names):
            raise ValueError("incomplete enumeration")
        report["dates"][date.isoformat()] = {
            "listedKeys": len(names), "counts": dict(sorted(counts.items())), "publicExamples": spotlight,
        }
    return report


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ["public_stops", "public_calendars", "new_report"]:
        p.add_argument(arg, type=Path)
    args = p.parse_args()
    report = audit(args.public_stops, args.public_calendars)
    with args.new_report.open("x") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
        f.write("\n")
    for day, r in report["dates"].items():
        print(day, r["counts"].get("exactDatedSchedule", 0), "/", r["listedKeys"], r["publicExamples"])
