"""Erzeugt Konsolenbefehle_MM_BM_PM.pdf (Kurzreferenz der Text-Schnittstellen von MM, BM und PM).

Aufruf: python Konsolenbefehle_erzeugen.py  -> PDF im selben Ordner wie dieses Skript.
Benoetigt reportlab und die DejaVu-Schriften (Windows: Ordner FONT_DIRS unten anpassen).
Inhalt bei Firmware-Aenderungen hier pflegen (Quelle: host_comm.h / eis_sequencer.h (MM),
uart_comm.h / i2c_comm.h / bm_config.h (BM), uart_comm.c (PM)).
"""
import os
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib import colors
from reportlab.lib.styles import ParagraphStyle
from reportlab.platypus import (SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, KeepTogether)
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont

STAND = '03.12.2026'
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'Konsolenbefehle_MM_BM_PM.pdf')
FONT_DIRS = ['/usr/share/fonts/truetype/dejavu', os.path.expanduser('~/AppData/Local/Microsoft/Windows/Fonts'),
             'C:/Windows/Fonts', HERE]

# ------------------------------------------------------------------ Schriften und Farben
def font_path(name):
    for d in FONT_DIRS:
        p = os.path.join(d, name)
        if os.path.isfile(p):
            return p
    raise FileNotFoundError(name)

for face, file in (('Sans', 'DejaVuSans.ttf'), ('Sans-B', 'DejaVuSans-Bold.ttf'),
                   ('Sans-I', 'DejaVuSans-Oblique.ttf'), ('Mono', 'DejaVuSansMono.ttf')):
    pdfmetrics.registerFont(TTFont(face, font_path(file)))
pdfmetrics.registerFontFamily('Sans', normal='Sans', bold='Sans-B', italic='Sans-I', boldItalic='Sans-B')

BLUE = colors.HexColor('#1F4E79')
ORANGE = colors.HexColor('#C55A11')
BG_INFO = colors.HexColor('#F7F9FC')
BG_WARN = colors.HexColor('#FFF4E5')
BG_HEAD = colors.HexColor('#F2F2F2')
BG_SECTION = colors.HexColor('#DCE6F1')
GRID = colors.HexColor('#B7B7B7')
GREY = colors.HexColor('#676767')

FS = 8.3                                   # Grundschrift [pt]
S = ParagraphStyle('s', fontName='Sans', fontSize=FS, leading=FS * 1.3)
S_BOLD = ParagraphStyle('sb', parent=S, fontName='Sans-B')
S_TITLE = ParagraphStyle('t', fontName='Sans-B', fontSize=20, leading=24, textColor=BLUE)
S_SUB = ParagraphStyle('st', parent=S, fontSize=9, leading=12, textColor=GREY)
S_H1 = ParagraphStyle('h1', fontName='Sans-B', fontSize=14, leading=18, textColor=BLUE, spaceBefore=8,
                      spaceAfter=4, keepWithNext=1)
S_H2 = ParagraphStyle('h2', fontName='Sans-B', fontSize=10, leading=13, textColor=BLUE, spaceBefore=8,
                      spaceAfter=3, keepWithNext=1)
S_NOTE = ParagraphStyle('n', parent=S, fontSize=7.8, leading=10, textColor=colors.black)

PAGE_W = A4[0] - 30 * mm                   # nutzbare Breite


def c(txt):
    """Code-Schrift"""
    return f'<font face="Mono">{txt}</font>'


def P(txt, st=S):
    return Paragraph(txt, st)


# ------------------------------------------------------------------ Bausteine
def box(lines, kind='info', title=None):
    bg, edge = (BG_INFO, BLUE) if kind == 'info' else (BG_WARN, ORANGE)
    rows = []
    if title:
        rows.append([P(f'<b>{title}</b>', ParagraphStyle('bt', parent=S_BOLD, textColor=colors.black,
                                                          fontSize=FS + 0.4))])
    rows += [[P(l)] for l in lines]
    t = Table(rows, colWidths=[PAGE_W])
    t.setStyle(TableStyle([('BACKGROUND', (0, 0), (-1, -1), bg), ('BOX', (0, 0), (-1, -1), 1.0, edge),
                           ('LINEBEFORE', (0, 0), (0, -1), 3, edge),
                           ('TOPPADDING', (0, 0), (-1, -1), 1.5), ('BOTTOMPADDING', (0, 0), (-1, -1), 1.5),
                           ('TOPPADDING', (0, 0), (-1, 0), 4), ('BOTTOMPADDING', (0, -1), (-1, -1), 4),
                           ('LEFTPADDING', (0, 0), (-1, -1), 6)]))
    return t


