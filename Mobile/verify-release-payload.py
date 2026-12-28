"""Compare packaged release resources with immutable Git blobs, without extracting the archive."""
import argparse
import collections
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import zipfile


def git(repo, *args):
    return subprocess.check_output(
        ["git", "-C", repo, *args], env={**os.environ, "GIT_NO_LAZY_FETCH": "1"}
    )


def tree(repo, revision):
    raw = git(repo, "ls-tree", "-rz", revision, "--", "Web", "Sources/RailwayAtlas/Resources",
              "Sources/RailwayCore/Resources", "Config/default-config.json", "Design/RailwayAtlas.icns")
    files = {}
    for entry in raw.split(b"\0"):
        if entry:
            meta, name = entry.split(b"\t", 1)
            mode, typ, oid = meta.split()
            if typ != b"blob" or mode not in (b"100644", b"100755"):
                raise ValueError("Unexpected resource type: " + name.decode())
            files[name.decode()] = oid.decode()
    return files


def slots(kind, files):
    """Expected ZIP-relative names below the application's resource root."""
    roots = ("station-directory/", "data/metro/", "games/")
    if kind == "ios":
        roots += ("assistant-reader/",)
    flat = {"library.js", "rail-games.js", "dated-calendar.js", "data/dated-calendar.json",
            "metro-source.js", "data/metro-index.json", "data/station-transliterations.js"}
    if kind in ("mac", "ios"):
        flat.add("data/timetable-editions.json")
        flat.update({"data/train-history/train-history.sqlite","data/train-history/reference-calls.json",
                     "data/train-history/LICENSE-MetroMan.txt"})
    result = {}
    for path, oid in files.items():
        if path.startswith("Web/"):
            name = path.removeprefix("Web/")
            if kind == "android" and (any(x.startswith(".") for x in name.split("/"))
                                      or (name.split("/")[-1] == "card-contours.json" and name != "data/card-contours.json")
                                      or name.startswith("data/rail/offline-detail/")
                                      or (name.startswith("data/rail/detail/") and name != "data/rail/detail/index.json")):
                continue
            if kind in ("android", "web"):
                dest = name
            elif kind in ("mac", "ios") and name.startswith("satellite-labels/frontiers/"):
                dest = name.removeprefix("satellite-labels/")
            elif name.startswith(roots):
                dest = name.removeprefix("data/")
            elif name in flat:
                dest = name.split("/")[-1]
            else:
                continue
        elif path.startswith("Sources/RailwayAtlas/Resources/") and kind in ("ios", "mac"):
            name = path.removeprefix("Sources/RailwayAtlas/Resources/")
            if kind == "ios" and "/" in name and not name.startswith(("RailGames/", "world-stations/", "TravelPrints/")):
                continue
            dest = ("Resources/" if kind == "mac" else "") + name
        elif path.startswith("Sources/RailwayCore/Resources/") and kind in ("ios", "mac"):
            name = path.removeprefix("Sources/RailwayCore/Resources/")
            dest = ("Resources/" if kind == "mac" else "RailwayAtlas_RailwayCore.bundle/") + name
        elif kind == "mac" and path == "Config/default-config.json":
            dest = "Resources/default-config.json"
        elif kind == "mac" and path == "Design/RailwayAtlas.icns":
            dest = "RailwayAtlas.icns"
        else:
            continue
        if dest in result:
            raise ValueError("Resource destination collision: " + dest)
        result[dest] = oid
    common = {"station-directory/overviews/index.json", "station-directory/line-entry-pins.json",
              "station-directory/paths/index.json", "station-directory/sections/index.json",
              "station-directory/paper-scan.js"}
    extra = ({"guide/index.html", "guide/features.html", "release/index.html", "app.js"}
             if kind in ("web", "android") else {("Resources/" if kind == "mac" else "") + "atlas-guide.json"})
    if kind in ("mac", "ios"):
        extra.add("timetable-editions.json")
    if not (common | extra).issubset(result):
        raise ValueError("Candidate tree lacks required map, OCR, guide or release resources")
    return result


