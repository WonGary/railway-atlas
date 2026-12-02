"""Index pinned CRTransfer editions. Dates come from data/version, not commit timestamps."""
import argparse
import hashlib
import json
import sqlite3
from pathlib import Path

PINNED = (
    ("oct11", "2025-10-11", "b40721fcaaed2dee08f4ea3bcef201ffa2ee2f34",
     (20159866, "35b846a3bc10891a59923172d480c68de4b7311f", "6dba19dbd741ce1e76b2093b1b0362c3eb371594d3c9040d65639a91d2f38d8e"),
     (37490, "188dfce2a448db060d6008f6cacbd4e5e30a0c66", "4e0e4f8cae900f8a86edbc622ca15cd62e6bb84272cd8df39beebd4c0f7194af")),
    ("oct18", "2025-10-18", "eef5c2e2393892f309de79b4d1abb430dd2dba8a",
     (15653447, "f683ce87ba7a118ac8e491741c2febb965b27b80", "01dfaa7a8e85fad2773a9aee3222f97a5a35f6cd98a6d200f0ed88025daa1777"),
     (6987, "10cdbb73dca94130853ec4cdb9445deb422751d7", "431727cbba5e109b3302fb807208e53c3549d9c5178d6d8bcf4f9f39815bf79c")),
    ("jan23", "2026-01-23", "f87418f3d3ebfbfa4cfa92e01a42c4d689fe817a",
     (25648507,"4d0599e83a21d9a2087d1010be3359c74e51c752","003d9944f10f288dd259931739ead50ca0b1bca2b4a5a0c91b50ce066e434983"),
     (12312,"d3aa53a87116d74347d28bb7ced484043c4b6666","0436f6f1c50e1fa4f8b4b6d0dee31869a83636dc858fd8ac3151564eaf85e314")),
    ("jan30", "2026-01-30", "1364dfe1410e1014936131c0f854c277c154a592",
     (26525732,"3f1663dc581d0db53b5f9956ccbe39127b12ccb0","c772be9e38a3dbddf8d9389cee9af1ff1937baebfdca0c4c12b977cd39458a18"),
     (14213,"6117bc33d4868e18de5e4a010240fbc1f0bdc481","5007608bd5cede50f1b46bef84ff17429c92299d7fa664c4007596914d8dfd9a")),
    ("mar28", "2026-03-28", "d7b41e14f7884d9fb9667440894e3b1b6abe1b27",
     (16852986,"9e8a253bf8e3dac5213564b7adaa0416bb9711b6","b26544d18fbb0fdaf16800b48c342a1f2fb1c5cee007e8c8494d143634a0a4f2"),
     (10495,"383f1dd84b33fd42562740e65d5cd78b6349e09c","0019a80f77ec23bb5e0761028cc80d743435f3c87adf333277cf220b0eb00967")),
    ("apr03", "2026-04-03", "d2361bb2f9cf210bcfe057d6653adbc57c0d3d65",
     (17705692,"21274569a5b8ca1ef54b27b9f965739e9dde9eee","22ca12a22d6f478504e7a4fe0007e906e0edf7a9fac4257df94abe7f8a2ac74d"),
     (14120,"b603b4f6fa2fc489d55bac8d0f1ef24197c2d02c","1f89d266777c14330b69c973eb124a60f7ceaa893419f690e810f07d199f78b2")),
)


def verified(path, pin):
    data = path.read_bytes()
    actual = (len(data), hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest(), hashlib.sha256(data).hexdigest())
    if actual != pin:
        raise ValueError(f"pinned source mismatch: {path.name}")
    return json.loads(data)


def build(inputs, calendar, output):
    existing = []
    if str(calendar) != "-":
        with sqlite3.connect(calendar.resolve().as_uri() + "?mode=ro", uri=True) as old:
            if old.execute("select commit_id from public_meta").fetchall() != [("d06894b12261b07c75e54274d0731b5f4bf0dd77",)]:
                raise ValueError("unknown public calendar")
            existing = old.execute("select distinct edition,commit_id from fare order by edition,commit_id").fetchall()
    with output.open("xb"):
        pass
    db = sqlite3.connect(output)
    db.executescript("""
        PRAGMA application_id=1380012881; PRAGMA user_version=1;
        CREATE TABLE edition(day TEXT,commit_id TEXT,external INTEGER,PRIMARY KEY(day,commit_id));
        CREATE TABLE profile(id INTEGER PRIMARY KEY,calls TEXT NOT NULL);
        CREATE TABLE train(code TEXT,day TEXT,full_name TEXT,profile INTEGER,nondaily INTEGER);
    """)
    db.executemany("INSERT INTO edition VALUES(?,?,1)", existing)
    profiles = {}
    for tag, day, commit, timetable, nondaily in PINNED:
        raw = verified(inputs / f"{tag}-rdat.json", timetable)["t"]
        conditional = set(verified(inputs / f"{tag}-ndt.json", nondaily))
        db.execute("INSERT INTO edition VALUES(?,?,0)", (day, commit))
        entries = []
        for service in raw:
            name = service["tn"]
            calls = [[p["n"], p["a"], p["d"], p["km"]] for p in service["s"]]
            body = json.dumps(calls, ensure_ascii=False, separators=(",", ":"))
            if body not in profiles:
                profiles[body] = len(profiles) + 1
                db.execute("INSERT INTO profile VALUES(?,?)", (profiles[body], body))
            codes = name.split("/")
            marked = name in conditional or not conditional.isdisjoint(codes)
            for alias in sorted(set(codes)):
                entries.append((alias, day, name, profiles[body], int(marked)))
        db.executemany("INSERT INTO train VALUES(?,?,?,?,?)", entries)
        print(day, "source records", len(raw), "indexed names", len(entries))
    db.execute("CREATE INDEX by_number_day ON train(code,day)")
    db.commit()
    if db.execute("PRAGMA quick_check").fetchone() != ("ok",):
        raise ValueError("invalid output")
    db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("inputs", "calendar", "output"):
        parser.add_argument(arg, type=Path)
    a = parser.parse_args()
    build(a.inputs, a.calendar, a.output)