def cmd_table(rows, widths=(0.38, 0.62), head=('Befehl', 'Wirkung')):
    """rows: ('#', Abschnitt) oder (Befehl, Wirkung); Befehl wird in Code-Schrift gesetzt"""
    data = [[P(f'<b>{h}</b>') for h in head]]
    style = [('BACKGROUND', (0, 0), (-1, 0), BG_HEAD), ('LINEBELOW', (0, 0), (-1, -1), 0.4, GRID),
             ('VALIGN', (0, 0), (-1, -1), 'TOP'), ('TOPPADDING', (0, 0), (-1, -1), 2.5),
             ('BOTTOMPADDING', (0, 0), (-1, -1), 3)]
    for r in rows:
        if r[0] == '#':
            data.append([P(f'<b>{r[1]}</b>'), ''])
            i = len(data) - 1
            style += [('SPAN', (0, i), (-1, i)), ('BACKGROUND', (0, i), (-1, i), BG_SECTION)]
        else:
            data.append([P(c(r[0]).replace('\n', '<br/>')), P(r[1])])
    t = Table(data, colWidths=[w * PAGE_W for w in widths], repeatRows=1)
    t.setStyle(TableStyle(style))
    return t


def plain_table(head, rows, widths):
    data = [[P(f'<b>{h}</b>') for h in head]] + [[P(x) for x in r] for r in rows]
    t = Table(data, colWidths=[w * PAGE_W for w in widths], repeatRows=1)
    t.setStyle(TableStyle([('BACKGROUND', (0, 0), (-1, 0), BG_HEAD), ('LINEBELOW', (0, 0), (-1, -1), 0.4, GRID),
                           ('VALIGN', (0, 0), (-1, -1), 'TOP'), ('TOPPADDING', (0, 0), (-1, -1), 2.5),
                           ('BOTTOMPADDING', (0, 0), (-1, -1), 3)]))
    return t


def addr_box(board, std, own, cfg, prefix):
    return box([
        f'Nach dem Flashen antwortet das {board} auf der Standardadresse {c(std)} = „keine Adresse vergeben“. '
        f'Auf dieser Adresse nutzt das MM das Board nicht (Meldung {c("WARN;NOADDR")}, {c(cfg)} lehnt sie ab).',
        f'<b>So geht’s:</b> in dieser Konsole {c("addr " + own)} eingeben (wird im Flash gespeichert, sofort aktiv), '
        f'dann die Adresse beim MM in die Boardliste eintragen (GUI „Liste übernehmen“ bzw. {c(cfg)}) und mit '
        f'{c("SAVE")} / „Im MM speichern“ sichern.',
        f'<b>Empfohlen:</b> {c(prefix + "X")} mit X = Nummer der Zelle – {board} von Zelle 1 = {c(prefix + "1")}, '
        f'Zelle 2 = {c(prefix + "2")}, … So ist an der Adresse die Zelle erkennbar (BM {c("0x1k")} und PM '
        f'{c("0x2k")} gehören zu Zelle k).',
        '<b>Wichtig:</b> Jede Adresse darf am I²C-Bus nur einmal vorkommen – kein zweites BM oder PM mit derselben '
        'Adresse, sonst stören sich die Boards gegenseitig.'],
        kind='warn', title='Nach dem Flashen zuerst eine eigene I²C-Adresse vergeben!')


story = []
add = story.append

# ================================================================== Titel
add(P('Konsolenbefehle MM · BM · PM', S_TITLE))
add(P(f'Batteriespeicher-Testsystem (Masterarbeit) – Kurzreferenz der Text-Schnittstellen aller Boards. '
      f'Stand: Firmware vom {STAND} (MM 1.3).', S_SUB))

# ================================================================== MM
add(P('MM – Mastermodul (Host-Protokoll)', S_H1))
add(box([
    '<b>Anschluss:</b> virtueller COM-Port des ST-LINK (Nucleo-F303RE), 115200 Baud, 8N1 – dieselbe Schnittstelle '
    'nutzt die MATLAB-GUI.',
    f'<b>Eingabe:</b> Felder mit {c(";")} trennen, Zeilenende CR, LF oder CR/LF, Groß-/Kleinschreibung egal, '
    f'Rücktaste löscht. Zahlen dezimal, Adressen auch hex ({c("0x11")}).',
    f'<b>Nummern:</b> Board k = k-te Adresse der Boardliste (ab 1); {c("0")} = alle Boards (bei PM-/BM-Befehlen).',
    f'<b>Antwort:</b> Datenzeilen, dann genau eine Abschlusszeile {c("OK;&lt;Befehl&gt;")} oder '
    f'{c("ERR;&lt;Befehl&gt;;&lt;Grund&gt;")}. Nach einem Reset meldet sich das MM mit {c("MM;READY;&lt;Version&gt;")}.']))
