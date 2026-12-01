"""Build the synchronous offline web catalog from the native bundle resources.

With --fonts, regenerate digit contours from CRTicket Digits and Liberation Serif.
The editor uses the same design grid and outlines on every platform.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "Sources/RailwayAtlas/Resources"
CJK_FACES = {
    "AtlasTicketSong": "490a57d8e5e94cb01402fed126dc009561baf585",
    "AtlasTicketHei": "fc0fda9394367c16c1af7555a2ae4d5e2e6a6f02",
}


def build_cjk(name, filename):
    """Subset the pinned mainland face; both renderers receive the same outlines."""
    from fontTools import subset
    from fontTools.ttLib import TTFont
    raw = Path(filename).read_bytes()
    if hashlib.sha1(b"blob %d\0" % len(raw) + raw).hexdigest() != CJK_FACES[name]:
        raise SystemExit(f"Unexpected source font for {name}; see TICKET-FONTS.txt")
    chars = set(chr(n) for n in range(32, 127))
    # GB 2312 characters and punctuation, plus the rarer characters on the map.
    for lead in range(0xa1, 0xf8):
        for trail in range(0xa1, 0xff):
            chars.update(bytes([lead, trail]).decode("gb2312", errors="ignore"))
    stations = json.loads((ROOT/"Web/station-directory/print-station-codes.json").read_text())["stations"]
    chars.update("".join(stations) + "¥￥·—")
    font = TTFont(filename, recalcTimestamp=False)
    options = subset.Options()
    options.layout_features = []
    options.name_IDs = ["*"]
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(text="".join(sorted(chars)))
    subsetter.subset(font)
    # Private family names also avoid conflicts with a user's full Noto install.
    names = font["name"]
    for record in names.names:
        value = {1:name, 2:"Regular", 3:name+"-1", 4:name, 6:name, 16:name, 17:"Regular"}.get(record.nameID)
        if value is not None:
            record.string = value.encode(record.getEncoding())
    cff = font["CFF "].cff
    cff.fontNames[0] = name
    cff.topDictIndex[0].FullName = cff.topDictIndex[0].FamilyName = name
    font.save(DATA / (name + ".otf"))
    web_dir = ROOT / "Web/fonts"
    web_dir.mkdir(exist_ok=True)
    font.flavor = "woff2"
    font.save(web_dir / (name + ".woff2"))


def simplify(points, tolerance=.58):
    if len(points) <= 2:
        return points
    a, b = points[0], points[-1]
    dx, dy = b[0] - a[0], b[1] - a[1]
    def distance(p):
        t = max(0, min(1, ((p[0]-a[0])*dx + (p[1]-a[1])*dy) / (dx*dx + dy*dy or 1)))
        return math.hypot(p[0]-a[0]-t*dx, p[1]-a[1]-t*dy)
    cut = max(range(1, len(points)-1), key=lambda i: distance(points[i]))
    if distance(points[cut]) <= tolerance:
        return [a, b]
    return simplify(points[:cut+1])[:-1] + simplify(points[cut:])


def outlines(filename, characters="0123456789"):
    from fontTools.pens.basePen import BasePen
    from fontTools.ttLib import TTFont
    font = TTFont(filename)
    glyphs = font.getGlyphSet()
    names = [font.getBestCmap()[ord(d)] for d in characters]
    bottom = min(font["glyf"][name].yMin for name in names)
    top = max(font["glyf"][name].yMax for name in names)
    scale = 94 / (top-bottom)
    output = {}
    em = font["head"].unitsPerEm
    metrics = {"scale": round(1 / (scale * em), 8),
               "baseline": round(-(top + 3 / scale) / em, 8),
               "advance": [], "origin": []}
    for digit, name in enumerate(names):
        contours = []
        glyph = font["glyf"][name]
        mid = (glyph.xMin + glyph.xMax)/2
        advance, _ = font["hmtx"][name]
        metrics["advance"].append(round(advance / em, 8))
        # The pen already applies the hmtx left bearing. Undo only the centering
        # of the editing grid when positioning its contour at the print origin.
        metrics["origin"].append(round((mid - 40 / scale) / em, 8))
        class Pen(BasePen):
            def _moveTo(self, p):
                contours.append([p])
            def _lineTo(self, p):
                contours[-1].append(p)
            def _qCurveToOne(self, c, p):
                start = contours[-1][-1]
                for i in range(1, 13):
                    t = i/12
                    contours[-1].append(tuple((1-t)**2*a+2*(1-t)*t*b+t*t*z for a,b,z in zip(start,c,p)))
            def _closePath(self):
                pass
        glyphs[name].draw(Pen(glyphs))
        mapped_contours = [[(40+(x-mid)*scale, 3+(top-y)*scale) for x,y in c] for c in contours]
        # CRTicket builds each pen stroke out of overlapping brush stamps. Join
        # them first so the editor exposes the outside edge and counters only.
        if len(contours) > 3 and characters == "0123456789":
            from shapely.geometry import Polygon
            from shapely.ops import unary_union
            joined = unary_union([Polygon(c).buffer(0) for c in mapped_contours if len(c) >= 3])
            polygons = [joined] if joined.geom_type == "Polygon" else joined.geoms
            mapped_contours = [list(ring.coords)[:-1] for poly in polygons
                               for ring in (poly.exterior, *poly.interiors) if abs(Polygon(ring).area) >= 1]
        loops = []
        for mapped in mapped_contours:
            loop = simplify(mapped+[mapped[0]])[:-1]
            if len(loop) >= 3:
                loops.append([[round(x,1), round(y,1)] for x,y in loop])
        output[characters[digit]] = loops
    return output, metrics


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--fonts", nargs=2, metavar=("CRTICKET", "LIBERATION_SERIF"))
    parser.add_argument("--train-letters", metavar="LIBERATION_SERIF")
    parser.add_argument("--cjk", nargs=2, metavar=("NOTO_SERIF_SC_MEDIUM", "NOTO_SANS_SC_REGULAR"))
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.cjk:
        for name, filename in zip(CJK_FACES, args.cjk):
            build_cjk(name, filename)
    glyph_file = DATA / "ticket-digits.json"
    metrics_file = DATA / "ticket-digit-metrics.json"
    if args.fonts:
        generated = dict(zip(("body", "train"), map(outlines, args.fonts)))
        for index, dest in enumerate((glyph_file, metrics_file)):
            dest.write_text(json.dumps({k: v[index] for k, v in generated.items()}, separators=(",", ":")) + "\n")
    letters_file = DATA / "ticket-service-letters.json"
    if args.train_letters:
        alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        letters, m = outlines(args.train_letters, alphabet)
        extra = {k:{"loops":letters[k],"scale":m["scale"],"baseline":m["baseline"],
                    "advance":m["advance"][i],"origin":m["origin"][i]} for i,k in enumerate(alphabet)}
        letters_file.write_text(json.dumps(extra,separators=(",",":"))+"\n")
    catalog = {"letters":json.loads(letters_file.read_text()),"seats":json.loads((DATA/"ticket-seats.json").read_text()),
               "codes":json.loads((DATA/"ticket-seat-codes.json").read_text()), "digits":json.loads(glyph_file.read_text()),
               "metrics":json.loads(metrics_file.read_text()), "print":json.loads((DATA/"ticket-print.json").read_text())}
    js = "// Generated by Scripts/build-ticket-resources.py\n"+"globalThis.TicketStockCatalog = "+json.dumps(catalog,separators=(",",":"),ensure_ascii=False)+";\n"
    target = ROOT / "Web/data/ticket-stock.js"
    license_text = (DATA/"TICKET-FONTS.txt").read_bytes()
    web_license = ROOT/"Web/licenses/TICKET-FONTS.txt"
    if args.check:
        for name in CJK_FACES:
            if not (DATA/(name+".otf")).is_file() or not (ROOT/"Web/fonts"/(name+".woff2")).is_file():
                raise SystemExit(f"Missing ticket typeface {name}")
        if target.read_text() != js or web_license.read_bytes() != license_text:
            raise SystemExit("Rebuild the web ticket catalog")
    else:
        target.write_text(js)
        web_license.write_bytes(license_text)