def compare(zf, prefix, expected, algorithm):
    names = collections.Counter(x.filename for x in zf.infolist() if not x.is_dir())
    bad = {"missing": [], "changed": [], "duplicate": sorted(n for n, count in names.items() if count > 1)}
    for relative, oid in sorted(expected.items()):
        name = prefix + relative
        if name not in names:
            bad["missing"].append(relative)
            continue
        info = zf.getinfo(name)
        h = hashlib.new(algorithm, f"blob {info.file_size}\0".encode())
        with zf.open(info) as data:
            for chunk in iter(lambda: data.read(1024 * 1024), b""):
                h.update(chunk)
        if h.hexdigest() != oid:
            bad["changed"].append(relative)
    return bad


def version_info(repo, sha):
    def show(path):
        return git(repo, "show", sha + ":" + path)
    release = plistlib.loads(show("Config/Info.plist"))
    version = show("Mobile/VERSION").decode().strip()
    if not (version == show("VERSION").decode().strip() == release["CFBundleShortVersionString"]):
        raise ValueError("Platform versions disagree in Git")
    build = int(release["CFBundleVersion"])
    ma, mi, pa = map(int, version.split("."))
    return version, build, max(build, int(show("Mobile/IOS_BUILD"))), (ma*1000000 + mi*1000 + pa)*100 + build


def android_identity(badging, certificates, version, code, expected_signer=None):
    line = next((row for row in badging.splitlines() if row.startswith("package:")), "")
    fields = dict(re.findall(r"(\w+)='([^']*)'", line))
    meta = {k: fields.get(k) for k in ("name", "versionName", "versionCode")}
    errors = []
    if (meta["name"], meta["versionName"], meta["versionCode"]) != ("app.railwayatlas.android", version, str(code)):
        errors.append("Android package name/version/code")
    signers = [s.lower() for s in re.findall(
        r"(?im)^Signer #\d+ certificate SHA-256 digest: ([a-f0-9]{64})\s*$", certificates)]
    meta["signerSHA256"] = signers
    if not signers:
        errors.append("No verified Android signer digest")
    if expected_signer and signers != [expected_signer.lower()]:
        errors.append("Android signer does not match the required certificate")
    return meta, errors


