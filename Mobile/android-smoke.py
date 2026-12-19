"""Verify the installed release through Android's accessibility tree, offline."""
import os
import re
import subprocess
import time
from html.parser import HTMLParser
import plistlib
from pathlib import Path
from xml.etree import ElementTree


SERIAL = os.environ.get("ANDROID_SERIAL")
PACKAGE = "app.railwayatlas.android"
UI_XML = "/sdcard/railway-window.xml"


def adb_command(*args):
    command = ["adb"]
    if SERIAL:
        command.extend(["-s", SERIAL])
    return command + list(args)


def shell(*args, timeout=12):
    return subprocess.check_output(adb_command("shell", *args), text=True,
                                   stderr=subprocess.STDOUT, timeout=timeout).strip()


def dump_ui():
    output = shell("uiautomator", "dump", UI_XML)
    # uiautomator sometimes returns success on a null root and leaves an older XML file.
    if "dumped to" not in output.lower():
        raise ValueError(output[-300:] or "uiautomator returned no result")
    return ElementTree.fromstring(shell("cat", UI_XML))


def find(label, aliases=()):
    expected = {label, *aliases}
    deadline = time.monotonic() + 55
    diagnostic = "No Android snapshot"
    while time.monotonic() < deadline:
        try:
            visible = []
            for node in dump_ui().iter("node"):
                if node.get("package") != PACKAGE or node.get("visible-to-user") == "false":
                    continue
                labels = (node.get("text", "").strip(), node.get("content-desc", "").strip())
                bounds = list(map(int, re.findall(r"-?\d+", node.get("bounds", ""))))
                if len(bounds) != 4 or bounds[2] <= bounds[0] or bounds[3] <= bounds[1]:
                    continue
                if any(text in expected for text in labels):
                    print(f"Found {label} at {bounds}", flush=True)
                    return bounds
                visible.extend(text for text in labels if text)
            diagnostic = f"Visible app labels: {visible[:40]}"
        except (ValueError, ElementTree.ParseError, subprocess.SubprocessError) as exc:
            diagnostic = str(exc)
        time.sleep(1)
    raise RuntimeError(f"Timed out looking for {label}. {diagnostic}")


def tap(label, aliases=()):
    x1, y1, x2, y2 = find(label, aliases)
    shell("input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


def main():
    # The installed revision is also checked by SHA-256 before this script runs.
    # WebView can expose the badge title as its accessible name instead of its text.
    class VersionBadge(HTMLParser):
        title = None
        def handle_starttag(self, tag, attributes):
            attrs = dict(attributes)
            if tag == "span" and attrs.get("id") == "versionBadge":
                self.title = attrs.get("title")

    root = Path(__file__).resolve().parents[1]
    badge = VersionBadge()
    badge.feed((root / "Web/index.html").read_text())
    version = (root / "Mobile/VERSION").read_text().strip()
    package = shell("dumpsys", "package", PACKAGE)
    if not re.search(r"(?m)^\s*versionName=" + re.escape(version) + r"\s*$", package):
        raise RuntimeError(f"Installed Android package does not report version {version}")
    major, minor, patch = map(int, version.split("."))
    build = int(plistlib.loads((root / "Config/Info.plist").read_bytes())["CFBundleVersion"])
    code = (major * 1_000_000 + minor * 1_000 + patch) * 100 + build
    if not re.search(r"(?m)^\s*versionCode=" + str(code) + r"\b", package):
        raise RuntimeError(f"Installed Android package does not report versionCode {code}")
    if shell("settings", "get", "global", "airplane_mode_on") != "1":
        raise RuntimeError("Expected the emulator to remain offline")
    print(f"Installed {version} ({code}) with airplane mode on.", flush=True)
    find("搜索车站")
    find("全国")
    # r21 起顶栏按钮统一叫“面板”；手机上面板标题并入标签行，改认设置页的分组名。
    tap("打开面板", ("打开图层与工作区",))
    find("底图与站点", ("地图底图",))  # 分组标题会连同当前值一起读出，改认分组里的“地图底图”
    tap("设置")
    find("地图模式", ("地图设置",))
    # Below 901 CSS pixels the compact header deliberately hides #versionBadge.
    # Exercise the phone UI first, then verify the same installed APK's wide header.
    try:
        shell("wm", "size", "1600x2240")
        shell("wm", "density", "240")
        find(version, (badge.title,) if badge.title else ())
    finally:
        shell("wm", "density", "reset")
        shell("wm", "size", "reset")
    print("Opened the offline map, layers and settings in the installed APK on Android 15.")


if __name__ == "__main__":
    main()
