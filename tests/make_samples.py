"""Builds a sandbox of SAMPLE files for FileWize v2 tests (never real user files).
Usage: python make_samples.py <out_dir> [--bulk N]
Creates Documents/, Desktop/, Downloads/ with related topics, exact and near duplicates,
plus folders that must be skipped (AppData-like, node_modules, hidden)."""
import os, sys, shutil, subprocess, random, email.message, datetime, zipfile
from docx import Document
from openpyxl import Workbook
from pptx import Presentation
from pptx.util import Inches

out = os.path.abspath(sys.argv[1]); bulk = int(sys.argv[sys.argv.index('--bulk') + 1]) if '--bulk' in sys.argv else 0
D, K, L = (os.path.join(out, n) for n in ('Documents', 'Desktop', 'Downloads'))
for p in (D, K, L): os.makedirs(p, exist_ok=True)

def w(path, text, enc='utf-8'):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding=enc, newline='\r\n') as f: f.write(text)

def docx(path, title, paras):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    d = Document(); d.add_heading(title, 1)
    for p in paras: d.add_paragraph(p)
    d.save(path)

SOLVENCY = ["Dear Mr Botha,",
  "Following our review of the quarterly returns, we write to confirm that the insurer's solvency capital requirement cover ratio fell to 1.18 at the end of June, below the board's internal target of 1.35.",
  "The Prudential Authority expects a recovery plan within thirty days. We recommend reducing the equity exposure in the shareholder fund and arranging an additional quota-share reinsurance treaty.",
  "Please let us know when the audit committee can meet to discuss the capital position.",
  "Yours sincerely,", "Marlene van Wyk, Actuarial Services"]
PRICING_MEETING = ["Meeting notes - 12 September", "Present: Alex, Sam, Jo",
  "We discussed how to charge students for FileWize. Sam thinks R99 once-off is enough for a student, while Jo prefers a yearly licence with a discount for university email addresses.",
  "Agreed: a free version for everyone, and a paid version at R199 locally. Students get 50% off with proof of registration.",
  "Action: Alex to check whether the Microsoft Store supports discount codes."]
RECIPE = ["Grandma's bobotie", "Soak two slices of bread in milk. Fry onions with curry powder, turmeric and a little sugar.",
  "Add 500 g minced beef, chutney, raisins and the squeezed bread. Spoon into a dish, pour over beaten egg and milk, add bay leaves and bake at 180 degrees for 45 minutes.",
  "Serve with yellow rice and sambals."]
TRIP = ["Kruger trip plan", "Day 1: drive from Pretoria to Malelane gate, check in at Berg-en-Dal rest camp.",
  "Day 2: early game drive towards Afsaal; look for lions and wild dogs. Day 3: Lower Sabie and the Sunset Dam hide.",
  "Pack binoculars, sunscreen, malaria tablets and the park permit."]
CAR = ["Vehicle service record", "Toyota Hilux 2.8 GD-6, 120 000 km service done on 3 August.",
  "Replaced oil filter, fuel filter, front brake pads and the air-con cabin filter. Next service due at 130 000 km."]
TAX = ["SARS eFiling notes for the 2026 tax year", "Remember to claim the retirement annuity contributions and the medical aid tax credit.",
  "The IRP5 from Example Co arrived in March. Travel logbook kept for business kilometres.", "Filing deadline for non-provisional taxpayers is in October."]

# ---- Documents ----
docx(os.path.join(D, 'Work', 'Letter to Botha.docx'), 'Capital position', SOLVENCY)
w(os.path.join(D, 'Work', 'Pricing meeting.txt'), '\n'.join(PRICING_MEETING) + '\n')
# near-duplicate notes (the merge test pair): richer and thinner versions of the same meeting
rich = PRICING_MEETING + ["Follow-up: Sam will test the installer on his laptop this weekend.",
  "Open question: should the paid version include search by meaning, or only bigger limits?"]
