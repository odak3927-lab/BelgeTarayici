"""Makes assets/font/bos.ttf: every character is a shape without any area, half
as wide as it is high. The text laid over the scanned pages of a PDF uses it.
That text is never seen, only searched and copied, so a real font would be a
waste. The shape is a line from corner to corner and back, because PDF readers
mark found text by the size of its shapes.

    pip install fonttools && python3 tool/bos_yazi.py
"""

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib.tables._g_l_y_f import Glyph

font = FontBuilder(1000, isTTF=True)
font.setupGlyphOrder([".notdef", "bosluk", "bos"])
# Latin, Greek, Cyrillic, punctuation, currency signs and symbols.
codes = [*range(0x20, 0x530), *range(0x1E00, 0x2C00), 0xFB01, 0xFB02, 0xFFFD]
# The PDF library empties the shape of the space, so that has one of its own.
font.setupCharacterMap({code: "bos" for code in codes} | {0x20: "bosluk"})
pen = TTGlyphPen(None)
pen.moveTo((0, -200))
pen.lineTo((500, 800))
pen.lineTo((0, -200))
pen.closePath()
shape = pen.glyph()
font.setupGlyf({".notdef": shape, "bosluk": Glyph(), "bos": shape})
font.setupHorizontalMetrics({name: (500, 0) for name in (".notdef", "bosluk", "bos")})
font.setupHorizontalHeader(ascent=800, descent=-200)
font.setupNameTable({"familyName": "Bos", "styleName": "Regular", "psName": "Bos"})
font.setupOS2(sTypoAscender=800, sTypoDescender=-200)
font.setupPost()
font.save("assets/font/bos.ttf")
