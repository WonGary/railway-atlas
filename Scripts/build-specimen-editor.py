"""Make editable handles from the installed TTFs; print unedited letters with the exact font."""
import json
from pathlib import Path
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]
R = ROOT / "Sources/RailwayAtlas/Resources"

class Handles(BasePen):
    def __init__(self, glyphs):
        super().__init__(glyphs)
        self.contours = []
    def _moveTo(self, p): self.contours.append([p])
    def _lineTo(self, p): self.contours[-1].append(p)
    def _qCurveToOne(self, c, b):
        a = self.contours[-1][-1]
        for t in (0.25, 0.5, 0.75, 1.0):
            self._lineTo(tuple((1-t)**2*x+2*(1-t)*t*y+t*t*z for x,y,z in zip(a,c,b)))
    def _closePath(self): pass

def main():
    metrics = json.loads((R / "ticket-digit-metrics.json").read_text())
    editor = {}
    for role,m in metrics.items():
        path = R / ("RailSpecimen"+role.title()+"-Regular.ttf")
        assert (ROOT / "Web/fonts" / path.name).read_bytes() == path.read_bytes()
        font = TTFont(path)
        glyphs, cmap = font.getGlyphSet(),font.getBestCmap()
        editor[role] = {}
        for i in range(10):
            pen = Handles(glyphs)
            g = glyphs[cmap[ord(str(i))]]; g.draw(pen)
            editor[role][str(i)] = [[[round((x*m["advance"][i]/g.width-m["origin"][i])/m["scale"],2),
                                      round((-y/1000-m["baseline"])/m["scale"],2)] for x,y in loop]
                                    for loop in pen.contours]
    data = json.dumps(editor,separators=(",",":"))
    (R/"specimen-editor.json").write_text(data+"\n")
    (ROOT/"Web/data/specimen-editor.js").write_text("globalThis.RailSpecimenEditor="+data+";\n")

if __name__ == "__main__": main()