def verify(args):
    sha = git(args.repo, "rev-parse", "--verify", args.commit + "^{commit}").decode().strip()
    if args.commit != sha:
        raise ValueError("Pass the full immutable commit ID")
    algorithm = git(args.repo, "rev-parse", "--show-object-format").decode().strip()
    version, build, ios_build, android_code = version_info(args.repo, sha)
    kind = args.kind
    expected = slots(kind, tree(args.repo, sha))
    errors = []
    meta = {}
    with zipfile.ZipFile(args.archive) as z:
        if kind in ("ios", "mac"):
            pattern = (r"Payload/[^/]+\.app/Info\.plist" if kind == "ios" else r"[^/]+\.app/Contents/Info\.plist")
            roots = [n for n in z.namelist() if re.fullmatch(pattern, n)]
            if len(roots) != 1:
                raise ValueError("Expected one application Info.plist")
            app = roots[0][:-len("Info.plist")]
            prefix = app + ("Resources/" if kind == "mac" else "")
            info = plistlib.loads(z.read(roots[0]))
            keys = ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
                    "CFBundleSupportedPlatforms", "UIDeviceFamily", "RailwayReleaseChannel")
            meta = {key: info.get(key) for key in keys if key in info}
            want = {"CFBundleIdentifier": "app.railwayatlas." + kind, "CFBundleShortVersionString": version,
                    "CFBundleVersion": str(ios_build if kind == "ios" else build)}
            config = "Config/XcodeInfo.plist" if kind == "ios" else "Config/Info.plist"
            want["RailwayReleaseChannel"] = plistlib.loads(git(args.repo, "show", sha+":"+config)).get("RailwayReleaseChannel")
            exe = info.get("CFBundleExecutable")
            binary_prefix = app + ("" if kind == "ios" else "MacOS/")
            if not exe or "/" in exe or binary_prefix+exe not in z.namelist() or not z.getinfo(binary_prefix+exe).file_size:
                errors.append("missing app executable")
            if kind == "ios":
                want["CFBundleSupportedPlatforms"] = ["iPhoneOS"]
                if sorted(info.get("UIDeviceFamily", [])) != [1, 2]:
                    errors.append("UIDeviceFamily")
                if not info.get("NSCameraUsageDescription"):
                    errors.append("NSCameraUsageDescription")
                try:
                    if plistlib.loads(z.read(app+"PrivacyInfo.xcprivacy")) != plistlib.loads(
                        git(args.repo, "show", sha+":Config/PrivacyInfo.xcprivacy")
                    ):
                        errors.append("privacy manifest")
                except KeyError:
                    errors.append("missing privacy manifest")
            errors.extend(key for key, val in want.items() if info.get(key) != val)
        elif kind == "android":
            prefix = "assets/"
            if not args.aapt or not args.apksigner:
                errors.append("Android metadata and signing require --aapt and --apksigner")
            else:
                badging = subprocess.check_output([args.aapt, "dump", "badging", args.archive], text=True)
                certs = subprocess.check_output([args.apksigner, "verify", "--verbose", "--print-certs",
                                                 args.archive], text=True)
                meta, errors = android_identity(badging, certs, version, android_code, args.expected_android_signer)
        else:
            prefix = "Web/"
        bad = compare(z, prefix, expected, algorithm)
        if kind in ("web", "android"):
            extras = sorted(n[len(prefix):] for n in z.namelist() if n.startswith(prefix) and not n.endswith("/")
                            and n[len(prefix):] not in expected)
            # Dependencies such as ML Kit add their own Android assets. Check names owned by the map.
            owned = {p.split("/")[0] for p in expected}
            bad["unexpected"] = extras if kind == "web" else [n for n in extras if n.split("/")[0] in owned]
        elif kind == "mac":
            bad["unexpected"] = sorted(n[len(prefix):] for n in z.namelist()
                                       if n.startswith(prefix) and not n.endswith("/") and n[len(prefix):] not in expected)
        else:
            bad["unexpected"] = sorted(n[len(prefix):] for n in z.namelist()
                                       if n.startswith(tuple(prefix+d for d in ("frontiers/", "station-directory/", "world-stations/",
                                                                                  "RailGames/", "metro/", "games/", "TravelPrints/")))
                                       and not n.endswith("/")
                                       and n[len(prefix):] not in expected)
    h = hashlib.sha256()
    with args.archive.open("rb") as data:
        for chunk in iter(lambda: data.read(1024 * 1024), b""):
            h.update(chunk)
    return {"status": "failed" if errors or any(bad.values()) else "passed",
            "observedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
            "sourceCommit": sha, "kind": kind, "filename": args.archive.name, "bytes": args.archive.stat().st_size,
            "sha256": h.hexdigest(), "version": version, "build": ios_build if kind == "ios" else build,
            "checkedResourcePaths": len(expected), "metadata": meta, "errors": errors,
            "differences": {k: {"count": len(v), "first20": v[:20]} for k,v in bad.items()},
            "runId": os.getenv("GITHUB_RUN_ID"), "runAttempt": os.getenv("GITHUB_RUN_ATTEMPT")}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    p.add_argument("--commit", required=True)
    p.add_argument("--kind", required=True, choices=("ios","android","mac","web"))
    p.add_argument("--archive", required=True, type=Path)
    p.add_argument("--aapt")
    p.add_argument("--apksigner")
    p.add_argument("--expected-android-signer", metavar="SHA256",
                   help="Require this certificate digest when checking update compatibility")
    p.add_argument("--out", required=True, type=Path)
    a = p.parse_args()
    if a.expected_android_signer and (a.kind != "android" or not re.fullmatch(r"[0-9a-fA-F]{64}", a.expected_android_signer)):
        p.error("--expected-android-signer requires Android and 64 hex digits")
    try:
        report = verify(a)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError,
            plistlib.InvalidFileException) as exc:
        report = {"status":"failed", "sourceCommit":a.commit, "kind":a.kind, "error":str(exc)}
    detail = json.dumps(report, ensure_ascii=False, indent=2)
    with a.out.open("x", encoding="utf-8") as f:
        f.write(detail+"\n")
    print(detail)
    return int(report["status"] != "passed")


if __name__ == "__main__":
    sys.exit(main())
