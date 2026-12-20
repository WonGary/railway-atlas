"""Build the shared station inspector from a China Railway GTFS release and its lines.json."""
import argparse
import csv
import io
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from zipfile import ZipFile


def minute(value):
    if not value:
        return None
    hour, minutes, _ = map(int, value.split(":"))
    return hour * 60 + minutes


def line_rows(source):
    # Both chainage and distance from the preceding station end in km. Never
    # skip a malformed first distance and silently substitute the second.
    result = []
    for name, records in source.items():
        stops = []
        for row in records:
            first = next((v.strip() for v in row[2:] if isinstance(v, str) and v.strip().endswith("km")), "")
            match = re.fullmatch(r"([0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)km", first)
            stops.append([row[1], int(match[1].replace(",", "")) if match else None])
        if stops:
            result.append([name, stops])
    return result


def normalize_calls(stops):
    """Keep the same service-day clock as the dated route index."""
    for i in range(1,len(stops)-1):
        _,arrival,departure=stops[i]
        if arrival > departure and stops[i-1][2] < arrival-1440 <= departure:
            stops[i][1]=arrival-1440
        if stops[i][1]>departure or stops[i][1]<=stops[i-1][2]:
            raise ValueError(f"Invalid time order at call {i}")
    if stops[-1][1]<=stops[-2][2]:
        raise ValueError("Invalid arrival at terminus")


def build(archive, line_file, edition):
    def rows(name):
        return csv.DictReader(io.TextIOWrapper(archive.open(name + ".txt"), encoding="utf-8-sig"))

    stations = list(rows("stops"))
    names = [row["stop_name"] for row in stations]
    ids = {row["stop_id"]: i for i, row in enumerate(stations)}
    coordinates = [[float(r["stop_lat"]), float(r["stop_lon"])] if r["stop_lat"] and r["stop_lon"] else None for r in stations]
    # Match only the known bad position. A new feed may have better survey data.
    overrides = json.loads(Path(__file__).with_name("station-coordinates.json").read_text())
    owners = {}
    for i, name in enumerate(names):
        if name in overrides:
            old, corrected, _ = overrides[name]
            if coordinates[i] == old:
                coordinates[i] = corrected
        if coordinates[i] is not None:
            previous = owners.setdefault(tuple(coordinates[i]), name)
            if previous != name:
                raise ValueError(f"Two station names share coordinates: {previous}, {name}")
    calendars = defaultdict(list)
    for row in rows("calendar_dates"):
        if row["exception_type"] != "1":
            raise ValueError("Expected an additions-only service calendar")
        calendars[row["service_id"]].append(row["date"])
    calendar_ids = {key: i for i, key in enumerate(calendars)}
    calls = defaultdict(list)
    for row in rows("stop_times"):
        times = [minute(row["arrival_time"]), minute(row["departure_time"])]
        calls[row["trip_id"]].append((int(row["stop_sequence"]), [ids[row["stop_id"]], *times]))
    trains = []
    for row in rows("trips"):
        stops = [stop for _, stop in sorted(calls.pop(row["trip_id"]))]
        if len(stops) < 2:
            raise ValueError(f"Missing stops for {row['trip_id']}")
        normalize_calls(stops)
        trains.append([row["trip_short_name"], calendar_ids[row["service_id"]], stops, row["trip_id"]])
    if calls:
        raise ValueError("Stop times reference unknown trips")
    lines = line_rows(json.loads(line_file.read_text()))
    return dict(edition=edition, names=names, coordinates=coordinates, trains=trains,
                calendars=list(calendars.values()), lines=lines)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--refresh-line-marks"]:
        path = Path(sys.argv[2])
        prefix = "globalThis.atlasRailDirectory = "
        text = path.read_text()
        assert text.startswith(prefix) and text.endswith(";\n")
        original = json.loads(text[len(prefix):-2])
        updated = line_rows(json.load(sys.stdin))
        identity = lambda lines: [(name, [s[0] for s in stops]) for name, stops in lines]
        if identity(original["lines"]) != identity(updated):
            raise ValueError("线路或站序不对应；请使用同版来源")
        changed = [(name, sum(a != b for a,b in zip(old,new))) for (name,old),(_,new) in zip(original["lines"],updated) if old != new]
        original["lines"] = updated
        path.write_text(prefix+json.dumps(original,ensure_ascii=False,separators=(",",":"),allow_nan=False)+";\n")
        print(f"修正 {len(changed)} 条线、{sum(n for _,n in changed)} 个站所里程")
        sys.exit()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("lines", type=Path)
    parser.add_argument("edition")
    parser.add_argument("output", type=Path)
    parser.add_argument("--map-points", type=Path)
    parser.add_argument("--corridors", type=Path)
    args = parser.parse_args()
    with ZipFile(args.zip) as archive:
        directory = build(archive, args.lines, args.edition)
    body = json.dumps(directory, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    args.output.write_text("globalThis.atlasRailDirectory = " + body + ";\n")
    if args.map_points:
        points = {}
        for name, pair in zip(directory["names"], directory["coordinates"]):
            if pair and 0 < pair[0] < 65 and 65 < pair[1] < 145:
                points[name] = dict(id="national:"+name, name=name, coordinate=dict(latitude=pair[0], longitude=pair[1]),
                                    tags={"railway":"station","source":"China Railway GTFS / OpenStreetMap"})
        for corridor in json.loads(args.corridors.read_text()) if args.corridors else []:
            for stop in corridor["nodes"]:
                if stop["vertex"] is not None and stop["name"] not in points:
                    lon, lat = corridor["points"][stop["vertex"]]
                    name = stop["name"]
                    points[name] = dict(id="corridor:"+name, name=name, coordinate=dict(latitude=lat, longitude=lon),
                                        tags={"railway":"station","source":"铁道漫游经由区段 / OpenStreetMap"})
        args.map_points.write_text(json.dumps(list(points.values()), ensure_ascii=False, separators=(",",":"))+"\n")
    print(f"{len(directory['trains'])} trips, {len(directory['names'])} passenger stations, {len(directory['lines'])} lines")
