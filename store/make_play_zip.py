"""Bygger underlaget för Google Play: ~/Downloads/feelfine-out-play-<version>.zip.
Kör från projektroten: python3 store/make_play_zip.py
Innehåll: AAB, butikstexter (15 språk), ikon och funktionsgrafik. Inga nycklar."""
import csv, os, re, shutil, sys, zipfile
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, 'store')
from listing import L, TITLE

ver = re.search(r'^version:\s*(\S+)', open('pubspec.yaml').read(), re.M).group(1)
name, code = ver.split('+')
aab = f'feelfine-out-{name}-{code}.aab'
assert os.path.exists(aab), f'{aab} saknas – bygg och kopiera AAB:n först'

B = 'store/play/feelfine-out-play'
shutil.rmtree('store/play', ignore_errors=True)
os.makedirs(f'{B}/grafik')

# Grafik
ic = Image.open('assets/icon/once-icon-1024.png').convert('RGBA')
ic.resize((512, 512), Image.LANCZOS).save(f'{B}/grafik/icon-512.png')
bold = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', 62)
reg = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf', 32)
def feature(sub, fn):
    g = Image.new('RGB', (1024, 500), (0xF3, 0xE5, 0xF5))
    sm = ic.resize((300, 300), Image.LANCZOS); g.paste(sm, (60, 100), sm)
    d = ImageDraw.Draw(g); x = 400
    for part, col in (('FEEL', (0x4A, 0x14, 0x8C)), ('/', (0xFF, 0x70, 0x43)), ('FINE OUT', (0x4A, 0x14, 0x8C))):
        d.text((x, 180), part, font=bold, fill=col); x += d.textlength(part, font=bold)
    d.text((400, 275), sub, font=reg, fill=(0x33, 0x33, 0x33))
    g.save(f'{B}/grafik/{fn}')
feature('Check in when you are out.', 'feature-graphic-1024x500.png')
feature('Checka in när du är ute.', 'feature-graphic-1024x500-sv.png')

# Texter
order = ['en-GB'] + [k for k in L if k != 'en-GB']
for k, (s, f) in L.items():
    assert len(s) <= 80 and len(f) <= 4000, k
out = [f"BUTIKSTEXTER FÖR FEEL/FINE OUT (Google Play)\n\nTitel, samma på alla språk: {TITLE}\nStandardspråk: English (United Kingdom) – en-GB\n"]
for k in order:
    s, f = L[k]
    out.append(f"\n{'='*50}\n{k}\n{'='*50}\n\nKORT BESKRIVNING ({len(s)}/80):\n{s}\n\nLÅNG BESKRIVNING ({len(f)}/4000):\n{f}\n")
open('store/butikstexter.txt', 'w').write(''.join(out))
shutil.copy('store/butikstexter.txt', B)
for k in order:
    s, f = L[k]; p = f'{B}/listings/{k}'; os.makedirs(p)
    open(f'{p}/title.txt', 'w').write(TITLE)
    open(f'{p}/short_description.txt', 'w').write(s)
    open(f'{p}/full_description.txt', 'w').write(f)
with open(f'{B}/store-listing.csv', 'w', newline='', encoding='utf-8') as fh:
    w = csv.writer(fh); w.writerow(['language', 'title', 'short_description', 'full_description'])
    for k in order: s, f = L[k]; w.writerow([k, TITLE, s, f])

shutil.copy(aab, B)
open(f'{B}/LÄS MIG.txt', 'w').write(f'''FEEL/FINE OUT – underlag för Google Play (version {name}, versionskod {code})

{aab}      Laddas upp i testkanalen i Play Console.
                              Signerad med uppladdningsnyckeln (samma som FEEL/FINE).
butikstexter.txt              Alla 15 språk i en fil, att läsa eller klistra in från.
store-listing.csv             En rad per språk: language, title, short_description,
                              full_description. OBS: kolumnerna är inte kontrollerade mot
                              Play Consoles mall. Säger Play nej, exportera mallen därifrån.
listings/<språk>/             title.txt, short_description.txt, full_description.txt
grafik/icon-512.png           Appikon 512 × 512.
grafik/feature-graphic-1024x500.png      Funktionsgrafik på engelska (standard).
grafik/feature-graphic-1024x500-sv.png   Svensk version.

Standardspråk i Play: English (United Kingdom), en-GB.
Integritetspolicy: https://feelfine-out.web.app/privacy-sv.html (engelska: privacy.html)
Skärmbilder (minst två) behöver tas på telefonen.
''')

z = os.path.expanduser(f'~/Downloads/feelfine-out-play-{name}-{code}.zip')
with zipfile.ZipFile(z, 'w', zipfile.ZIP_DEFLATED) as zf:
    for root, _, files in os.walk(B):
        for fn in files:
            full = os.path.join(root, fn)
            zf.write(full, os.path.relpath(full, 'store/play'))
print(z, os.path.getsize(z))