w(os.path.join(D, 'Notes', 'Student pricing - full notes.md'), '# Student pricing\n\n' + '\n\n'.join(rich) + '\n')
thin = PRICING_MEETING[:4] + ["Extra from Jo: offer a group price for school computer labs, 10 licences for R1 500."]
w(os.path.join(D, 'Notes', 'student pricing (old).md'), '# Student pricing\n\n' + '\n\n'.join(thin) + '\n')
w(os.path.join(D, 'Recipes', 'Bobotie.txt'), '\n'.join(RECIPE) + '\n')
w(os.path.join(D, 'Travel', 'Kruger 2026.md'), '# ' + TRIP[0] + '\n\n' + '\n\n'.join(TRIP[1:]) + '\n')
docx(os.path.join(D, 'Car', 'Hilux service.docx'), CAR[0], CAR[1:])
docx(os.path.join(D, 'Car', 'Hilux service - copy for insurance.docx'), CAR[0], CAR[1:] + ['Copy sent to the insurer with the claim number added by hand.'])   # Word near-duplicate: no merge offered
w(os.path.join(D, 'Tax', 'eFiling reminders.rtf'), r'{\rtf1\ansi\deff0{\fonttbl{\f0 Calibri;}}\f0\fs22 ' + r'\par '.join(TAX) + '}', 'ascii')
# spreadsheet: budget
wb = Workbook(); ws = wb.active; ws.title = 'Budget'
for r in [('Item', 'Amount'), ('Bond repayment', 14500), ('Medical aid', 6200), ('Groceries', 7800), ('School fees for Sam', 3900), ('Petrol', 4100)]: ws.append(r)
wb.save(os.path.join(D, 'Household budget 2026.xlsx'))
w(os.path.join(D, 'Bank export March.csv'), 'Date,Description,Amount\n2026-03-01,Woolworths groceries,-845.20\n2026-03-03,Engen petrol,-950.00\n2026-03-25,Salary Example Co,32500.00\n')
# presentation
pr = Presentation()
for title, body in [('FileWize launch', 'A private file finder that runs on your own laptop.'), ('Pricing', 'Free version and a paid version at R199 once-off, $19 overseas.'), ('Next steps', 'Microsoft Store listing and our own online shop.')]:
    s = pr.slides.add_slide(pr.slide_layouts[1]); s.shapes.title.text = title; s.placeholders[1].text = body
pr.save(os.path.join(D, 'Work', 'FileWize launch.pptx'))
# saved email
m = email.message.EmailMessage(); m['From'] = 'jo@example.co.za'; m['To'] = 'alex@example.co.za'; m['Subject'] = 'Quote for roof repairs'
m['Date'] = 'Tue, 14 Jul 2026 10:12:00 +0200'
m.set_content('Hi Alex,\n\nThe contractor quoted R18 400 to replace the cracked roof tiles and waterproof the flashing around the chimney before the rainy season.\n\nRegards, Jo')
with open(os.path.join(D, 'Mail', 'Quote for roof repairs.eml'), 'wb') if os.makedirs(os.path.join(D, 'Mail'), exist_ok=True) is None else None as f: f.write(bytes(m))
# Afrikaans note
w(os.path.join(D, 'Notes', 'Boodskaplys.txt'), 'Koop melk, brood en eiers. Bel die loodgieter oor die geiser wat lek.\n')

# ---- PDF + legacy .doc through LibreOffice ----
tmp = os.path.join(out, '_conv'); os.makedirs(tmp, exist_ok=True)
docx(os.path.join(tmp, 'Insurance policy summary.docx'), 'Household insurance policy summary', [
  'Policy number HH-55821. Building cover R2.4 million, contents cover R650 000.',
  'Excess for storm damage is R2 500. Geyser bursts are covered once per year. Roof leaks caused by wear and tear are excluded.'])
docx(os.path.join(tmp, 'Old minutes 2009.docx'), 'Body corporate minutes, 2009', [
  'The trustees agreed to repaint the complex and to fix the leaking gutters before winter.',
  'The levy will increase by 8 percent from March.'])
