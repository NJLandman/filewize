# FileWize icon: NJ Landman FileWize "F" tile + magnifier (multi-size ICO 16-256)
import io, os, cairosvg
from PIL import Image
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'assets')
NAVY, TEAL, ORANGE, CORAL = '#123A5A', '#1E9A8A', '#F0A23B', '#D9583F'
F = TTFont('/usr/share/fonts/truetype/sand-box/google/Poppins/Poppins-Bold.ttf'); GS = F.getGlyphSet(); UPM = F['head'].unitsPerEm
def npath(size, x, y):
    s = size / UPM; pen = SVGPathPen(GS); g = F.getBestCmap()[ord('F')]
    GS[g].draw(TransformPen(pen, (s, 0, 0, -s, x, y))); return pen.getCommands(), GS[g].width * s
def mark(simple=False, uid='m'):
    b = [f'<defs><linearGradient id="{uid}" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{NAVY}"/><stop offset="1" stop-color="{TEAL}"/></linearGradient></defs>',
         f'<path d="M64 8 H184 L248 72 V192 A56 56 0 0 1 192 248 H64 A56 56 0 0 1 8 192 V64 A56 56 0 0 1 64 8 Z" fill="url(#{uid})"/>',
         f'<path d="M184 8 V60 A12 12 0 0 0 196 72 H248 Z" fill="{ORANGE}"/>']
    size = 168 if not simple else 196
    _, w = npath(size, 0, 0)
    d, _ = npath(size, (112 if not simple else 108) - w / 2, 172 if not simple else 172)
    b.append(f'<path d="{d}" fill="#ffffff"/>')
    # magnifier, bottom-right, with navy halo so it reads on top of the N
    cx, cy, r = (162, 162, 40) if not simple else (168, 168, 38)
    sw = 16 if not simple else 20
    hx = 226 if not simple else 230
    b.append(f'<line x1="{cx+r*0.7:.1f}" y1="{cy+r*0.7:.1f}" x2="{hx}" y2="{hx}" stroke="{NAVY}" stroke-width="{sw+22}" stroke-linecap="round"/>')
    b.append(f'<circle cx="{cx}" cy="{cy}" r="{r+sw/2+9}" fill="{NAVY}"/>')
    b.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="#BFE7E1" fill-opacity="0.35" stroke="#ffffff" stroke-width="{sw}"/>')
    b.append(f'<line x1="{cx+r*0.72+sw*0.35:.1f}" y1="{cy+r*0.72+sw*0.35:.1f}" x2="{hx}" y2="{hx}" stroke="{ORANGE}" stroke-width="{sw+4}" stroke-linecap="round"/>')
    if not simple:
        b.append(f'<path d="M{cx-r*0.55:.1f} {cy-r*0.15:.1f} A{r*0.58:.1f} {r*0.58:.1f} 0 0 1 {cx-r*0.1:.1f} {cy-r*0.58:.1f}" fill="none" stroke="#ffffff" stroke-width="7" stroke-linecap="round" stroke-opacity="0.9"/>')
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">{"".join(b)}</svg>'
def png(s, n): return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=s.encode(), output_width=n, output_height=n))).convert('RGBA')
if __name__ == '__main__':   # 9 Nov 2026: importable (store/make_store_assets.py reuses mark() and png())
    sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
    imgs = [png(mark(simple=(n <= 32), uid=f'g{n}'), n) for n in sizes]
    imgs[-1].save(os.path.join(OUT, 'FileWize.ico'), format='ICO', sizes=[(n, n) for n in sizes], append_images=imgs[:-1])
    imgs[-1].save(os.path.join(OUT, 'FileWize-256.png'))
    png(mark(simple=False, uid='h'), 128).save(os.path.join(OUT, 'FileWize-128.png'))
    # preview sheet
    sheet = Image.new('RGBA', (sum(sizes) + 12 * len(sizes) + 12, 280), '#F3F5F8'); x = 12
    for n, im in zip(sizes, imgs): sheet.paste(im, (x, 12), im); x += n + 12
    dark = sheet.copy(); dark.paste('#1F1F1F', (0, 0, dark.width, dark.height)); x = 12
    for n, im in zip(sizes, imgs): dark.paste(im, (x, 12), im); x += n + 12
    out = Image.new('RGBA', (sheet.width, 560)); out.paste(sheet, (0, 0)); out.paste(dark, (0, 280)); out.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'icon-preview.png'))
    print('ok')
