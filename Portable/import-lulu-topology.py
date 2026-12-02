#!/usr/bin/env python3
"""Convert the two pinned, public March 2026 CSVs into an offline routing witness."""
import argparse
import csv
import hashlib
import io
import json
import re
from pathlib import Path


EDITION = "2026-03-28"
COMMIT = "d07503399de84be870d2881b6adcf05d46e6cf81"
SOURCE = f"https://github.com/MichealWangYZ/lltskb-rail-query/tree/{COMMIT}"
FILES = {
    "routes.csv": (256535, "14c7d4f98f394ab726f914bfa5ec0d65ae97f2444247a392d7ce4de533f4fad2",
                   "route_idx route_name station_seq station_name telegraph_code km_from_start"),
    "services.csv": (1798744, "8cbeb30b66013fc55996b9498365173088de49479e5481d73fe8d47fdb15e788",
                     "service_id origin_station stop_seq station_name route_id"),
}


def read(folder, filename):
    size, digest, header = FILES[filename]
    with (folder / filename).open("rb") as f:
        raw = f.read(size + 1)
    if len(raw) != size or hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError(f"{filename}: 长度或 SHA-256 与固定版本不符")
    rows = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    if rows.fieldnames != header.split():
        raise ValueError(f"{filename}: 表头不符")
    for row in rows:
        if None in row or any(not s or s != s.strip() or not s.isprintable() for s in row.values()):
            raise ValueError(f"{filename}:{rows.line_num}: 字段缺失或无效")
        yield row


def convert(folder):
    lines, routes = {}, {}
    for row in read(folder, "routes.csv"):
        idx, seq, km = (int(row[col]) for col in ("route_idx", "station_seq", "km_from_start"))
        line = lines.setdefault(idx, dict(id=idx, name=row["route_name"], stations=[]))
        if idx <= 0 or line["name"] != row["route_name"] or seq != len(line["stations"]) or not 0 <= km <= 100000:
            raise ValueError("线路编号、名称、站序或里程有误")
        line["stations"].append(dict(name=row["station_name"], code=row["telegraph_code"], kilometre=km))
    for row in read(folder, "services.csv"):
        sid, end = row["service_id"], row["origin_station"]  # actual terminus in the provider's route format
        seq, idx = int(row["stop_seq"]), int(row["route_id"])
        route = routes.setdefault(sid, dict(id=sid, end=end, parts=[]))
        if not re.fullmatch(r"[0-9A-Za-z]{12}", sid) or route["end"] != end or seq != len(route["parts"]) or idx not in lines:
            raise ValueError("车次编号、终点、分段顺序或线路引用有误")
        route["parts"].append(dict(lineID=idx, **{"from": row["station_name"]}))
    if (len(lines), len(routes)) != (781, 13316):
        raise ValueError("表内数量与已核对版本不符")
    return dict(schema=1, kind="routing-only", edition=EDITION, source=SOURCE,
                files={f: dict(bytes=v[0], sha256=v[1]) for f, v in FILES.items()},
                routing=dict(lines=list(lines.values()), routes=list(routes.values())))


if __name__ == "__main__":
    cmd = argparse.ArgumentParser(description=__doc__)
    cmd.add_argument("csv_directory", type=Path)
    cmd.add_argument("new_output_json", type=Path)
    args = cmd.parse_args()
    data = convert(args.csv_directory)
    encoded = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode()
    with args.new_output_json.open("xb") as target:
        target.write(encoded)
    print(f"{EDITION}：781 条线路，13,316 条车次经由；无排图日历和到发时刻。SHA-256 {hashlib.sha256(encoded).hexdigest()}")