add(Spacer(1, 4))
add(cmd_table([
    ('#', 'Verbindung und Boardliste'),
    ('HELLO', f'Verbindungstest, Antwort {c("OK;HELLO;MM;&lt;Firmware-Version&gt;")} (aktuell 1.3)'),
    ('SCAN', f'alle I²C-Adressen, die antworten ({c("SCAN;0x11;0x21;…")})'),
    ('CFG?', f'eingestellte BM-/PM-Adressen und Temperaturquellen ({c("CFG;BM;…")}, {c("CFG;PM;…")}, '
             f'{c("CFG;SRC;…")})'),
    ('CFGBM;0x11;0x12', f'BM-Liste setzen (1–8 Adressen, Reihenfolge = Zelle 1, 2, …). {c("0x10")} / {c("0x20")} = '
                        f'Standardadresse „nicht vergeben“ → {c("ERR;CFGBM;UNASSIGNED")}'),
    ('CFGPM;0x21;0x22', 'PM-Liste setzen (0–8 Adressen); setzt die Temperaturquellen auf PT1000 zurück'),
    ('PMSRC;1;0\nPMSRC;1;1', f'PM 1 regelt nach eigenem PT1000 (0) bzw. nach dem Tab-Sensor derselben Zelle '
                             f'(1 = BM 1). Tab einer anderen Zelle ist gesperrt → {c("ERR;PMSRC;FOREIGN")}'),
    ('SAVE', 'Boardliste und Temperaturquellen dauerhaft im Flash speichern'),
    ('#', 'Status'),
    ('STAT', f'eine Zeile pro Board (online, Status, Fehler, Spannung, DC-Strom, Temperaturen …) und eine MM-Zeile, '
             f'dann {c("OK;STAT")} – Felder siehe unten'),
    ('#', 'Temperaturregelung (PM)'),
    ('PMSET;1;2500', 'PM 1: Sollwert 25,00 °C (Wert in 0,01 °C, 0–5000 = 0–50 °C)'),
    ('PMSTART;1 / PMSTOP;1', 'PM 1: Regelung starten / stoppen'),
    ('PMCLR;0', 'Fehler aller PMs löschen'),
    ('PMRECAL;1', 'PM 1: Temperatur-Messkette neu kalibrieren'),
    ('PMILIM;1;2500', 'PM 1: Stromgrenze 2,5 A (500–3000 mA, nur bei gestoppter Regelung)'),
    ('PMGAIN;1;2000;100;0', 'PM 1: PID-Verstärkungen ×1000, hier K<sub>p</sub> = 2,0, K<sub>i</sub> = 0,1, '
                            'K<sub>d</sub> = 0'),
    ('#', 'Batteriemodule (BM) – nicht während einer EIS-Messung'),
    ('BMCLR;0', 'Fehler aller BMs zurücksetzen'),
    ('BMRECAL;1', 'BM 1: Tab-Temperaturmessung neu kalibrieren'),
    ('BMIZERO;1', 'BM 1: Stromnullpunkt neu bestimmen (nur RAM; es darf kein Strom fließen)'),
    ('BMIMAX;1;1500', 'BM 1: Überstromgrenze an der Rail 1,5 A (100–2500 mA, Standard 2500; Betrag des DC-Stroms, '
                      'Laden und Entladen; auch während einer Messung erlaubt, das MM hält den Wert nach einem '
                      'BM-Reset)'),
    ('#', 'EIS-Messung'),
    ('EIS;C1;2;51;5;0;1;1', 'EIS an Zelle 1 (Index 2–51, 500 mA, Sinus, 1 Mittelung, 50 ms)'),
    ('EIS;C1;0;51;5;0;1;1;0x3;0;1', 'wie oben (Index 0–51), mit Vorlauf-Sweep direkt davor'),
    ('EIS;S;2;51;5;0;3;1;0x3', 'Stackmessung, an der Rail: Zelle 1 + 2 (Bitmaske 0x3), 3 Mittelungen'),
    ('EIS;ALL;… / EIS;ALLS;…', 'alle Zellen nacheinander / alle Zellen und danach der Stack'),
    ('EIS;C1;2;51;5;0;1;1;0x1;1', 'Testmodus Stackkonfiguration: Zelle 1 messen und dabei an der Rail lassen '
                                  '(z. B. Laden über die Rail)'),
    ('ABORT', 'laufende Messung abbrechen'),
    ('#', 'Rail-Ausgleich'),
    ('RAIL / RAIL;1 / RAIL;0', f'Rail-Ausgleich (Balancing) anzeigen / ein / aus: ohne EIS-Messung werden die Zellen '
                               f'parallel geschaltet ({c("CONNECT_Z")} = 1), wenn ihre Spannungen höchstens 50 mV '
                               f'auseinanderliegen. Antwort {c("OK;RAIL;&lt;Zustand&gt;;&lt;Maske&gt;")}'),
    ('RAIL;1;0x1', 'Balancing nur für Zelle 1 (Bitmaske, Bit 0 = BM 1): Zelle 1 bleibt an der Rail, alle anderen '
                   'werden getrennt, z. B. zum Laden einer einzelnen Zelle über die Rail'),
]))

