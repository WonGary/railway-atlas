"""Exercise the packaged WebView through Android accessibility, including an offline cold start."""
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

import uiautomator2 as u2

APP = "app.railwayatlas.android"
device = u2.connect()


def shell(*args):
    return subprocess.check_output(["adb", "shell", *args], text=True).strip()


def find(text, scroll=False, timeout=35):
    end = time.monotonic() + timeout
    attempts = 0
    while time.monotonic() < end:
        tree = ET.fromstring(device.dump_hierarchy())
        parents = {child: parent for parent in tree.iter() for child in parent}
        if any(n.get("resource-id") == "android:id/alertTitle" and
               n.get("text") in ("Pixel Launcher isn't responding", "Messages isn't responding") for n in tree.iter("node")):
            device(text="Close app").click()
            shell("am", "start", "-W", "-n", APP + "/.AtlasActivity")
            continue
        for node in tree.iter("node"):
            values = (node.get("text", ""), node.get("content-desc", ""))
            if any(text in value for value in values) and node.get("package") == APP:
                numbers = list(map(int, re.findall(r"-?\d+", node.get("bounds", ""))))
                if len(numbers) == 4 and numbers[2] > numbers[0] and numbers[3] > numbers[1]:
                    x, y = (numbers[0] + numbers[2]) // 2, (numbers[1] + numbers[3]) // 2
                    # WebView may expose text below clipped panes without scrollable=true.
                    left, top, right, bottom = numbers
                    ancestor = parents.get(node)
                    while ancestor is not None:
                        rect = list(map(int, re.findall(r"-?\d+", ancestor.get("bounds", ""))))
                        if len(rect) == 4 and rect[2] > rect[0] and rect[3] > rect[1]:
                            left = max(left, rect[0])
                            top = max(top, rect[1])
                            right = min(right, rect[2])
                            bottom = min(bottom, rect[3])
                        ancestor = parents.get(ancestor)
                    if right-left >= 4 and bottom-top >= min(30, numbers[3]-numbers[1]):
                        return (left+right)//2, (top+bottom)//2
        if scroll and attempts > 0:
            pane = device(scrollable=True, packageName=APP)
            if pane.exists: pane.scroll.vert.forward(steps=25)
        attempts += 1
        time.sleep(.6)
    raise AssertionError(f"Missing Android control {text}: {device.dump_hierarchy()[:3500]}")


def tap(text, scroll=False):
    x, y = find(text, scroll)
    print("Tap", text, x, y, flush=True)
    shell("input", "tap", str(x), str(y))


def open_panel():
    shell("am", "force-stop", APP)
    shell("am", "start", "-W", "-n", APP + "/.AtlasActivity")
    find("铁道漫游")
    # WebView versions expose accessible names as either text or descriptions.
    # Validate the visible close control and the actual map entry, not a caption.
    def panel_visible():
        try:
            find("关闭工作区", timeout=2)
            return True
        except AssertionError:
            return False
    for _ in range(3):
        if panel_visible():
            break
        time.sleep(2)
        if device(resourceId="android:id/floating_toolbar_menu_item_text").exists:
            device.press("back")
            time.sleep(1)
        if not panel_visible():
            tap("打开面板")
            time.sleep(1)
    find("关闭工作区")


def open_viewer():
    open_panel()
    tap("数据来源与区域地图", scroll=True)
    x, y = find("全国铁路离线地图", scroll=True)
    if y > 2000:
        device.swipe(230, 1930, 230, 1390, 0.45)
        time.sleep(0.8)
    tap("全国铁路离线地图", scroll=True)
    find("2994 条线路或分段")
    assert device.app_current()["package"] == APP
    print("Opened the bundled viewer from the app layer panel.", flush=True)


def small_region():
    tap("下载细轨")
    selector = device(text="范围", clickable=True, packageName=APP)
    assert selector.exists(timeout=8)
    selector.click()
    tap("青藏高原西南部")


def main():
    shell("wm", "size", "720x2400")
    shell("wm", "density", "240")
    open_viewer()
    small_region()
    tap("下载到本机")
    find("5/5", timeout=85)
    print("Downloaded the five plateau cells.", flush=True)
    shell("cmd", "connectivity", "airplane-mode", "enable")
    shell("svc", "wifi", "disable")
    shell("svc", "data", "disable")
    assert shell("settings", "get", "global", "airplane_mode_on") == "1"
    open_viewer()
    small_region()
    find("5/5")
    tap("关闭")
    field = device(className="android.widget.EditText")
    assert field.exists(timeout=10)
    field.click()
    field.set_text("甘其毛都")
    tap("甘其毛都站 · 甘泉线")
    find("19 个有来源的站所")
    assert device.app_current()["package"] == APP
    print("Offline cold start retained the region and found Ganqimaodu on Ganquan Railway.", flush=True)
    open_panel()
    tap("设置")
    tap("使用手册", scroll=True)
    find("铁道漫游使用手册")
    assert device.app_current()["package"] == APP
    tap("返回地图")
    find("铁道漫游")
    find("打开面板")
    print("Offline settings opened the bundled guide and returned to the map.", flush=True)


if __name__ == "__main__":
    try:
        main()
    finally:
        receipts = Path("android-cnrail-receipts")
        receipts.mkdir(exist_ok=True)
        device.screenshot(str(receipts / "screen.png"))
        (receipts / "screen.xml").write_text(device.dump_hierarchy(), encoding="utf-8")