subprocess.run(['soffice', '--headless', '--convert-to', 'pdf', '--outdir', tmp, os.path.join(tmp, 'Insurance policy summary.docx')], check=True, capture_output=True)
subprocess.run(['soffice', '--headless', '--convert-to', 'doc', '--outdir', tmp, os.path.join(tmp, 'Old minutes 2009.docx')], check=True, capture_output=True)
shutil.copy(os.path.join(tmp, 'Insurance policy summary.pdf'), os.path.join(D, 'Insurance policy summary.pdf'))
shutil.copy(os.path.join(tmp, 'Old minutes 2009.doc'), os.path.join(D, 'Old minutes 2009.doc'))
shutil.rmtree(tmp)

# ---- Desktop: exact duplicates and a picture ----
shutil.copy(os.path.join(D, 'Insurance policy summary.pdf'), os.path.join(K, 'Insurance policy summary (1).pdf'))
shutil.copy(os.path.join(D, 'Recipes', 'Bobotie.txt'), os.path.join(K, 'bobotie copy.txt'))
from PIL import Image, ImageDraw
im = Image.new('RGB', (640, 400), (238, 242, 246)); dr = ImageDraw.Draw(im)
dr.rectangle((0, 0, 640, 48), fill=(18, 58, 90)); dr.text((16, 16), 'Kruger booking confirmation', fill=(255, 255, 255))
for i, t in enumerate(['Berg-en-Dal rest camp', '3 nights, 2 adults', 'Reference SANP-20931', 'Paid R7 450']):
    dr.rounded_rectangle((24, 72 + i * 72, 616, 128 + i * 72), 10, fill=(255, 255, 255), outline=(213, 221, 230)); dr.text((40, 92 + i * 72), t, fill=(31, 45, 58))
p0 = os.path.join(K, 'Screenshot 2026-10-01.png'); im.save(p0)
shutil.copy(p0, os.path.join(L, 'Screenshot 2026-10-01 (2).png'))
w(os.path.join(K, 'To do.txt'), 'Renew car licence disc. Book the Hilux in for its 130 000 km service. Pay the body corporate levy.\n')

# ---- Downloads ----
shutil.copy(os.path.join(D, 'Work', 'Letter to Botha.docx'), os.path.join(L, 'Letter to Botha.docx'))
docx(os.path.join(L, 'Capital ratio memo.docx'), 'Memo', [
  'The board noted that our regulatory capital buffer is now thinner than planned and asked actuarial to propose ways to restore it, including more reinsurance.'])

# ---- things that must be skipped ----
w(os.path.join(D, 'node_modules', 'pkg', 'readme.txt'), 'solvency should never be found here\n')
w(os.path.join(K, 'AppData', 'Local', 'cache.txt'), 'solvency cache, never index\n')
w(os.path.join(D, '~$tter to Botha.docx'), 'lock file\n')

# ---- optional bulk set for speed measurement ----
if bulk:
    # neutral filler (no words from the test topics, so it does not disturb the search checks)
    rnd = random.Random(7)
    words = ('agenda item status update printer toner stapler folder pencil eraser ruler envelope stamp invoice number '
             'shelf inventory stock count colour paint brush garden hose lawn mower hedge trimmer compost seedling tomato pumpkin '
             'library book chapter author novel poem verse notebook draft version committee minutes quorum chairperson '
             'keyboard mouse monitor cable charger battery spreadsheet column row total subtotal margin font heading').split()
    for i in range(bulk):
        n = rnd.randint(150, 900); body = ' '.join(rnd.choice(words) for _ in range(n))
        sub = os.path.join(D, 'Bulk', f'set{i // 100:02d}')
        if i % 3 == 0: docx(os.path.join(sub, f'report {i:04d}.docx'), f'Report {i}', [body[j:j + 600] for j in range(0, len(body), 600)])
        else: w(os.path.join(sub, f'note {i:04d}.txt'), body + '\n')

# make dates differ so date filters have something to do
old = datetime.datetime(2009, 5, 4).timestamp(); os.utime(os.path.join(D, 'Old minutes 2009.doc'), (old, old))
y = (datetime.datetime.now() - datetime.timedelta(days=200)).timestamp(); os.utime(os.path.join(D, 'Notes', 'student pricing (old).md'), (y, y))
print('samples in', out)