add(P('Parameter des EIS-Befehls', S_H2))
add(P(c('EIS;&lt;Ziel&gt;;&lt;fStart&gt;;&lt;fStopp&gt;;&lt;Amplitude&gt;;&lt;Signalform&gt;;&lt;Mittelung&gt;'
        '[;&lt;Messdauer&gt;[;&lt;Stack-Zellen&gt;[;&lt;Zellmodus&gt;[;&lt;Vorlauf&gt;]]]]')))
add(Spacer(1, 3))
add(plain_table(('Feld', 'Werte'), [
    ('Ziel', f'{c("C1")}, {c("C2")}, … = Zelle k · {c("S")} = Stack · {c("ALL")} = alle Zellen · {c("ALLS")} = alle '
             f'Zellen + Stack'),
    ('fStart / fStopp', 'Frequenzindex 0–51 (0 = 7812,5 Hz … 51 = 1,09 Hz, Tabelle im Anhang), fStopp ≥ fStart'),
    ('Amplitude', '0–5 = 50, 100, 200, 300, 400, 500 mA (unter 200 mA misst der TLE9010 Re ca. 1,7 % zu hoch)'),
    ('Signalform', '0 = Sinus, 1 = Rechteck'),
    ('Mittelung', '1–9'),
    ('Messdauer (optional)', '0–7 = 25, 50, 100, 200, 400, 800, 1600, 3200 ms je Messung; ohne Angabe 1 = 50 ms'),
    ('Stack-Zellen (optional)', f'Bitmaske der Zellen an der Rail bei {c("S")} / {c("ALLS")}, Bit 0 = BM 1 (z. B. '
                                f'{c("0x5")} = BM 1 + 3); ohne Angabe alle; die übrigen BMs bekommen '
                                f'{c("CONNECT_Z")} = 0'),
    ('Zellmodus (optional)', f'für die Zellen von {c("C1…")} / {c("ALL")} / {c("ALLS")}: 0 = Zelle vom Stack getrennt '
                             f'(Standard); 1 = Testmodus Stackkonfiguration: eine Zelle aus den Stack-Zellen wird mit '
                             f'diesen an der Rail gemessen (MOSFETs wie bei {c("S")}; bei {c("Ck")} muss Zelle k dabei '
                             f'sein, sie darf auch allein sein; bei {c("ALL")} / {c("ALLS")} müssen alle Zellen '
                             f'Stack-Zellen sein)'),
    ('Vorlauf (optional)', f'0 = aus (Standard); 1 = direkt vor dem Sweep jedes Ziels (gleiche MOSFET-Stellung) ein '
                           f'Vorlauf-Sweep über alle Frequenzen (Index 0–51, Mittelung 2, 50 ms, Amplitude und '
                           f'Signalform wie die Messung, Dauer ca. 85 s). Er stellt den Arbeitspunkt der Zelle ein '
                           f'(DC-Anteil der Anregung); Ergebnisse als {c("PRERES")}-Zeilen. Um ein Feld davor '
                           f'auszulassen, den Standardwert angeben (z. B. Stack-Zellen {c("0x3")}, Zellmodus {c("0")})'),
], (0.22, 0.78)))

add(P('Zeilen von STAT', S_H2))
add(plain_table(('Zeile', 'Felder'), [
    (c('BM;k;…'), 'Adresse; online; Status; Fehler; U [mV]; I<sub>DC</sub> [mA, Mittel über 2 s]; T Tab [0,01 °C]; '
                  'Anzahl EIS-Chips; Fortschritt (Frequenzindex, 255 = keine Messung); CONNECT_Z; '
                  'Überstromgrenze [mA]'),
    (c('PM;k;…'), 'Adresse; online; Status; Fehler; T Soll; T Ist; T PT1000 [je 0,01 °C]; I [mA]; Duty [‰]; '
                  'I max [mA]; Quelle (0 = PT1000, k = Tab-Sensor)'),
    (c('MM;…'), 'EIS läuft; Zahl der I²C-Fehler; BM auf 0x10; PM auf 0x20 (1 = Board ohne vergebene Adresse); '
                'Rail-Ausgleich (1 = ein); Balancing-Maske (Bit 0 = BM 1)'),
], (0.14, 0.86)))
add(P(f'Die MM-Werte werden alle 500 ms von den Boards gelesen; das BM mittelt den Strom über 2 s, die EIS-Anregung '
      f'mittelt sich dabei heraus.', S_NOTE))

