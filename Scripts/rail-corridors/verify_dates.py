"""Check extra KTZ dates with an independent HTML reader and IANA time zones."""
import argparse
from datetime import datetime, timedelta, timezone
import hashlib
from pathlib import Path
from zoneinfo import ZoneInfo
from bs4 import BeautifulSoup
from build_catalog import HERE, HERE_WEB, read, require
from verify_timetables import raw_duration


def verify(folder):
    seed = read(HERE_WEB / "catalog.json")
    supplement = read(HERE_WEB / "plans.json")
    ledger = read(HERE / "dated-sources.json")
    refs = {(r["train"], r["date"]): r["inputs"] for r in ledger["checks"]}
    require(len(refs) == len(supplement) == len(ledger["checks"]), "missing or duplicate proof")
    stations = seed["stations"]
    clock = lambda key: ZoneInfo(stations[key]["zone"])
    tables = {}
    for key, ref in ledger["inputs"].items():
        require(Path(key).name == key, "unexpected input name")
        raw = (folder / (key + ".txt")).read_bytes()
        require(hashlib.sha256(raw).hexdigest() == ref["tableSHA256"], "source digest " + key)
        doc = BeautifulSoup(raw, "html.parser")
        for label in doc.select("span.mobile.only"):
            label.decompose()
        if "train" not in ref:
            fields = {e.get("name"): e.get("value") for e in doc.select("input")}
            d = datetime.strptime(ref["day"], "%Y-%m-%d").strftime("%d-%m-%Y")
            require(fields.get("station_schedule_form[station]") == ref["station"] and
                    fields.get("station_schedule_form[date]") == d and
                    doc.find(string=lambda v: bool(v and " - "+d in v)), "board date " + key)
        tables[key] = [[" ".join(c.stripped_strings) for c in row.select("td,th")] for row in doc.select("table tr")]

    count = 0
    checks = 0
    def board(key, role, train, date):
        nonlocal checks
        require(ledger["inputs"][key]["day"] == date, "wrong calendar date")
        group = ""
        hits = []
        for fields in tables[key]:
            if len(fields) == 1:
                group = fields[0]
            elif group.startswith(role) and len(fields) == 7 and fields[3] == train:
                hits.append(fields)
        require(len(hits) == 1, "ambiguous or missing board " + key)
        checks += 1
        return hits[0]

    for item in supplement:
        train, day = item["train"], item["day"]
        origin, detail, destination, *others = refs[train, day]
        head = board(origin, "Өтеу", train, day)
        pattern = next(r for r in seed["trips"] if r["train"] == train)
        require(ledger["inputs"][origin]["station"] == pattern["source"] == ledger["inputs"][detail]["station"], "origin")
        require(ledger["inputs"][detail]["time"] == head[0] and ledger["inputs"][detail]["train"] == train and
                ledger["inputs"][detail]["day"] == day, "route identity")
        require(raw_duration(head[1]) == item["duration"], "origin duration")
        calls = item["calls"]
        first, last = calls[0][0], calls[-1][0]
        require(" ".join(tables[detail][0]).strip() ==
                "№ поезда: " + train + " " + stations[first]["source"] + " " + seed["ends"][train][1], "wrong direction")
        start = datetime.fromisoformat(day).replace(tzinfo=clock(first)).astimezone(timezone.utc)

        def local(key, minutes):
            return (start + timedelta(minutes=minutes)).astimezone(clock(key))

        stops, missing = [], []
        for fields in tables[detail][2:]:
            if len(fields) != 4 or fields[0] == "Станция":
                continue
            title, arrival, dwell, departure = fields
            name = title.removeprefix("Станция ").strip()
            if not arrival and not departure:
                missing.append(name)
                continue
            key, a, b = calls[len(stops)]
            require(stations[key]["source"] == name, "station order " + train)
            require(arrival == (local(key, a).strftime("%H:%M:%S") if a is not None else ""), "arrival " + key)
            onward = item["at"] if pattern.get("beyond") and key == last else b
            require(departure == (local(key, onward).strftime("%H:%M:%S") if onward is not None else ""), "departure " + key)
            if dwell:
                require(onward-a == raw_duration(dwell), "dwell " + key)
            stops.append(key)
            if key == last and pattern.get("beyond"):
                break
        require(stops == [v[0] for v in calls] and missing == pattern.get("untimed", []), "wrong stop or border")
        require(head[0] == local(first, calls[0][2]).strftime("%H:%M:%S"), "origin clock")
        stop_time = local(last, item["at"])
        partial = bool(pattern.get("beyond"))
        end = board(destination, "Транз" if partial else "Келе", train, stop_time.date().isoformat())
        require(ledger["inputs"][destination]["station"] == seed["ends"][train][0], "endpoint")
        require(end[2:6] == head[2:6], "endpoint train")
        require((end[0] if partial else end[2]) == stop_time.strftime("%H:%M:%S"), "endpoint clock")
        require((raw_duration(end[1]) if partial else 0) == item["remaining"] and
                item["at"] + item["remaining"] == calls[0][2] + raw_duration(head[1]), "total duration")
        require(partial or end[:6] == head[:6], "arrival board")
        zones = [("MER","5900893"),("TUR","2700850"),("ILE","2704820"),("ORE","2040210")] if train == "317Щ" else []
        require(len(others) == len(zones), "missing time zone checks")
        for table, (stop, station) in zip(others, zones):
            require(ledger["inputs"][table]["station"] == station, "clock station")
            departure = next(c[2] for c in calls if c[0] == stop)
            dt = local(stop, departure)
            v = board(table, "Транз", train, dt.date().isoformat())
            require(v[0] == dt.strftime("%H:%M:%S") and v[2:6] == head[2:6] and
                    raw_duration(v[1]) + departure == item["at"], "time zone duration")
        count += len(stops)
    print("PASS", len(supplement), "new dated trains,", count, "timed calls,", checks, "station checks,",
          len(tables), "distinct source tables, IANA clocks and directions")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    verify(parser.parse_args().folder)
