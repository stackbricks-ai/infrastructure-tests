"""Makes the office files for the test: Word, Excel, PowerPoint, PDF, a scanned PDF and an old Word file. All content is invented."""
import pathlib, subprocess, random
import docx, openpyxl
from pptx import Presentation
from PIL import Image, ImageFilter
OUT = pathlib.Path("company/files"); T = pathlib.Path("/tmp/mk"); T.mkdir(exist_ok=True)
def pdf(src, out): subprocess.run(["soffice", "--headless", "--convert-to", "pdf", "--outdir", str(T), str(src)], check=True, capture_output=True); (T / (src.stem + ".pdf")).replace(out)
# Word: a table, a header and Romanian letters
d = docx.Document(); d.sections[0].header.paragraphs[0].text = "Ventidemo, service"; d.add_heading("Raport de service, clădirea Teiul", 1)
d.add_paragraph("Vizita din 14 octombrie 2026. Tehnicianul a înlocuit șase filtre și a curățat gurile de aer. Următoarea vizită este pe 21 aprilie 2027.")
t = d.add_table(rows=1, cols=3); t.rows[0].cells[0].text, t.rows[0].cells[1].text, t.rows[0].cells[2].text = "Unitate", "Defect", "Piesă"
for r in [("U-31", "zgomot la pornire", "rulment"), ("U-32", "fără defect", "niciuna"), ("U-33", "senzor decalat cu 90 ppm", "senzor HX-9"), ("U-34", "ventilator blocat", "motor M-7")]:
    c = t.add_row().cells; c[0].text, c[1].text, c[2].text = r
d.add_paragraph("Document inventat pentru un test. Ventidemo nu există."); d.save(OUT / "raport-service.docx")
# Excel: two sheets, 60 articles
w = openpyxl.Workbook(); s = w.active; s.title = "Filtre"; random.seed(5)
s.append(["Articol", "Denumire", "Preț lei", "Stoc"]); [s.append([f"VF-{100+i}", f"Filtru tip {i}", 40 + 3 * i, random.randint(0, 90)]) for i in range(30)]
s = w.create_sheet("Motoare"); s.append(["Articol", "Denumire", "Preț lei", "Stoc"]); [s.append([f"VM-{200+i}", f"Motor tip {i}", 317 + 11 * i, random.randint(0, 40)]) for i in range(30)]
w.save(OUT / "lista-preturi.xlsx")
# PowerPoint
p = Presentation()
for title, body in [("Plan de instruire 2027", "Patru sesiuni pe an"), ("Sesiunea a doua", "Are loc pe 18 mai 2027, la Brașov. Trainer: Sorin Matei."), ("Buget", "Costul unei sesiuni este de 2.350 de lei.")]:
    sl = p.slides.add_slide(p.slide_layouts[1]); sl.shapes.title.text = title; sl.placeholders[1].text = body + "\nDocument inventat pentru un test."
p.core_properties.author = p.core_properties.last_modified_by = "Ventidemo"; p.save(OUT / "instruire.pptx")
# A six-page PDF with real text
d = docx.Document(); d.add_heading("Installation manual, controller CT-9", 1)
F = {1: "Read this manual before you open the case.", 2: "Mount the controller at least 1.4 metres above the floor.", 3: "The supply voltage is 24 V, with a tolerance of 10%.", 4: "Tighten the terminals to 0.6 newton metres.", 5: "Error E47 means that the outdoor sensor is missing. Hold the green button for 9 seconds to continue without it.", 6: "Keep this manual near the device."}
for n, x in F.items():
    d.add_heading(f"Chapter {n}", 2); d.add_paragraph(x)
    for k in range(5): d.add_paragraph("General advice: work without power, wear gloves, keep the cables tidy and write the date of the work on the label. " * 3)
    if n < 6: d.add_page_break()
d.add_paragraph("Invented document for a test. Ventidemo does not exist."); d.save(T / "manual.docx"); pdf(T / "manual.docx", OUT / "manual-ct9.pdf")
# A scan: the same kind of page, but only as a picture
d = docx.Document(); d.add_heading("Proces-verbal de recepție", 1); d.add_paragraph("Recepția s-a făcut pe 3 noiembrie 2026. Garanția de bună execuție este de 12.600 de lei. Document inventat pentru un test."); d.save(T / "scan.docx"); pdf(T / "scan.docx", T / "scan-text.pdf")
subprocess.run(["pdftoppm", "-r", "110", "-gray", "-png", str(T / "scan-text.pdf"), str(T / "scan")], check=True)
pages = [Image.open(x).convert("L").rotate(0.6, fillcolor=250).filter(ImageFilter.GaussianBlur(0.4)) for x in sorted(T.glob("scan-*.png"))]; pages[0].save(OUT / "proces-verbal-scanat.pdf", save_all=True, append_images=pages[1:])
# A Word file in the old format
d = docx.Document(); d.add_paragraph("Contract vechi. Termenul de plată este de 45 de zile. Document inventat pentru un test."); d.save(T / "contract-vechi.docx")
subprocess.run(["soffice", "--headless", "--convert-to", "doc", "--outdir", str(OUT.resolve()), str(T / "contract-vechi.docx")], check=True, capture_output=True)