add(P('Meldungen, die das MM von sich aus sendet', S_H2))
add(cmd_table([
    ('EISBEGIN;C1;…', 'Messauftrag gestartet (mit allen Parametern; letztes Feld 1 = Zelle an der Rail gemessen)'),
    ('EISCELL;C1;bm;U;T', 'beteiligte Zelle: Spannung [mV], Tab-Temperatur [0,01 °C]'),
    ('PREPROG;C1;idx', 'Vorlauf-Sweep (Vorlauf = 1): aktueller Frequenzindex'),
    ('PRERES;C1;idx;f;Re;Im', 'Messpunkt des Vorlaufs (Format wie RES)'),
    ('PREEND;C1;OK', 'Vorlauf fertig, der eigentliche Sweep beginnt sofort'),
    ('PROG;C1;idx', 'Fortschritt: aktueller Frequenzindex'),
    ('RES;C1;idx;f;Re;Im', 'Messpunkt: f [0,01 Hz], Re und Im [µΩ]'),
    ('EISEND;C1;OK\nEISEND;C1;ERR;Grund…', f'Ziel fertig bzw. fehlgeschlagen. Gründe: {c("OFFLINE")} (BM antwortet '
                                           f'nicht), {c("UDIFF")} (Spannungsdifferenz an der Rail), {c("NOSTACK")}, '
                                           f'{c("CONNECTZ")}, {c("START")}, {c("SWEEP")}, {c("STALL")} (kein '
                                           f'Fortschritt), {c("READ")}, {c("ABORTED")}; ggf. mit {c("BMk")} / '
                                           f'{c("BM_ERRn")}. Ein Fehler im Vorlauf lässt das ganze Ziel scheitern'),
    ('EISDONE;ok;gesamt', 'Messauftrag beendet: erfolgreiche Ziele / alle Ziele'),
    ('WARN;UDIFF;mV', 'Rail-Ausgleich: Zellspannungen weichen um mehr als 50 mV ab, Zellen bleiben getrennt'),
    ('WARN;NOADDR;BM;0x10', f'ein BM / PM antwortet auf der Standardadresse 0x10 / 0x20 (z. B. frisch geflasht) – '
                            f'zuerst mit {c("addr")} in seiner Konsole eine eigene Adresse vergeben (BM 0x1X, '
                            f'PM 0x2X, jede nur einmal)'),
], head=('Zeile', 'Bedeutung')))
add(Spacer(1, 4))
add(P(f'Häufige Gründe bei {c("ERR")}: {c("BUSY")} (EIS-Messung läuft), {c("PARAM")} (Wert ungültig), {c("TARGET")} '
      f'(Ziel ungültig), {c("NOSTACK")} (kein BM mit Stack-Chip), {c("BOARD")} (Boardnummer gibt es nicht), '
      f'{c("I2C")} (Board antwortet nicht), {c("RUNNING")} (nur bei gestoppter Regelung), {c("ADDR")} / '
      f'{c("UNASSIGNED")} / {c("INVALID")} (Boardliste), {c("FLASH")} (Speichern fehlgeschlagen), {c("FOREIGN")} '
      f'(Tab-Sensor einer anderen Zelle), {c("UNKNOWN")} (Befehl unbekannt).', S_NOTE))

# ================================================================== BM
add(Spacer(1, 6))
add(P('BM – Batteriemodul (Debug-Konsole)', S_H1))
add(box([
    '<b>Anschluss:</b> USB über den FT231X auf dem BM (USART1), 115200 Baud, 8N1, keine Flusskontrolle.',
    f'<b>Eingabe:</b> Wörter mit Leerzeichen trennen, Zeilenende CR und/oder LF, max. 40 Zeichen, '
    f'Groß-/Kleinschreibung egal, Zahlen dezimal oder hex ({c("0x11")}). Kein Echo – im Terminal „lokales Echo“ '
    f'einschalten.',
    f'<b>Antwort:</b> beginnt mit {c("OK")} oder {c("ERR &lt;Code&gt;")} (Fehlercodes unten). Unbekannter Befehl → '
    f'{c("ERR")} mit der Liste aller Befehle.']))
add(Spacer(1, 4))
add(addr_box('BM', '0x10', '0x11', 'CFGBM', '0x1'))
add(Spacer(1, 4))
add(cmd_table([
    ('#', 'Status und Messwerte'),
    ('s', 'Status: STATUS-Bits, Fehler, CONNECT_Z, TLE9015-ERRQ, Fehlerausgänge, Fortschritt, Adresse, Anzahl '
          'EIS-Chips, Stromnullpunkt, Spannungskorrektur (ppm) und Messwerte'),
    ('m', f'Messwerte: Spannung [mV], DC-Strom {c("i_dc")} [mA, Mittel über 2 s], Tab-Temperatur [°C], VDDA [mV], '
          f'Rohwerte der Temperatur-Referenzen'),
    ('log 1000 / log 0', f'jede Sekunde eine Zeile {c("LOG;ms;u_mV;i_dc_mA;t_degC;status;error;progress")} '
                         f'(min. 100 ms) / aus'),
    ('#', 'EIS-Messung'),
    ('eis 0 2 51 5 0 1', 'Sweep mit dem Zell-Chip: Index 2–51, 500 mA, Sinus, 1 Mittelung (Messdauer 50 ms)'),
    ('eis 0 2 51 5 0 3 4', 'wie oben, 3 Mittelungen, Messdauer 400 ms (7. Wert 0–7 = 25 … 3200 ms)'),
    ('eis 1 2 51 5 0 1', f'Sweep mit dem Stack-Chip (nur BM 1 mit {c("neis 2")})'),
    ('abort', 'laufenden Sweep abbrechen'),
    ('res', f'Ergebnisse des letzten Sweeps: {c("RES;idx;f_Hz;re_uOhm;im_uOhm;t_wait_ms")} je Frequenz '
            f'({c("t_wait_ms")} = verwendete Wartezeit je Einzelmessung)'),
    ('conz / conz 1 / conz 0', f'CONNECT_Z (Zelle an der Rail) anzeigen / ein / aus, nicht während eines Sweeps. Bei '
                               f'|I<sub>DC</sub>| ≥ imax schaltet das BM selbst ab (Fehler 9, mit {c("clear")} '
                               f'zurücksetzen)'),
    ('imax / imax 1500', 'Überstromgrenze an der Rail anzeigen / setzen (100–2500 mA, Betrag in beide Richtungen, '
                         'nur RAM, nach Reset 2500 mA)'),
    ('#', 'Einstellungen (im Flash gespeichert)'),
    ('addr / addr 0x11', 'I²C-Adresse anzeigen / setzen (im Flash, sofort aktiv). <b>Nach dem Flashen Pflicht</b>, '
                         'empfohlen 0x1X (X = Zelle), jede Adresse nur einmal – siehe Kasten oben'),
    ('neis / neis 2', 'Anzahl TLE9010 anzeigen / setzen (1 oder 2; 2 nur beim ersten BM mit Stack-Chip)'),
    ('izero', 'Stromnullpunkt kalibrieren und speichern – es darf kein Strom fließen. Nach jedem Reset läuft die '
              'Kalibrierung automatisch (nur RAM); der gespeicherte Wert ist die Rückfallebene'),
    ('ucal / ucal 4107 / ucal 0', 'Spannungskorrektur anzeigen (ppm) / mit Multimeterwert 4107 mV an der Zelle '
                                  'setzen (Mittel über 1 s, max. ±3 %) / entfernen'),
    ('ewait\newait 35 500 45 100 70 20', 'EIS-Zeitsteuerung anzeigen / setzen (Wartezeit-Formeln A und B, '
                                         'Mindestwartezeit und Pause im schnellen Bereich, siehe unten). Wirkt ab dem '
                                         'nächsten Sweep, nicht während eines Sweeps'),
    ('emode\nemode 0x7F / emode 0x00', 'je Frequenzbereich Formel (Bit = 1) oder feste Infineon-Zeit (Bit = 0) '
                                       'anzeigen / setzen. 0x7F = Standard, 0x00 = komplettes Zellhalter-Verhalten'),
    ('#', 'Wartung und Inbetriebnahme'),
    ('recal', 'Temperatur-Messkette neu kalibrieren'),
    ('clear', 'Fehlercode löschen, TLE9015-ERRQ zurücksetzen'),
    ('rd &lt;node&gt; &lt;reg&gt;', 'Inbetriebnahme: Register eines TLE9010 roh lesen (vorher Wakeup + '
                                    'Enumerierung); zeigt die empfangenen Bytes: id, reg, data_hi, data_lo, crc'),
]))

add(KeepTogether([
    P('EIS-Zeitsteuerung (ewait / emode)', S_H2),
    P('Nach dem Start einer Einzelmessung wartet das BM, bis der TLE9010 fertig ist, und stoppt dann die Anregung. '
      'Der Chip misst max(Messdauer, 3 Perioden) plus Einschwingzeit und hält danach bis zum Stopp-Befehl einen '
      'Gleichstrom von etwa 1 A. Die Wartezeit wird deshalb je Frequenz so kurz wie möglich gewählt. Je Frequenz '
      'wird gewartet:'),
    Spacer(1, 3),
    plain_table(('Bereich', 'Wartezeit je Einzelmessung'), [
        ('Untergrenze (immer)', 't<sub>min</sub> = 1,25 · max(t<sub>Mess</sub>, 3 T) + 1 ms'),
        ('Formel, Bereiche 1–6', 't<sub>w</sub> = min(A, B), mindestens t<sub>min</sub>, höchstens die feste Zeit; '
                                 'A = a<sub>p</sub>/10 · T + a<sub>ms</sub>, B = b<sub>p</sub>/10 · T + b<sub>ms</sub> '
                                 '(p = 0: Formel aus)'),
        ('Formel, Bereich 0', 't<sub>w</sub> = max(min, t<sub>min</sub>), danach Pause „pause“ statt 200 ms'),
        ('fest (Bit = 0)', 'Zeit der Infineon-Tabelle (siehe unten), mindestens t<sub>min</sub>; Pause 200 ms'),
    ], (0.25, 0.75)),
    Spacer(1, 4),
    plain_table(('Bereich (Bit)', 'Index', 'f [Hz]', 'feste Zeit', 'mit Standard-Formel (50 ms)'), [
        ('0', '0–27', '7812,5–69,75', '100 ms, Pause 200 ms', '70 ms, Pause 20 ms'),
        ('1', '28–31', '61,04–34,88', '200 ms', '≈ 170–200 ms (B)'),
        ('2', '32–35', '30,52–17,44', '400 ms', '≈ 250–360 ms (B)'),
        ('3', '36–39', '15,26–8,72', '700 ms', '≈ 400–620 ms (B)'),
        ('4', '40–43', '7,63–4,36', '1,2 s', '≈ 690–1130 ms (B)'),
        ('5', '44–47', '3,81–2,18', '2,3 s', '≈ 1,3–2,1 s (B/A)'),
        ('6', '48–51', '1,91–1,09', '4,5 s', '≈ 2,3–3,7 s (A)'),
    ], (0.14, 0.11, 0.2, 0.22, 0.33)),
    Spacer(1, 3),
    P(f'Standard ab Firmware {STAND}: {c("ewait 35 500 45 100 70 20")}, {c("emode 0x7F")} (A = 3,5 T + 500 ms, '
      f'B = 4,5 T + 100 ms). Mit YF285 gegen die festen Zeiten verglichen (beide Reihenfolgen): Abweichung je '
      f'Bereich im Mittel ≤ 2 µΩ. Die Einstellung gilt für beide TLE9010 eines BM. Im Flash gespeicherte Werte haben '
      f'Vorrang vor den Standardwerten.', S_NOTE),
]))

add(P('Fehlercodes BM (ERR &lt;Code&gt;, Feld „Fehler“ in STAT)', S_H2))
add(plain_table(('Code', 'Bedeutung', 'Code', 'Bedeutung'), [
    ('0', 'kein Fehler', '5', 'Tab-Temperatursensor'),
    ('1', 'EIS-Parameter ungültig / Stack-Chip fehlt', '6', 'TLE9015 ERRQ (Notsignal / externer Fehler)'),
    ('2', 'beschäftigt (Sweep läuft)', '7', 'Flash'),
    ('3', 'EIS-Kommunikation (TLE9010 antwortet nicht)', '8', 'EIS-ADC übersteuert (ZMEAS_STAT)'),
    ('4', 'CONNECT_Z passt nicht (nicht mehr verwendet)', '9', 'Überstrom an der Rail, |I<sub>DC</sub>| ≥ Grenze '
                                                              '(CONNECT_Z aus)'),
], (0.08, 0.42, 0.08, 0.42)))

# ================================================================== PM (unveraendert gegenueber 26.11.2026)
add(Spacer(1, 6))
add(P('PM – Peltiermodul (Debug-Konsole)', S_H1))
add(box([
    '<b>Anschluss:</b> USART1 des PM (PA9 = TX, PA10 = RX), 115200 Baud, 8N1, keine Flusskontrolle.',
    f'<b>Eingabe:</b> Wörter mit Leerzeichen trennen, Zeilenende CR und/oder LF, max. 24 Zeichen, '
    f'Groß-/Kleinschreibung egal, Dezimaltrennzeichen {c(".")} oder {c(",")}. Kein Echo – „lokales Echo“ einschalten.',
    f'<b>Antwort:</b> beginnt mit {c("OK")} oder {c("ERR")}; unbekannter Befehl → {c("ERR")} mit der Liste aller '
    f'Befehle. Die Temperaturquelle (PT1000 / Tab-Sensor) wird nur über das MM eingestellt ({c("PMSRC")}).']))
add(Spacer(1, 4))
add(addr_box('PM', '0x20', '0x21', 'CFGPM', '0x2'))
add(Spacer(1, 4))
add(cmd_table([
    ('#', 'Status und Regelung'),
    ('s', 'Status: läuft, Fehlercode, kühlt, Temperatur gültig, Adresse, Stromkalibrierung, Kalibrierwerte und alle '
          'Einstellungen (Sollwert … Kd)'),
    ('start / stop', 'Regelung starten / stoppen'),
    ('clear', 'gespeicherten Fehler löschen'),
    ('tset / tset 25', 'Sollwert anzeigen / auf 25 °C setzen (0–50 °C)'),
    ('log 1000 / log 0', f'jede Sekunde eine Zeile {c("LOG;ms;tset;t_act;t_pt;i;duty;out;cool;err")} (°C, A, %, '
                         f'0 heizen / 1 kühlen; min. 100 ms) / aus'),
    ('#', 'Einstellungen'),
    ('ilim / ilim 2,5', 'Stromgrenze anzeigen / auf 2,5 A setzen (0,5–3,0 A, Standard 3,0 A, nur bei gestoppter '
                        'Regelung)'),
    ('kp 2 / ki 0,1 / kd 0', 'PID-Verstärkung setzen (0–65,535; ohne Wert: anzeigen)'),
    ('addr / addr 0x21', 'I²C-Adresse anzeigen / setzen (im Flash, sofort aktiv). <b>Nach dem Flashen Pflicht</b>, '
                         'empfohlen 0x2X (X = Zelle), jede Adresse nur einmal – siehe Kasten oben'),
    ('igain / igain 1,02', 'Kalibrierfaktor der Strommessung anzeigen / setzen (0,8–1,2, im Flash): '
                           'Faktor = wahrer Strom / angezeigter Strom × alter Faktor'),
    ('#', 'Wartung und Inbetriebnahme – nur bei gestoppter Regelung'),
    ('recal', 'Temperatur-Messkette neu kalibrieren'),
    ('duty 30 / duty -30 / duty 0', 'Test ohne Regelung: feste Duty 30 % heizen / 30 % kühlen / aus (max. 95 %, '
                                    'Strom wird weiter überwacht)'),
]))
add(P('Fehlercodes PM (Feld „err“, Feld „Fehler“ in STAT)', S_H2))
add(plain_table(('Code', 'Bedeutung', 'Code', 'Bedeutung'), [
    ('0', 'kein Fehler', '4', 'PT1000 unplausibel'),
    ('1', 'Überstrom beim Start', '5', 'externe Temperatur (Tab-Sensor) fehlt'),
    ('2', 'Überstrom im Betrieb', '6', 'kein Peltier angeschlossen'),
    ('3', 'Plausibilität der Regelung', '7', 'Temperaturkalibrierung'),
], (0.08, 0.42, 0.08, 0.42)))

# ================================================================== Anhang
FREQ = [7812.50, 6250.00, 5208.33, 4464.29, 3906.25, 3125.00, 2604.17, 2232.14, 1953.13, 1562.50, 1302.08, 1116.07,
        976.56, 781.25, 651.04, 558.04, 488.28, 390.63, 325.52, 279.02, 244.14, 195.31, 162.76, 139.51, 122.07,
        97.66, 81.38, 69.75, 61.04, 48.83, 40.69, 34.88, 30.52, 24.41, 20.35, 17.44, 15.26, 12.21, 10.17, 8.72,
        7.63, 6.10, 5.09, 4.36, 3.81, 3.05, 2.54, 2.18, 1.91, 1.53, 1.27, 1.09]
ROWS = 13
rows = []
for r in range(ROWS):
    row = []
    for col in range(4):
        i = col * ROWS + r
        row += [str(i), f'{FREQ[i]:.2f}'.replace('.', ',')]
    rows.append(row)
add(KeepTogether([
    P('Anhang: Frequenzindex (MM-Befehl EIS und BM-Befehl eis)', S_H2),
    plain_table(('Index', 'f [Hz]') * 4, rows, (0.1, 0.15) * 4),
    Spacer(1, 3),
    P('4 Schritte je Oktave. Bei tiefen Frequenzen verlängert der TLE9010 die Messung auf mindestens 3 Perioden.',
      S_NOTE)]))


def footer(canvas, doc):
    canvas.saveState()
    canvas.setFont('Sans', 7.5)
    canvas.setFillColor(GREY)
    canvas.drawString(15 * mm, 10 * mm, 'Konsolenbefehle MM · BM · PM')
    canvas.drawRightString(A4[0] - 15 * mm, 10 * mm, f'Seite {doc.page}')
    canvas.restoreState()


doc = SimpleDocTemplate(OUT, pagesize=A4, leftMargin=15 * mm, rightMargin=15 * mm, topMargin=14 * mm,
                        bottomMargin=18 * mm, title='Konsolenbefehle MM, BM, PM')
doc.build(story, onFirstPage=footer, onLaterPages=footer)
print('geschrieben:', OUT)
