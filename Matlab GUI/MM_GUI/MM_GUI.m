function MM_GUI()
% MM_GUI  Bedienoberflaeche fuer das Batteriespeicher-Testsystem (MM + BMs + PMs)
%
% Die GUI spricht nur mit dem Mastermodul (MM, Nucleo-F303RE) ueber den
% virtuellen COM-Port des ST-LINK (115200 Baud). Das MM koordiniert die
% Boards am I2C-Bus:
%   BM (Batteriemodul)  : Zellspannung, -strom, Tab-Temperatur, EIS-Messung
%   PM (Peltiermodul)   : Temperaturregelung der Zelle
%
% Zu jeder Zelle gehoeren ein BM (EIS-Messung) und ein PM (Temperaturregelung):
% BM k und PM k (k-te Adresse der jeweiligen Liste) bilden Zelle k.
%
% Funktionen
%   - Boardliste (Adressen der BMs/PMs) lesen, aendern, im MM speichern, Bus-Scan
%   - Zellenuebersicht: je Zelle eine Spalte mit den Werten von BM und PM
%     (wird jede Sekunde abgefragt)
%   - Temperaturregelung der PMs: Sollwert, Start/Stopp, Stromgrenze, Temperaturquelle
%   - EIS-Messung: einzelne Zelle, Stack, alle Zellen nacheinander (+ Stack);
%     Ergebnis je Messung als Textdatei (Punkt- und Komma-Version) wie bei der
%     Zellhalter-GUI, Nyquist-Plot
%   - Betriebsart (Umschalter oben rechts im Verbindungsfeld):
%       Manuell   : Temperaturregelung und EIS-Messung von Hand (wie bisher)
%       Automatik : Schrittliste mit den Schritttypen Temperatur (Sollwerte je Zelle, weiter
%                   erst, wenn die Temperatur aller temperierten Zellen stabil ist: Standard
%                   Aenderung < 0,1 K in 10 min; alternativ Abweichung vom Sollwert < Toleranz
%                   fuer die Haltezeit), Wartezeit, EIS-Messung
%                   (Ziel je Schritt, Einstellungen aus dem EIS-Panel) und Wiederholen (Block
%                   frueherer Schritte n-mal). Am Ende und bei Abbruch werden die temperierten
%                   Zellen auf 25 degC temperiert, erst dann wird die Regelung ausgeschaltet.
%                   Schrittliste als Tabelle oder Text einstellbar; alte Temperaturprofile werden
%                   beim Laden umgewandelt.
%   - Vorlaufmessung (Haken im EIS-Panel, Standard an): direkt vor jeder Messung eines Ziels ein
%     voller Sweep (alle Frequenzen, Mittelung 2, 50 ms, Amplitude/Signalform wie die Messung),
%     damit sich der Arbeitspunkt der Zelle (Gleichanteil der Anregung) einstellt; die Daten
%     landen im Unterordner <Dateiname>_Vorlauf des Messauftrags
%   - Intervallmessung (nur Manuell): EIS-Messung in festen Zeitabstaenden, n-mal oder bis Abbruch;
%     Einheit des Intervalls waehlbar (ms, s, min, h); Intervall 0 = Dauermessung (naechste
%     Messung direkt im Anschluss); Speicherung als eigene Datei je Messung oder als Gesamtdatei
%     je Ziel mit allen Messungen der Reihe (EIS_Gesamtdatei_anhaengen); Vorlauf in der Reihe
%     vor jeder Messung, nur vor der ersten oder automatisch (Entscheidung nach der ersten
%     Messung anhand der gemessenen Dauern, siehe intervalDecidePrecond)
%   - Schaubild "Verschaltung": Zellen an der Rail je nach CONNECT_Z (aus STAT, jede Sekunde)
%   - Temperaturverlauf der Automatik: Vorschau der Schrittliste (Sollwerte in Ablaufreihenfolge,
%     ohne Zeitachse) im Editor und im Fenster "Verlauf ..."; dort ab dem Start live Soll, Regel-
%     temperatur des PM und Tab-Sensor ueber der Zeit, am Ende als .txt/.png/.fig gespeichert
%   - Rechts wahlweise Nyquist-Plot oder Temperaturverlauf (Knoepfe ueber dem Diagramm); in der
%     Automatik Temperaturverlauf, waehrend einer EIS-Messung und VIEW_NYQUIST_HOLD_S danach
%     automatisch der Nyquist-Plot (Messpunkte erscheinen einzeln, sobald sie da sind);
%     im manuellen Betrieb zeigt der Temperaturverlauf die bisherige Laufzeit, hoechstens die
%     letzten MAN_HIST_S (60 min)
%   - Temperatur-Log (Haken oben rechts): jede Sekunde Soll, T Ist und T Tab aller Zellen mit
%     Zeitstempel in <Zielordner>\Temperaturlog\Temperaturlog_<Datum>.txt (Abgleich mit EIS-Daten)
%   - Schritttyp "Sollwert (ohne Warten)": setzt die Solltemperaturen und macht sofort weiter,
%     z. B. fuer EIS-Messungen waehrend eines Temperatursprungs
%   - Schritttyp "EIS-Intervall": Messungen in festen Zeitabstaenden (von Start zu Start, Einheit
%     ms/s/min/h), n-mal; Vorlauf je nach "Vorlauf (Reihe)" wie bei der manuellen Intervallmessung
%   - Vorlauf je EIS-Schritt einstellbar (Spalte "Vorlauf": Standard = Haken im EIS-Panel, mit, ohne),
%     z. B. Referenzmessung mit Vorlauf, Messungen direkt nach einem Temperatursprung ohne
%
% Protokoll: siehe MM/Core/Inc/host_comm.h
%
% Start: MM_GUI   (beendet wird ueber das Schliessen des Fensters)

    %% ---- Konstanten ----------------------------------------------------------
    BAUD_RATE            = 115200;
    STAT_PERIOD_S        = 1;          % Statusabfrage der Boards
    SERIAL_TIMEOUT_S     = 2;
    NUM_FREQ             = 52;         % Frequenzindex 0..51 (wie BM)
    F_MAX_CENTI_HZ       = 781250;     % Index 0 = 7812.50 Hz
    FREQ_STEPS_PER_OCTAVE = 4;
    CENTI                = 100;        % Werte in 1/100 (degC x100, Hz x100)
    MILLI                = 1000;       % mA -> A
    PERMILLE_PER_PERCENT = 10;         % Duty Cycle: Promille -> %
    MICRO_TO_MILLI       = 1e-3;       % uOhm -> mOhm (Plot)
    MAX_AVERAGES         = 9;
    DEFAULT_START_INDEX  = 0;
    DEFAULT_STOP_INDEX   = NUM_FREQ - 1;
    MM_FIELD_NOADDR_BM   = 4;          % MM;busy;i2cErr;<BM auf 0x10>;<PM auf 0x20>
    MM_FIELD_NOADDR_PM   = 5;
    MM_FIELD_RAIL_MASK   = 7;          % MM;...;<rail>;<rail mask> (Zellen im Balancing, Bit k-1 = Zelle k)
    BALANCE_RESEND_S     = 3;          % MM meldet eine andere Maske: fruehestens nach dieser Zeit erneut senden
    DEFAULT_MEAS_TIME    = 2;          % 50 ms (Listeneintrag) = Bedingung der Datenblatt-Genauigkeit
    DEFAULT_AMPLITUDE    = 6;          % 500 mA (Listeneintrag); unter 200 mA misst der TLE9010 Re ~1.7 % zu hoch
    DEFAULT_TSET_DEGC    = 25;
    DEFAULT_ILIM_A       = 3;          % = Standard und Maximum des PM
    PROGRESS_IDLE        = 255;
    FIRST_CELL_LETTER    = 'A';        % Standard-Zellnamen Zelle_A, Zelle_B, ...
    DEFAULT_DATA_FOLDER  = 'C:\Users\trims\TUM\Masterarbeit\Data\EIS-Messdaten';   % Zielordner der Messdaten
    PROFILE_FOLDER       = fileparts(mfilename('fullpath'));   % Temperaturprofile: Ordner der GUI (MM_GUI.m)
    % Temperaturquelle eines PM: nur der eigene PT1000 oder der Tab-Sensor DERSELBEN Zelle
    % (PM k <-> BM k). Mit dem Sensor einer anderen Zelle saehe der Regler eine falsche
    % Temperatur und koennte dauerhaft heizen oder kuehlen.
    SOURCE_TEXT          = {'PT1000 am PM', 'Tab-Sensor der eigenen Zelle'};
    SOURCE_ITEM_PT1000   = 1;          % Listeneintrag
    SOURCE_ITEM_OWN_TAB  = 2;
    PM_SOURCE_PT1000     = 0;          % Code im Protokoll (PMSRC / CFG;SRC); Tab-Sensor = Nummer der Zelle

    % Testmodus "Stackkonfiguration für Einzelzellmessung übernehmen" (nur Manuell): die MOSFETs
    % werden wie bei der Stackmessung geschaltet (angehakte Zellen an der Rail, auch nur die
    % gemessene Zelle allein, z. B. zum Laden ueber die Rail), Feld <cellmode> des EIS-Befehls
    CELL_MODE_ALONE           = 0;      % Standard: Zelle vom Stack getrennt
    CELL_MODE_ON_RAIL         = 1;
    CELL_RAIL_TEXT            = 'Stackkonfiguration für Einzelzellmessung übernehmen';
    % Vorlaufmessung (MM-Firmware: EIS-Feld <precond>, Meldungen PREPROG / PRERES / PREEND)
    PRECOND_TEXT              = 'Vorlaufmessung';
    PRECOND_DEFAULT           = 1;      % Haken standardmaessig gesetzt
    PRECOND_F_START           = 0;      % voller Sweep (wie EIS_PRECOND_* in eis_sequencer.h)
    PRECOND_F_STOP            = 51;
    PRECOND_AVERAGES          = 2;      % wie EIS_PRECOND_AVERAGES im MM
    PRECOND_MEAS_TIME_ITEM    = 2;      % 50 ms (Listeneintrag von MEAS_TIME_TEXT), wie EIS_PRECOND_MEAS_TIME im MM
    PRECOND_SUBFOLDER_SUFFIX  = 'Vorlauf';   % Unterordner <Dateiname>_Vorlauf im Ordner des Auftrags
    CELL_RAIL_LABEL           = 'an Rail';   % Zusatz in Log, Legende und Messobjekt
    EISBEGIN_FIELD_ON_RAIL    = 10;     % EISBEGIN;target;...;stackMask;onRail
    % Automatik (Schrittliste: Temperatur, Wartezeit, EIS-Messung, Wiederholen)
    MODE_MANUAL_TEXT          = 'Manuell';
    MODE_AUTO_TEXT            = 'Automatik';
    AUTO_TOL_DEFAULT_K        = 0.5;    % zulaessige Abweichung von der Solltemperatur
    AUTO_HOLD_DEFAULT_MIN     = 5;      % so lange muessen alle Zellen ohne Unterbrechung in der Toleranz liegen
    % Stabilitaetsbedingung eines Temperaturschritts: Aenderung im Zeitfenster (Standard) oder
    % Abweichung vom Sollwert. Die Aenderung eignet sich fuer den Tab-Sensor, der bei grossem
    % Abstand zur Raumtemperatur deutlich vom Sollwert abweicht (thermische Kopplung ueber die
    % Force-Leitung), aber trotzdem einen stationaeren Wert erreicht.
    AUTO_STABLE_TEXT          = {'Änderung kleiner als', 'Abweichung kleiner als'};
    AUTO_STABLE_RATE          = 1;      % Listeneintrag: max - min der Temperatur im Zeitfenster < Grenze
    AUTO_STABLE_DEVIATION     = 2;      % Listeneintrag: |T - T Soll| die Haltezeit lang < Toleranz
    AUTO_STABLE_UNIT_TEXT     = {'K in', 'K für'};
    AUTO_RATE_DEFAULT_K       = 0.1;    % zulaessige Aenderung (max - min) im Zeitfenster
    AUTO_RATE_WINDOW_DEFAULT_MIN = 10;  % Zeitfenster der Aenderung
    AUTO_RATE_COVER_TOL_S     = 2;      % Zeitfenster gilt als abgedeckt, wenn die Daten bis auf diese Luecke reichen
    AUTO_RETURN_TOL_K         = 0.5;    % Rueckkehr auf AUTO_END_TEMP_DEGC: zulaessige Abweichung der PM-Regelgroesse
    AUTO_TICK_S               = 1;      % Pruefintervall der Ablaufsteuerung (= Statusabfrage)
    AUTO_DATA_MAX_AGE_S       = 5;      % aeltere Statuswerte gelten als ungueltig (Board antwortet nicht)
    AUTO_EIS_START_TIMEOUT_S  = 15;     % EIS-Befehl ohne EISBEGIN- oder ERR-Antwort -> Messfehler
    AUTO_SETPOINT_MATCH_K     = 0.01;   % PM meldet den gesendeten Sollwert zurueck (Aufloesung 0,01 K)
    AUTO_CRITERION_TEXT       = {'T Tab (BM-Sensor)', 'T Ist (PM-Regelgröße)'};
    AUTO_CRITERION_TAB        = 1;      % Listeneintrag: Temperatur am Zellableiter (BM)
    AUTO_CRITERION_PM         = 2;      % Listeneintrag: Istwert der PM-Regelung
    AUTO_LOG_FILE             = 'Ablauf.txt';          % im Ordner des Automatiklaufs
    AUTO_GUI_LOG_FILE         = 'GUI-Log.txt';         % alle Zeilen des GUI-Logs waehrend des Laufs
    AUTO_PROFILE_FILE         = 'Schrittliste.txt';
    AUTO_HISTORY_FILE         = 'Temperaturverlauf.txt';   % Aufzeichnung der Automatik (im Ordner des Laufs)
    AUTO_HISTORY_PLOT         = 'Temperaturverlauf';       % Diagramm am Ende: .png und .fig
    AUTO_HISTORY_SAVE_S       = 600;    % Aufzeichnung zusaetzlich alle 10 min speichern (Absturz der GUI)
    AUTO_HISTORY_PNG_DPI      = 150;
    % Schritttypen der Automatik (Code in autoProgram, Text in Tabelle / Liste)
    STEP_TEMP                 = 'TEMP';
    STEP_SET                  = 'SET';      % Sollwerte setzen und sofort weiter (nicht auf stabile Temperatur warten)
    STEP_WAIT                 = 'WAIT';
    STEP_EIS                  = 'EIS';
    STEP_IVAL                 = 'IVAL';     % EIS-Messungen in festen Zeitabstaenden (Intervall in .minutes, Anzahl in .count)
    STEP_REPEAT               = 'REPEAT';
    STEP_TYPES                = {STEP_TEMP, STEP_SET, STEP_WAIT, STEP_EIS, STEP_IVAL, STEP_REPEAT};
    STEP_PRE_DEFAULT          = 0;      % Vorlauf eines EIS-Schritts: wie Haken "Vorlaufmessung" im EIS-Panel
    STEP_PRE_ON               = 1;      % immer mit Vorlauf
    STEP_PRE_OFF              = 2;      % nie mit Vorlauf (z. B. direkt nach einem Temperatursprung)
    STEP_PRE_TEXT             = {'Standard', 'mit', 'ohne'};   % Index = Wert + 1
    STEP_TYPE_TEXT            = {'Temperatur', 'Sollwert (ohne Warten)', 'Wartezeit', 'EIS-Messung', 'EIS-Intervall', 'Wiederholen'};
    STEP_KEYWORD_PATTERN      = '^\s*(\d+\s*[.):]\s*)?(temperatur|temp|t|sollwert|soll|warten|wartezeit|pause|eis|messung|eis-messung|eis-intervall|intervall|wiederholen|wiederholung)\s*:';
    AUTO_WAIT_DEFAULT_MIN     = 5;
    AUTO_WAIT_MAX_MIN         = 7 * 24 * 60;   % eine Woche
    AUTO_REPEAT_DEFAULT       = 2;
    AUTO_REPEAT_MAX           = 1000;
    AUTO_IVAL_DEFAULT_MIN     = 1;      % EIS-Intervall: Standard alle 1 min ...
    AUTO_IVAL_DEFAULT_COUNT   = 10;     % ... 10-mal
    AUTO_IVAL_MAX_COUNT       = 100000;
    MS_PER_SECOND             = 1000;
    DURATION_UNITS            = {'ms', 's', 'min', 'h'};      % Zeitangaben in der Schrittliste
    DURATION_UNIT_MIN         = [1 / 60000, 1 / 60, 1, 60];  % Minuten je Einheit
    MINUTES_PER_HOUR          = 60;
    PROGRAM_SUMMARY_MAX_STEPS = 6;      % so viele Schritte zeigt die Kurzuebersicht
    % Intervallmessung (nur Manuell)
    INTERVAL_DEFAULT_VALUE    = 10;     % in der Standardeinheit INTERVAL_DEFAULT_UNIT
    INTERVAL_UNITS            = {'ms', 's', 'min', 'h'};
    INTERVAL_UNIT_SECONDS     = [1e-3, 1, 60, 3600];   % Sekunden je Einheit (gleiche Reihenfolge)
    INTERVAL_DEFAULT_UNIT     = 3;      % Index in INTERVAL_UNITS: min
    INTERVAL_COUNT_ENDLESS    = 0;      % Anzahl 0 = bis "Abbrechen"
    INTERVAL_CONTINUOUS       = 0;      % Intervall 0 = Dauermessung (naechste Messung direkt im Anschluss)
    INTERVAL_TICK_S           = 0.1;    % Pruefintervall: Startzeit auf 0,1 s genau (auch fuer s / ms)
    INTERVAL_FILE_TEXT        = {'Datei je Messung', 'Gesamtdatei'};
    INTERVAL_FILE_SINGLE      = 1;      % Index in INTERVAL_FILE_TEXT: eigene Datei (und Ordner) je Messung
    INTERVAL_FILE_TOTAL       = 2;      % eine Datei je Ziel fuer alle Messungen der Reihe
    INTERVAL_FILE_DEFAULT     = INTERVAL_FILE_SINGLE;
    % Vorlauf in einer Intervall-/Dauermessung (nur wirksam mit Haken "Vorlaufmessung")
    PRECOND_MODE_TEXT         = {'vor jeder Messung', 'nur vor der ersten', 'automatisch'};
    PRECOND_MODE_EACH         = 1;      % Index in PRECOND_MODE_TEXT
    PRECOND_MODE_FIRST        = 2;
    PRECOND_MODE_AUTO         = 3;
    PRECOND_MODE_DEFAULT      = PRECOND_MODE_AUTO;
    % automatisch: Vorlauf vor jeder Messung nur, wenn Vorlauf + Messung + Reserve ins Intervall
    % passen und die Ruhezeit zwischen zwei Messungen laenger als INTERVAL_REST_MAX_S ist
    INTERVAL_REST_MAX_S       = 30;     % Schaetzung (Zeitkonstante des Arbeitspunkts ~30 s), messtechnisch pruefen
    INTERVAL_TIMING_RESERVE_S = 5;      % Reserve fuer Schwankungen der Mess- und Kommunikationsdauer
    AUTO_ANSWER_REPEAT        = 'Wiederholen';
    AUTO_ANSWER_ABORT         = 'Automatik abbrechen';
    AUTO_ANSWER_OFF_NOW       = 'Sofort ausschalten';
    AUTO_END_TEMP_DEGC        = 25;     % nach dem letzten Schritt / bei Abbruch: erst hierhin temperieren, dann Regelung aus
    SECONDS_PER_MINUTE        = 60;
    PROFILE_T_MIN_DEGC        = 0;      % Sollwertbereich des PM (pm_regs.h: 0..5000 cdegC)
    PROFILE_T_MAX_DEGC        = 50;
    PROFILE_FIG_SIZE_PX       = [1300 660];
    % Temperaturverlauf: Vorschau der Schrittliste (ohne Zeitachse) und Live-Fenster "Verlauf ..."
    AUTO_PLOT_FIG_SIZE_PX     = [950 520];
    AUTO_PLOT_PERIOD_S        = 5;      % Live-Fenster: so oft neu zeichnen (Aufzeichnung jede Sekunde)
    AUTO_HIST_CHUNK           = 3600;   % Aufzeichnung: Speicher in Bloecken dieser Zeilenzahl erweitern
    PLAN_MAX_STEPS            = 100000; % Schutz gegen Endlosschleifen beim Ausrollen der Schrittliste
    PLAN_MAX_TICK_LABELS      = 40;     % Vorschau: bis zu so vielen Schritten jede Schrittnummer beschriften
    PLAN_HOURS_FROM_MIN       = 180;    % Live: Zeitachse in h statt min, wenn der Verlauf laenger ist
    PLAN_Y_MARGIN_K           = 2;      % Rand der Temperaturachse ueber/unter den Werten
    PLAN_COLOR_EIS            = [0.5 0.5 0.5];
    PLAN_COLOR_EIS_AREA       = [0.88 0.88 0.88];   % Live: Dauer einer EIS-Messung grau hinterlegt
    PLAN_COLOR_NOW            = [0.85 0 0];
    PLAN_FONT_SMALL           = 7;
    PLAN_LINE_W_IST           = 1.5;    % gemessene Temperaturen
    PLAN_LINE_W_SOLL          = 2.0;    % Solltemperatur: breit ...
    PLAN_LIGHTEN_SOLL         = 0.45;   % ... und im Live-Fenster aufgehellt (Anteil Weiss)
    PLAN_STYLE_PM             = '-';    % Regeltemperatur des PM (T Ist, meist PT1000): dunkel, durchgezogen
    PLAN_STYLE_TAB            = '--';   % Tab-Sensor des BM: gestrichelt
    PLOT_MAX_POINTS           = 2000;   % Temperaturverlauf: hoechstens so viele Punkte je Kurve zeichnen
    VIEW_NYQUIST_HOLD_S       = 10;     % Automatik: Nyquist-Plot nach einer Messung so lange zeigen
    PLOT_AREA_POS             = [0.50 0.37 0.495 0.59];    % rechter Diagrammbereich (Figure)
    PLOT_AXES_POS_IN_AREA     = [0.10 0.085 0.87 0.88];    % Achsen im Diagrammbereich
    LOG_MAX_LINES             = 1000;   % Log-Fenster: aeltere Zeilen werden verworfen
    MAN_HIST_S                = 3600;   % manueller Betrieb: Temperaturverlauf der letzten 60 min
    MAN_HIST_CAP              = 7200;   % Zeilen im Puffer; voll -> Werte aelter als MAN_HIST_S verwerfen
    TEMP_LOG_SUBFOLDER        = 'Temperaturlog';   % im Zielordner der Messdaten
    TEMP_LOG_PREFIX           = 'Temperaturlog_';
    TEMP_LOG_FLUSH_S          = 10;     % gesammelte Zeilen so oft in die Datei schreiben
    TEMP_LOG_DEFAULT          = 1;      % Haken "Temperaturen loggen" standardmaessig gesetzt
    TEMP_LOG_HEADER_LINES     = 5;      % so viele Zeilen nach "# Zellen:" durchsuchen
    PROFILE_SEL_MARK          = ' ◄';   % Zusatz am Zeilennamen des markierten Schritts
    PROFILE_INSERT_BEFORE     = -1;     % Richtung fuer profileInsertStep / profileMoveStep
    PROFILE_INSERT_AFTER      = 1;
    COLOR_TEXT_ERROR          = [0.75 0 0];
    COLOR_TEXT_OK             = [0 0.45 0];

    % letzte Statuswerte je Board (time = Empfangszeitpunkt, fuer die Automatik)
    BM_LAST_EMPTY = struct('u', {}, 't', {}, 'tValid', {}, 'online', {}, 'time', {}, ...
                           'conz', {}, 'eisActive', {}, 'numEis', {});
    PM_LAST_EMPTY = struct('tAct', {}, 'tPt', {}, 'tSet', {}, 'online', {}, 'error', {}, 'time', {}, 'running', {});

    % Zellenuebersicht: Zeilen {Schluessel, Beschriftung}; Schluessel mit '#' = Abschnittsueberschrift
    GRID_ROWS = { ...
        'name',    'Zellname';
        '#BM',     'BM - EIS-Messung';
        'bmAddr',  'Adresse';
        'bmState', 'Zustand';
        'u',       'Spannung [mV]';
        'i',       'DC-Strom [mA]';     % BM: Mittelwert ueber 2 s (EIS-Anregung herausgemittelt)
        'tTab',    'T Tab [°C]';
        'eis',     'EIS-Chips';
        'conz',    'CONNECT_Z';
        'railLimit', 'Überstromgrenze Rail [A]';
        'stackRail', 'Stackmessung: an Rail';
        'balance', 'Balancing (ohne Messung)';
        '#PM',     'PM - Temperaturregelung';
        'pmAddr',  'Adresse';
        'pmState', 'Zustand';
        'tSet',    'T Soll [°C]';
        'tAct',    'T Ist [°C]';
        'tPt',     'T PT1000 [°C]';
        'iPm',     'Strom [A]';
        'duty',    'Duty [%]';
        'ilim',    'I max [A]';
        'src',     'Regelt nach'};
    GRID_LABEL_WIDTH     = 0.22;       % Anteil der Beschriftungsspalte an der Breite
    GRID_FONT_SIZE       = 9;
    COLOR_HEADER         = [0.80 0.86 0.95];   % Kopfzeile "Zelle k"
    COLOR_SECTION        = [0.90 0.90 0.90];   % Abschnitt BM / PM
    COLOR_LABEL          = [0.96 0.96 0.96];   % Beschriftungsspalte
    COLOR_VALUE          = [1 1 1];
    COLOR_STATE_OK       = [0.85 0.97 0.85];   % bereit / aus
    COLOR_STATE_ACTIVE   = [1.00 0.97 0.75];   % EIS laeuft / regelt
    COLOR_STATE_ERROR    = [1.00 0.82 0.82];
    COLOR_STATE_OFFLINE  = [0.85 0.85 0.85];
    COLOR_NO_BOARD       = [0.93 0.93 0.93];   % Zelle ohne BM bzw. PM
    % Schaubild Verschaltung (Panel zwischen Nyquist-Plot und Log)
    TOPO_PANEL_POS       = [0.50 0.23 0.495 0.135];
    LOG_POS              = [0.50 0.005 0.495 0.22];
    TOPO_X_LEFT          = 0.10;               % Achsenkoordinaten 0..1: Beginn der Rail (links: Beschriftung)
    TOPO_X_RIGHT         = 0.98;
    TOPO_Y_RAIL_PLUS     = 0.80;
    TOPO_Y_RAIL_MINUS    = 0.14;
    TOPO_Y_SWITCH_TOP    = 0.72;               % Schalter CONNECT_Z zwischen Rail + und Zelle
    TOPO_Y_SWITCH_BOTTOM = 0.62;
    TOPO_Y_CELL_PLUS     = 0.50;               % lange Platte (+)
    TOPO_Y_CELL_MINUS    = 0.42;               % kurze Platte (-)
    TOPO_CELL_HALF_W     = 0.025;              % halbe Breite der langen Platte (Anteil der Achsenbreite)
    TOPO_SWITCH_OPEN_DX  = 0.03;               % offener Schalter: Auslenkung nach rechts
    TOPO_LINE_W          = 1.5;
    TOPO_PLATE_W         = 3;
    TOPO_FONT            = 8;
    TOPO_COLOR_ON        = [0 0.55 0];         % Zelle an der Rail (CONNECT_Z = 1)
    TOPO_COLOR_OFF       = [0.45 0.45 0.45];   % getrennt
    TOPO_COLOR_UNKNOWN   = [0.75 0.75 0.75];   % offline / noch kein Status
    TOPO_COLOR_RAIL      = [0 0 0];
    TOPO_COLOR_EIS       = [0.85 0.45 0];      % EIS-Messung laeuft auf diesem BM
    % Ueberstromgrenze an der Rail je BM (Betrag, Laden und Entladen; BMIMAX, nur im RAM des BM)
    RAIL_LIMIT_DEFAULT_A = 2.5;        % Standard des BM nach Reset
    RAIL_LIMIT_MIN_A     = 0.1;
    RAIL_LIMIT_MAX_A     = 2.5;        % unter dem Messbereich des BM (ca. +-2,75 A)
    RAIL_LIMIT_RESEND_S  = 3;          % BM meldet einen anderen Wert: fruehestens nach dieser Zeit erneut senden
    STAT_BM_FIELD_IMAX   = 13;         % BM;k;...;connectZ;imax_mA

    % STATUS-Bits (bm_regs.h / pm_regs.h)
    BM_ST_EIS_BUSY = 1;  BM_ST_ERROR = 4;  BM_ST_TEMP_VALID = 8;
    BM_NUM_EIS_WITH_STACK = 2;         % BM mit zweitem TLE9010 fuer den Stack
    PM_ST_RUNNING  = 1;  PM_ST_ERROR = 2;  PM_ST_COOLING = 4;  PM_ST_TEMP_VALID = 8;

    BM_ERROR_TEXT = {'kein Fehler', 'EIS-Parameter', 'beschaeftigt', 'EIS-Kommunikation', ...
                     'CONNECT_Z passt nicht', 'Tab-Temperatursensor', 'TLE9015 ERRQ', 'Flash', ...
                     'EIS-ADC uebersteuert', 'Ueberstrom an der Rail, Laden oder Entladen (CONNECT_Z aus)'};
    PM_ERROR_TEXT = {'kein Fehler', 'Ueberstrom beim Start', 'Ueberstrom im Betrieb', ...
                     'Plausibilitaet (Regelung)', 'PT1000 unplausibel', 'externe Temperatur fehlt', ...
                     'kein Peltier angeschlossen', 'Temperaturkalibrierung'};
    EIS_REASON_TEXT = containers.Map( ...
        {'OFFLINE', 'UDIFF', 'NOSTACK', 'CONNECTZ', 'START', 'SWEEP', 'STALL', 'READ', 'ABORTED'}, ...
        {'BM antwortet nicht', 'Spannungsdifferenz der Zellen zu hoch (> 50 mV)', ...
         'kein BM mit Stack-Chip', 'CONNECT_Z hat nicht geschaltet', 'Messung startete nicht', ...
         'Messung ohne Ergebnis beendet', 'kein Fortschritt (Timeout)', ...
         'Ergebnisse nicht lesbar', 'abgebrochen'});

    AMPLITUDE_TEXT = {'50 mA', '100 mA', '200 mA', '300 mA', '400 mA', '500 mA'};
    WAVEFORM_TEXT  = {'Sinus', 'Rechteck'};
    PLOT_FILE_TYPES = {'*.png', 'PNG-Bild (*.png)'; ...
                       '*.pdf', 'PDF, Vektorgrafik (*.pdf)'; ...
                       '*.fig', 'MATLAB-Figure (*.fig)'};
    FREQ_LABEL_FONT_SIZE  = 8;             % Frequenzbeschriftung im Nyquist-Diagramm
    FREQ_LABEL_TAG        = 'FreqLabel';
    % Datentipp mit Frequenz: als CreateFcn-Text an jeder Messkurve, damit er auch in einer
    % gespeicherten MATLAB-Figure (.fig) beim Oeffnen wieder gesetzt wird. Die Frequenzen
    % stehen in UserData der Kurve (DataTipTemplate ab R2019a).
    FREQ_TIP_CREATE_FCN = ['try, h = gcbo; h.DataTipTemplate.DataTipRows = [' ...
                           'dataTipTextRow(''Re(Z) [m\Omega]'', ''XData''), ' ...
                           'dataTipTextRow(''-Im(Z) [m\Omega]'', ''YData''), ' ...
                           'dataTipTextRow(''f [Hz]'', h.UserData(:).'')]; catch, end'];
    HZ_PER_KHZ            = 1000;
    PLOT_EXPORT_DPI       = 300;           % Aufloesung des PNG
    PLOT_EXPORT_SIZE_CM   = [16 12];       % Breite x Hoehe der gespeicherten Grafik
    PLOT_EXPORT_AXES_POS  = [0.13 0.12 0.82 0.80];   % Achsen in der Export-Figure (normiert)
    MEAS_TIME_TEXT = {'25 ms', '50 ms', '100 ms', '200 ms', '400 ms', '800 ms', '1,6 s', '3,2 s'};  % Index 0..7 wie im BM
    FREQ_HZ        = frequencyTable();
    FREQ_TEXT      = arrayfun(@(k) sprintf('(%2d) %8.2f Hz', k - 1, FREQ_HZ(k)), 1:NUM_FREQ, ...
                              'UniformOutput', false);

    %% ---- Zustand (von allen verschachtelten Funktionen geteilt) -------------
    device     = [];              % serialport-Objekt
    tipWarned  = false;           % Hinweis 'Datentipp nicht verfuegbar' schon gezeigt
    noAddr     = [false false];   % BM / PM antwortet auf der Standardadresse 0x10 / 0x20
    statTimer  = [];
    cfg        = struct('bmAddr', {{}}, 'pmAddr', {{}}, 'pmSource', []);
    cellNames  = strings(1, 0);              % Zellnamen (in der Zellenuebersicht editierbar)
    gridH      = struct();                   % Handles der Zellenuebersicht: gridH.<Zeile>(Zelle)
    numCells   = 0;                          % Spalten der Zellenuebersicht
    stackSel   = true(1, 0);                 % Zelle k bei der Stackmessung an der Rail (Haken)
    railLimitA = zeros(1, 0);                % Ueberstromgrenze je BM [A] (Sollwert der GUI)
    railLimitSent = NaT(1, 0);               % Zeitpunkt des letzten BMIMAX je BM
    balanceSel = true(1, 0);                 % Zelle k nimmt am Balancing teil (ohne Messung an der Rail)
    balanceSent = NaT;                       % Zeitpunkt des letzten RAIL-Befehls
    bmLast     = BM_LAST_EMPTY;              % letzte Messwerte je BM (Datei, Automatik)
    pmLast     = PM_LAST_EMPTY;
    mmBusy     = false;                      % MM fuehrt gerade einen EIS-Auftrag aus
    autoProgram = struct('type', {}, 'temps', {}, 'minutes', {}, 'target', {}, 'from', {}, 'count', {}, 'precond', {});   % Schrittliste
    autoRun    = struct('state', 'IDLE', 'folder', '');   % laufende Automatik (Zustaende siehe autoTick)
    autoTimer  = [];
    intervalRun = struct('active', false, 'measuring', false);   % laufende Intervallmessung
    intervalTimer = [];
    profileEdit = struct('fig', []);         % Fenster des Profileditors
    plotView     = 'nyquist';                % rechts angezeigt: 'nyquist' oder 'temp'
    viewReturnAt = NaT;                      % Automatik: ab hier wieder Temperaturverlauf
    tempPlot     = struct('ready', false);   % Grafikobjekte des Temperaturverlaufs (tempPlotInit)
    tempPlotLast = NaT;
    manHist      = struct('n', -1);          % Temperaturverlauf im manuellen Betrieb (manualRecord)
    tempLog      = struct('file', '', 'n', -1, 'day', '', 'buf', {{}}, 'last', NaT, 'warned', false);
    meas       = containers.Map();           % laufende Messung je Ziel ('C1', 'S', ...)
    dataFolder = DEFAULT_DATA_FOLDER;
    if ~exist(dataFolder, 'dir')
        dataFolder = pwd;                    % anderer Rechner / Ordner fehlt: aktueller Ordner
    end
    jobInfo    = struct('folder', dataFolder, 'baseName', 'Messung', 'timestamp', '', 'comment', '', ...
                        'cellNames', strings(0, 1), 'settings', struct('fStart', DEFAULT_START_INDEX, ...
                        'fStop', DEFAULT_STOP_INDEX, 'amplitude', '', 'waveform', '', 'averages', 1, 'measTime', ''));  % laufender Auftrag
    plotHandles = containers.Map();

    %% ---- Fenster ---------------------------------------------------------------
    figs = findall(0, 'Type', 'figure', 'Tag', 'MM_GUI');
    delete(figs);
    fig = figure('Name', 'Batteriespeicher-Testsystem (MM)', 'Tag', 'MM_GUI', ...
                 'NumberTitle', 'off', 'MenuBar', 'none', 'Units', 'pixels', ...
                 'Position', [40 40 1320 880], 'CloseRequestFcn', @onClose);
    try
        set(fig, 'WindowState', 'maximized');              % ab R2018a
    catch
        set(fig, 'Units', 'normalized', 'OuterPosition', [0 0 1 1]);   % aeltere Versionen
        set(fig, 'Units', 'pixels');
    end

    % Verbindung
    pConn = uipanel(fig, 'Title', 'Verbindung', 'Units', 'normalized', 'Position', [0.005 0.935 0.49 0.06]);
    hCom  = uicontrol(pConn, 'Style', 'popupmenu', 'String', {'-'}, 'Units', 'normalized', 'Position', [0.01 0.15 0.18 0.7]);
    uicontrol(pConn, 'Style', 'pushbutton', 'String', 'Ports suchen', 'Units', 'normalized', ...
              'Position', [0.20 0.1 0.15 0.8], 'Callback', @(~, ~) refreshPorts());
    hConnect = uicontrol(pConn, 'Style', 'pushbutton', 'String', 'Verbinden', 'Units', 'normalized', ...
              'Position', [0.36 0.1 0.15 0.8], 'Callback', @(~, ~) toggleConnection());
    hConnState = uicontrol(pConn, 'Style', 'text', 'String', 'nicht verbunden', 'Units', 'normalized', ...
              'Position', [0.53 0.1 0.20 0.65], 'HorizontalAlignment', 'left', 'FontWeight', 'bold');
    % Betriebsart: Manuell (Bedienung von Hand) / Automatik (Temperaturprofil + EIS)
    hMode = uibuttongroup(pConn, 'BorderType', 'line', 'Units', 'normalized', 'Position', [0.74 0.05 0.255 0.9], ...
              'SelectionChangedFcn', @(~, ~) onModeChanged());
    hModeManual = uicontrol(hMode, 'Style', 'radiobutton', 'String', MODE_MANUAL_TEXT, 'Units', 'normalized', ...
              'Position', [0.04 0.05 0.44 0.9], 'TooltipString', 'Temperaturregelung und EIS-Messung von Hand');
    hModeAuto   = uicontrol(hMode, 'Style', 'radiobutton', 'String', MODE_AUTO_TEXT, 'Units', 'normalized', ...
              'Position', [0.50 0.05 0.49 0.9], 'FontWeight', 'bold', ...
              'TooltipString', 'Temperaturprofil abfahren, bei stabiler Temperatur automatisch EIS messen');
    set(hMode, 'SelectedObject', hModeManual);

    % Zellenuebersicht: je Zelle eine Spalte, darunter BM und PM der Zelle
    pBoards = uipanel(fig, 'Title', 'Zellen (BM + PM)', 'Units', 'normalized', 'Position', [0.005 0.47 0.49 0.46]);
    pGrid = uipanel(pBoards, 'BorderType', 'none', 'Units', 'normalized', 'Position', [0.005 0.10 0.99 0.895]);
    uicontrol(pBoards, 'Style', 'text', 'String', 'BM-Adr.:', 'Units', 'normalized', 'Position', [0.01 0.015 0.08 0.06], 'HorizontalAlignment', 'left');
    hBmAddr = uicontrol(pBoards, 'Style', 'edit', 'String', '', 'Units', 'normalized', 'Position', [0.09 0.015 0.17 0.07], ...
        'TooltipString', 'z. B. 0x11, 0x12 (Reihenfolge = Zelle 1, Zelle 2, ...; 0x10 = BM ohne vergebene Adresse)');
    uicontrol(pBoards, 'Style', 'text', 'String', 'PM-Adr.:', 'Units', 'normalized', 'Position', [0.27 0.015 0.08 0.06], 'HorizontalAlignment', 'left');
    hPmAddr = uicontrol(pBoards, 'Style', 'edit', 'String', '', 'Units', 'normalized', 'Position', [0.35 0.015 0.17 0.07], ...
        'TooltipString', 'z. B. 0x21, 0x22 (Reihenfolge = Zelle 1, Zelle 2, ...; 0x20 = PM ohne vergebene Adresse)');
    hListApply = uicontrol(pBoards, 'Style', 'pushbutton', 'String', 'Liste übernehmen', 'Units', 'normalized', ...
        'Position', [0.53 0.01 0.16 0.08], 'Callback', @(~, ~) applyBoardList());
    hListSave = uicontrol(pBoards, 'Style', 'pushbutton', 'String', 'Im MM speichern', 'Units', 'normalized', ...
        'Position', [0.70 0.01 0.15 0.08], 'Callback', @(~, ~) sendCommand('SAVE'));
    hScan = uicontrol(pBoards, 'Style', 'pushbutton', 'String', 'Bus-Scan', 'Units', 'normalized', ...
        'Position', [0.86 0.01 0.13 0.08], 'Callback', @(~, ~) sendCommand('SCAN'));

    % Temperaturregelung
    pTemp = uipanel(fig, 'Title', 'Temperaturregelung (PM)', 'Units', 'normalized', 'Position', [0.005 0.30 0.49 0.165]);
    uicontrol(pTemp, 'Style', 'text', 'String', 'Zelle:', 'Units', 'normalized', 'Position', [0.01 0.62 0.05 0.25], 'HorizontalAlignment', 'left');
    hPmSelect = uicontrol(pTemp, 'Style', 'popupmenu', 'String', {'alle Zellen'}, 'Units', 'normalized', 'Position', [0.06 0.62 0.15 0.28]);
    uicontrol(pTemp, 'Style', 'text', 'String', 'T Soll [°C]:', 'Units', 'normalized', 'Position', [0.23 0.62 0.11 0.25], 'HorizontalAlignment', 'left');
    hTset = uicontrol(pTemp, 'Style', 'edit', 'String', num2str(DEFAULT_TSET_DEGC), 'Units', 'normalized', 'Position', [0.34 0.62 0.08 0.28]);
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Sollwert setzen', 'Units', 'normalized', 'Position', [0.43 0.62 0.15 0.28], ...
        'Callback', @(~, ~) pmSetpoint());
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Start', 'Units', 'normalized', 'Position', [0.60 0.62 0.12 0.28], ...
        'Callback', @(~, ~) pmCommand('PMSTART'));
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Stopp', 'Units', 'normalized', 'Position', [0.73 0.62 0.12 0.28], ...
        'Callback', @(~, ~) pmCommand('PMSTOP'));
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Fehler löschen', 'Units', 'normalized', 'Position', [0.86 0.62 0.13 0.28], ...
        'Callback', @(~, ~) pmCommand('PMCLR'));
    uicontrol(pTemp, 'Style', 'text', 'String', 'I max [A]:', 'Units', 'normalized', 'Position', [0.01 0.15 0.09 0.25], 'HorizontalAlignment', 'left');
    hIlim = uicontrol(pTemp, 'Style', 'edit', 'String', num2str(DEFAULT_ILIM_A), 'Units', 'normalized', 'Position', [0.10 0.15 0.07 0.28]);
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Setzen', 'Units', 'normalized', 'Position', [0.18 0.15 0.09 0.28], ...
        'Callback', @(~, ~) pmCurrentLimit());
    uicontrol(pTemp, 'Style', 'text', 'String', 'Regelt nach:', 'Units', 'normalized', 'Position', [0.30 0.15 0.11 0.25], 'HorizontalAlignment', 'left');
    hPmSource = uicontrol(pTemp, 'Style', 'popupmenu', 'String', SOURCE_TEXT, 'Value', SOURCE_ITEM_PT1000, ...
        'Units', 'normalized', 'Position', [0.41 0.15 0.26 0.28], 'TooltipString', ...
        sprintf(['Regelgröße des PM: eigener PT1000 oder Tab-Sensor derselben Zelle (BM mit gleicher Nummer).\n' ...
                 'Bei "alle Zellen" bekommt jedes PM den Sensor seiner eigenen Zelle.']));
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Quelle setzen', 'Units', 'normalized', 'Position', [0.68 0.15 0.14 0.28], ...
        'Callback', @(~, ~) pmSourceSet());
    uicontrol(pTemp, 'Style', 'pushbutton', 'String', 'Neu kalibrieren', 'Units', 'normalized', 'Position', [0.83 0.15 0.16 0.28], ...
        'Callback', @(~, ~) pmCommand('PMRECAL'));

    % Automatik: liegt an derselben Stelle wie die Temperaturregelung (nur eines ist sichtbar)
    pAuto = uipanel(fig, 'Title', 'Automatik: Schrittliste (Temperatur, Wartezeit, EIS-Messung, Wiederholen)', 'Units', 'normalized', ...
        'Position', get(pTemp, 'Position'), 'Visible', 'off');
    uicontrol(pAuto, 'Style', 'pushbutton', 'String', 'Schritte bearbeiten ...', 'Units', 'normalized', ...
        'Position', [0.01 0.68 0.18 0.26], 'Callback', @(~, ~) openProfileEditor());
    hAutoSummary = uicontrol(pAuto, 'Style', 'text', 'String', 'keine Schrittliste', 'Units', 'normalized', ...
        'Position', [0.20 0.68 0.62 0.22], 'HorizontalAlignment', 'left');
    uicontrol(pAuto, 'Style', 'pushbutton', 'String', 'Temperaturverlauf', 'Units', 'normalized', ...
        'Position', [0.83 0.68 0.16 0.26], 'Callback', @(~, ~) showPlotView('temp'), 'TooltipString', ...
        sprintf(['Rechts den Temperaturverlauf zeigen: vor dem Start die Vorschau der Schrittliste,\n' ...
                 'danach live Soll, Regeltemperatur des PM und Tab-Sensor.']));
    % Stabilitaetsbedingung: "Aenderung kleiner als <K> K in <min> min" bzw.
    % "Abweichung kleiner als <K> K fuer <min> min", dazu der ausgewertete Sensor
    hAutoStable = uicontrol(pAuto, 'Style', 'popupmenu', 'String', AUTO_STABLE_TEXT, 'Value', AUTO_STABLE_RATE, ...
        'Units', 'normalized', 'Position', [0.01 0.39 0.17 0.25], 'Callback', @(~, ~) onAutoStableChanged(), ...
        'TooltipString', sprintf(['Wann ein Temperaturschritt als erreicht gilt:\n' ...
                                  'Änderung: die Temperatur jeder temperierten Zelle schwankt im Zeitfenster\n' ...
                                  'um weniger als die Grenze (max - min), z. B. < 0,1 K in 10 min.\n' ...
                                  'Abweichung: |T - T Soll| jeder Zelle liegt die Haltezeit lang\n' ...
                                  'ohne Unterbrechung unter der Toleranz.']));
    hAutoTol = uicontrol(pAuto, 'Style', 'edit', 'String', num2str(AUTO_RATE_DEFAULT_K), 'Units', 'normalized', ...
        'Position', [0.19 0.39 0.06 0.25]);
    hAutoTolUnit = uicontrol(pAuto, 'Style', 'text', 'String', AUTO_STABLE_UNIT_TEXT{AUTO_STABLE_RATE}, 'Units', 'normalized', ...
        'Position', [0.255 0.38 0.055 0.22], 'HorizontalAlignment', 'left');
    hAutoHold = uicontrol(pAuto, 'Style', 'edit', 'String', num2str(AUTO_RATE_WINDOW_DEFAULT_MIN), 'Units', 'normalized', ...
        'Position', [0.31 0.39 0.06 0.25]);
    uicontrol(pAuto, 'Style', 'text', 'String', 'min, Sensor:', 'Units', 'normalized', 'Position', [0.375 0.38 0.11 0.22], 'HorizontalAlignment', 'left');
    hAutoCrit = uicontrol(pAuto, 'Style', 'popupmenu', 'String', AUTO_CRITERION_TEXT, 'Value', AUTO_CRITERION_TAB, ...
        'Units', 'normalized', 'Position', [0.49 0.39 0.25 0.25], 'TooltipString', ...
        sprintf(['Welche Temperatur für die Stabilitätsbedingung ausgewertet wird:\n' ...
                 'T Tab = Sensor am Zellableiter (BM), T Ist = Regelgröße des PM']));
    setAutoStableTooltips();
    hAutoHint = uicontrol(pAuto, 'Style', 'text', 'String', 'Temperiert: -', 'Units', 'normalized', ...
        'Position', [0.76 0.38 0.23 0.22], 'HorizontalAlignment', 'left', 'ForegroundColor', [0.4 0.4 0.4], ...
        'TooltipString', sprintf(['Zellen mit einer Vorgabe in einem Temperaturschritt.\n' ...
                                  'Die PMs der übrigen Zellen bleiben unverändert.']));
    hAutoStart = uicontrol(pAuto, 'Style', 'pushbutton', 'String', 'Automatik starten', 'Units', 'normalized', ...
        'Position', [0.01 0.06 0.19 0.27], 'FontWeight', 'bold', 'Callback', @(~, ~) startAuto());
    hAutoStop = uicontrol(pAuto, 'Style', 'pushbutton', 'String', 'Automatik abbrechen', 'Units', 'normalized', ...
        'Position', [0.21 0.06 0.19 0.27], 'Enable', 'off', 'Callback', @(~, ~) onAutoStopPressed());
    hAutoStatus = uicontrol(pAuto, 'Style', 'text', 'String', 'Automatik bereit', 'Units', 'normalized', ...
        'Position', [0.41 0.02 0.58 0.32], 'HorizontalAlignment', 'left', 'FontWeight', 'bold');

    % EIS
    pEis = uipanel(fig, 'Title', 'EIS-Messung (BM)', 'Units', 'normalized', 'Position', [0.005 0.005 0.49 0.29]);
    labelsLeft = {'Messung:', 'Start-Frequenz:', 'Stopp-Frequenz:', 'Amplitude:', 'Signalform:', 'Mittelung:'};
    LABEL_ROW_STEP = 0.13;
    for row = 1:numel(labelsLeft)
        uicontrol(pEis, 'Style', 'text', 'String', labelsLeft{row}, 'Units', 'normalized', ...
            'Position', [0.01 0.86 - (row - 1) * LABEL_ROW_STEP 0.15 0.1], 'HorizontalAlignment', 'left');
    end
    hTarget = uicontrol(pEis, 'Style', 'popupmenu', 'String', {'Zelle 1'}, 'Units', 'normalized', 'Position', [0.16 0.86 0.26 0.11], ...
        'Callback', @(~, ~) updateAutoHint());
    hFstart = uicontrol(pEis, 'Style', 'popupmenu', 'String', FREQ_TEXT, 'Value', DEFAULT_START_INDEX + 1, 'Units', 'normalized', 'Position', [0.16 0.73 0.26 0.11]);
    hFstop  = uicontrol(pEis, 'Style', 'popupmenu', 'String', FREQ_TEXT, 'Value', DEFAULT_STOP_INDEX + 1, 'Units', 'normalized', 'Position', [0.16 0.60 0.26 0.11]);
    hAmp    = uicontrol(pEis, 'Style', 'popupmenu', 'String', AMPLITUDE_TEXT, 'Value', DEFAULT_AMPLITUDE, 'Units', 'normalized', 'Position', [0.16 0.47 0.26 0.11]);
    hWave   = uicontrol(pEis, 'Style', 'popupmenu', 'String', WAVEFORM_TEXT, 'Units', 'normalized', 'Position', [0.16 0.34 0.26 0.11]);
    hAvg    = uicontrol(pEis, 'Style', 'popupmenu', 'String', arrayfun(@num2str, 1:MAX_AVERAGES, 'UniformOutput', false), ...
                        'Units', 'normalized', 'Position', [0.16 0.21 0.26 0.11]);
    labelsRight = {'Zielordner:', 'Dateiname:', 'Kommentar:', 'Messdauer:'};
    for row = 1:numel(labelsRight)
        uicontrol(pEis, 'Style', 'text', 'String', labelsRight{row}, 'Units', 'normalized', ...
            'Position', [0.45 0.86 - (row - 1) * LABEL_ROW_STEP 0.11 0.1], 'HorizontalAlignment', 'left');
    end
    hFolder   = uicontrol(pEis, 'Style', 'edit', 'String', dataFolder, 'Units', 'normalized', 'Position', [0.56 0.87 0.36 0.1]);
    hFolderBtn = uicontrol(pEis, 'Style', 'pushbutton', 'String', '...', 'Units', 'normalized', 'Position', [0.93 0.87 0.06 0.1], ...
        'Callback', @(~, ~) chooseFolder());
    hFilename = uicontrol(pEis, 'Style', 'edit', 'String', 'Messung', 'Units', 'normalized', 'Position', [0.56 0.74 0.43 0.1]);
    hComment  = uicontrol(pEis, 'Style', 'edit', 'String', '', 'Units', 'normalized', 'Position', [0.56 0.61 0.43 0.1]);
    set(hFilename, 'TooltipString', 'Zellnamen: in der Zellenübersicht oben eintragen');
    hMeasTime = uicontrol(pEis, 'Style', 'popupmenu', 'String', MEAS_TIME_TEXT, 'Value', DEFAULT_MEAS_TIME, ...
        'Units', 'normalized', 'Position', [0.56 0.47 0.2 0.11], 'TooltipString', ...
        sprintf(['Messdauer je Einzelmessung und Frequenz.\nUnterhalb von ca. 60 Hz verlängert der TLE9010 ' ...
                 'die Messung automatisch auf mindestens 3 Perioden.\nDie Datenblatt-Genauigkeit gilt ab 50 ms.']));
    hPrecond = uicontrol(pEis, 'Style', 'checkbox', 'String', PRECOND_TEXT, 'Value', PRECOND_DEFAULT, ...
        'Units', 'normalized', 'Position', [0.77 0.48 0.22 0.09], 'TooltipString', ...
        sprintf(['Direkt vor der Messung jedes Ziels (Zelle bzw. Stack) läuft in derselben\n' ...
                 'Schaltkonfiguration ein voller Sweep über alle Frequenzen (Mittelung 2, 50 ms,\n' ...
                 'Amplitude und Signalform wie die Messung). Der Gleichanteil der Anregung stellt\n' ...
                 'den Arbeitspunkt der Zelle ein (sonst ist die erste Messung nach einer Pause\n' ...
                 'im ohmschen Anteil ca. 0,8 %% niedriger). Die Vorlaufdaten werden im Unterordner\n' ...
                 '<Dateiname>_Vorlauf des Messauftrags gespeichert. Benötigt MM-Firmware mit Vorlauf.']));
    hCellRail = uicontrol(pEis, 'Style', 'checkbox', 'String', CELL_RAIL_TEXT, 'Value', 0, ...
        'Units', 'normalized', 'Position', [0.45 0.37 0.54 0.09], 'TooltipString', ...
        sprintf(['Testmodus, nur im Modus Manuell:\n' ...
                 'Einzelzellen werden NICHT vom Stack getrennt, die MOSFETs werden wie bei der\n' ...
                 'Stackmessung geschaltet: an der Rail sind die Zellen, die in der Zellenübersicht\n' ...
                 'bei "Stackmessung: an Rail" angehakt sind (Spannungsdifferenz max. 50 mV).\n' ...
                 'Die gemessene Zelle muss angehakt sein; sie darf auch allein angehakt sein,\n' ...
                 'z. B. um sie während der Messung über die Rail zu laden\n' ...
                 '(jedes BM trennt die Zelle bei |I| >= "Überstromgrenze Rail" in der Zellenübersicht).\n' ...
                 'Sind weitere Zellen angehakt, fließt ein Teil des Anregungsstroms in diese.\n' ...
                 'Bei "alle Zellen" / "alle Zellen + Stack" müssen alle Zellen angehakt sein.\n' ...
                 'Dateiname mit Zusatz "_Rail".']));
    hStart = uicontrol(pEis, 'Style', 'pushbutton', 'String', 'Messung starten', 'Units', 'normalized', 'Position', [0.45 0.22 0.26 0.14], ...
        'FontWeight', 'bold', 'Callback', @(~, ~) startEis());
    hAbort = uicontrol(pEis, 'Style', 'pushbutton', 'String', 'Abbrechen', 'Units', 'normalized', 'Position', [0.73 0.22 0.26 0.14], ...
        'Enable', 'off', 'Callback', @(~, ~) onEisAbortPressed());
    % Intervallmessung (nur Manuell): Messung von Start zu Start alle <Wert> <Einheit>, <Anzahl>-mal
    % (0 = bis Abbrechen)
    hIntEnable = uicontrol(pEis, 'Style', 'checkbox', 'String', 'Intervall alle', 'Value', 0, 'Units', 'normalized', ...
        'Position', [0.45 0.145 0.13 0.07], 'TooltipString', ...
        sprintf(['Nur im Modus Manuell: "Messung starten" misst wiederholt in festen Zeitabständen\n' ...
                 '(von Start zu Start; dauert eine Messung länger, folgt die nächste direkt danach).\n' ...
                 'Intervall 0 = Dauermessung: die nächste Messung startet direkt nach der vorigen.\n' ...
                 'Einheit des Intervalls: ms, s, min oder h (Startzeit auf 0,1 s genau).\n' ...
                 'Alle Messungen landen in einem Ordner <Dateiname>_Intervall_<Zeit> bzw. _Dauermessung_<Zeit>.\n' ...
                 '"Abbrechen" beendet die Reihe.']));
    uicontrol(pEis, 'Style', 'text', 'String', 'Vorlauf (Reihe):', 'Units', 'normalized', ...
        'Position', [0.01 0.145 0.15 0.06], 'HorizontalAlignment', 'left');
    hPrecondMode = uicontrol(pEis, 'Style', 'popupmenu', 'String', PRECOND_MODE_TEXT, 'Value', PRECOND_MODE_DEFAULT, ...
        'Units', 'normalized', 'Position', [0.16 0.145 0.26 0.07], 'TooltipString', ...
        sprintf(['Vorlaufmessung bei einer Intervall-/Dauermessung (nur mit Haken "Vorlaufmessung"):\n' ...
                 'vor jeder Messung: Vorlauf vor jeder Messung der Reihe.\n' ...
                 'nur vor der ersten: Vorlauf nur vor der ersten Messung.\n' ...
                 'automatisch: die erste Messung läuft mit Vorlauf und misst dessen Dauer t_V und die\n' ...
                 'Messdauer t_M. Passen t_V + t_M + %g s ins Intervall und ruht die Zelle zwischen zwei\n' ...
                 'Messungen länger als %g s, folgt vor jeder Messung ein Vorlauf, sonst keiner mehr.\n' ...
                 'Ein Vorlauf startet jeweils so früh, dass die Messung selbst im Intervall beginnt.'], ...
                INTERVAL_TIMING_RESERVE_S, INTERVAL_REST_MAX_S));
    hIntValue = uicontrol(pEis, 'Style', 'edit', 'String', num2str(INTERVAL_DEFAULT_VALUE), 'Units', 'normalized', ...
        'Position', [0.58 0.145 0.055 0.07], 'TooltipString', 'Intervall in der gewählten Einheit, 0 = Dauermessung');
    hIntUnit = uicontrol(pEis, 'Style', 'popupmenu', 'String', INTERVAL_UNITS, 'Value', INTERVAL_DEFAULT_UNIT, ...
        'Units', 'normalized', 'Position', [0.64 0.145 0.07 0.07], 'TooltipString', 'Einheit des Intervalls');
    uicontrol(pEis, 'Style', 'text', 'String', 'Anzahl:', 'Units', 'normalized', ...
        'Position', [0.715 0.145 0.06 0.06], 'HorizontalAlignment', 'left');
    hIntCount = uicontrol(pEis, 'Style', 'edit', 'String', num2str(INTERVAL_COUNT_ENDLESS), 'Units', 'normalized', ...
        'Position', [0.775 0.145 0.05 0.07], 'TooltipString', 'Zahl der Messungen, 0 = bis "Abbrechen"');
    hIntFile = uicontrol(pEis, 'Style', 'popupmenu', 'String', INTERVAL_FILE_TEXT, 'Value', INTERVAL_FILE_DEFAULT, ...
        'Units', 'normalized', 'Position', [0.83 0.145 0.165 0.07], 'TooltipString', ...
        sprintf(['Speicherung der Messreihe:\n' ...
                 'Datei je Messung: eigene Datei (und Unterordner) für jede Messung.\n' ...
                 'Gesamtdatei: je Ziel eine Datei <Dateiname>_<Ziel>_Gesamt.txt im Ordner der Reihe,\n' ...
                 'jede Messung wird angehängt (je Frequenz eine Zeile mit Nr, Zeit, t, f, Re, Im,\n' ...
                 'Zellspannung, Tab- und PM-Temperatur); Vorlauf in *_Vorlauf_Gesamt.txt.']));
    hProgress = uicontrol(pEis, 'Style', 'text', 'String', 'keine Messung aktiv', 'Units', 'normalized', ...
        'Position', [0.01 0.02 0.98 0.12], 'HorizontalAlignment', 'left', 'FontWeight', 'bold');

    % Nyquist-Plot und Log
    % rechter Diagrammbereich: Nyquist-Plot oder Temperaturverlauf (je ein Panel, eines sichtbar)
    pNyquist = uipanel(fig, 'BorderType', 'none', 'Units', 'normalized', 'Position', PLOT_AREA_POS);
    ax = axes(pNyquist, 'Units', 'normalized', 'Position', PLOT_AXES_POS_IN_AREA);
    grid(ax, 'on'); hold(ax, 'on'); axis(ax, 'equal');
    xlabel(ax, 'Re(Z) [m\Omega]'); ylabel(ax, '-Im(Z) [m\Omega]'); title(ax, 'Nyquist');
    pTempView = uipanel(fig, 'BorderType', 'none', 'Units', 'normalized', 'Position', PLOT_AREA_POS, 'Visible', 'off');
    axT = axes(pTempView, 'Units', 'normalized', 'Position', PLOT_AXES_POS_IN_AREA);
    hViewNyquist = uicontrol(fig, 'Style', 'togglebutton', 'String', 'Nyquist', 'Value', 1, 'Units', 'normalized', ...
        'Position', [0.55 0.962 0.08 0.032], 'Callback', @(~, ~) showPlotView('nyquist'));
    hTempLog = uicontrol(fig, 'Style', 'checkbox', 'String', 'Temperaturen loggen', 'Value', TEMP_LOG_DEFAULT, ...
        'Units', 'normalized', 'Position', [0.75 0.962 0.13 0.032], 'Callback', @(~, ~) tempLogFlush(), ...
        'TooltipString', sprintf(['Jede Sekunde eine Zeile mit Zeitstempel: EIS läuft (0/1) und je Zelle T Soll\n' ...
            '(NaN = Regelung aus), T Ist (PM-Regelgröße) und T Tab (BM).\n' ...
            'Datei: <Zielordner>\\%s\\%s<Datum>.txt, neue Datei je Tag (und bei anderer Zellenzahl).\n' ...
            'Zum Abgleich mit den EIS-Messdaten (Startzeit im Kopf jeder EIS-Datei).'], TEMP_LOG_SUBFOLDER, TEMP_LOG_PREFIX));
    hViewTemp = uicontrol(fig, 'Style', 'togglebutton', 'String', 'Temperaturverlauf', 'Value', 0, 'Units', 'normalized', ...
        'Position', [0.635 0.962 0.11 0.032], 'Callback', @(~, ~) showPlotView('temp'), 'TooltipString', ...
        'In der Automatik wechselt die Anzeige selbst: während einer EIS-Messung Nyquist, sonst Temperaturverlauf');
    uicontrol(fig, 'Style', 'pushbutton', 'String', 'Diagramm speichern', 'Units', 'normalized', ...
        'Position', [0.885 0.962 0.105 0.032], 'TooltipString', 'angezeigtes Diagramm als PNG, PDF oder MATLAB-Figure speichern', ...
        'Callback', @(~, ~) saveNyquist());
    % Schaubild Verschaltung: Rail +/-, je Zelle Schalter CONNECT_Z und Zelle
    pTopo = uipanel(fig, 'Title', 'Verschaltung (CONNECT_Z)', 'Units', 'normalized', 'Position', TOPO_PANEL_POS);
    hTopo = axes(pTopo, 'Units', 'normalized', 'Position', [0 0 1 1], 'XLim', [0 1], 'YLim', [0 1], ...
                 'Visible', 'off', 'HitTest', 'off');
    hold(hTopo, 'on');
    topoSignature = '';
    railState = [NaN NaN];                         % [Balancing ein, Maske] aus der MM-Zeile von STAT
    hLog = uicontrol(fig, 'Style', 'listbox', 'Units', 'normalized', 'Position', LOG_POS, ...
        'FontName', 'Consolas', 'FontSize', 8, 'Max', 2, 'Min', 0, 'String', {});

    % waehrend der Automatik gesperrt: alles, was den laufenden Ablauf veraendern wuerde
    autoLockHandles = [hModeManual, hModeAuto, hBmAddr, hPmAddr, hListApply, hListSave, hScan, ...
                       hTarget, hFstart, hFstop, hAmp, hWave, hAvg, hMeasTime, hFolder, hFolderBtn, ...
                       hFilename, hComment, hPrecond, hAutoStable, hAutoTol, hAutoHold, hAutoCrit, hPrecondMode];
    autoTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', AUTO_TICK_S, 'BusyMode', 'drop', ...
                      'TimerFcn', @(~, ~) autoTick());
    % waehrend einer Intervallmessung gesperrt: Einstellungen der Messreihe und die Betriebsart
    intervalLockHandles = [hModeManual, hModeAuto, hBmAddr, hPmAddr, hListApply, hListSave, hScan, ...
                           hTarget, hFstart, hFstop, hAmp, hWave, hAvg, hMeasTime, hFolder, hFolderBtn, ...
                           hFilename, hComment, hPrecond, hCellRail, hIntEnable, hIntValue, hIntUnit, hIntCount, ...
                           hIntFile, hPrecondMode];
    intervalTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', INTERVAL_TICK_S, 'BusyMode', 'drop', ...
                          'TimerFcn', @(~, ~) intervalTick());

    refreshPorts();
    setConnectedUi(false);
    logMsg('GUI gestartet');

    %% =========================================================================
    %  Verbindung
    %  =========================================================================
    function refreshPorts()
        ports = serialportlist("available");
        if isempty(ports)
            ports = "-";
        end
        set(hCom, 'String', cellstr(ports), 'Value', 1);
    end

    function toggleConnection()
        if isempty(device)
            connect();
        else
            if ~confirmAutoStop('Trennen')
                return;
            end
            disconnect();
        end
    end

    % Laeuft die Automatik, nachfragen; bei Zustimmung wird sie abgebrochen (Temperaturregelung aus).
    % Rueckgabe false: Benutzer will die Automatik weiterlaufen lassen.
    function ok = confirmAutoStop(action)
        ok = true;
        if ~autoRunning()
            return;
        end
        answer = questdlg(sprintf(['Die Automatik läuft. Bei "%s" wird sie abgebrochen. Die PMs werden auf %g °C ' ...
                                   'gesetzt und regeln selbständig weiter - danach bitte von Hand ausschalten.'], ...
                                  action, AUTO_END_TEMP_DEGC), ...
                          'Automatik läuft', action, 'Weiterlaufen lassen', 'Weiterlaufen lassen');
        ok = strcmp(answer, action);
        if ok
            autoStop(sprintf('Abbruch durch "%s"', action), 'handover');
        end
    end

    function connect()
        ports = get(hCom, 'String');
        port = ports{get(hCom, 'Value')};
        if strcmp(port, '-')
            logMsg('kein COM-Port gefunden');
            return;
        end
        try
            device = serialport(port, BAUD_RATE, 'Timeout', SERIAL_TIMEOUT_S);
            configureTerminator(device, "LF");
            flush(device);
            configureCallback(device, "terminator", @onSerialLine);
        catch ex
            device = [];
            logMsg(['Verbindung fehlgeschlagen: ' ex.message]);
            return;
        end
        logMsg(['verbunden mit ' port]);
        setConnectedUi(true);
        sendCommand('HELLO');
        sendCommand('CFG?');
        statTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', STAT_PERIOD_S, ...
                          'BusyMode', 'drop', 'TimerFcn', @(~, ~) sendCommand('STAT', false));
        start(statTimer);
    end

    function disconnect()
        tempLogFlush();                              % gesammelte Log-Zeilen nicht verlieren
        intervalFinish(sprintf('%s beendet (Verbindung getrennt) nach %d Messung(en)', intervalSeriesText(), ...
                               intervalDoneCount()));
        if ~isempty(statTimer) && isvalid(statTimer)
            stop(statTimer);
            delete(statTimer);
        end
        statTimer = [];
        if ~isempty(device)
            configureCallback(device, "off");
            delete(device);
        end
        device = [];
        setConnectedUi(false);
        bmLast = BM_LAST_EMPTY;                    % Schaltzustand unbekannt
        railState = [NaN NaN];
        drawTopology();
        logMsg('Verbindung getrennt');
    end

    function setConnectedUi(connected)
        if connected
            set(hConnect, 'String', 'Trennen');
            set(hConnState, 'String', 'verbunden');
        else
            set(hConnect, 'String', 'Verbinden');
            set(hConnState, 'String', 'nicht verbunden');
        end
    end

    function onClose(~, ~)
        if ~confirmAutoStop('Schließen')
            return;
        end
        disconnect();
        if ~isempty(autoTimer) && isvalid(autoTimer)
            stop(autoTimer);
            delete(autoTimer);
        end
        if ~isempty(intervalTimer) && isvalid(intervalTimer)
            stop(intervalTimer);
            delete(intervalTimer);
        end
        if ~isempty(profileEdit.fig) && isvalid(profileEdit.fig)
            delete(profileEdit.fig);
        end
        delete(fig);
    end

    function sendCommand(cmd, logIt)
        if nargin < 2
            logIt = true;
        end
        if isempty(device)
            if logIt
                logMsg('nicht verbunden');
            end
            return;
        end
        writeline(device, cmd);
        if logIt
            logMsg(['>>> ' cmd]);
        end
    end

    %% =========================================================================
    %  Empfang: jede Zeile des MM
    %  =========================================================================
    function onSerialLine(src, ~)
        try
            rxLine = strtrim(readline(src));
        catch
            return;
        end
        if strlength(rxLine) == 0
            return;
        end
        f = split(rxLine, ';');
        try
            switch f(1)
                case "BM",       onBmStatus(f);
                case "PM",       onPmStatus(f);
                case "MM",       onMmStatus(f);
                case "CFG",      onConfig(f);
                case "EISBEGIN", onEisBegin(f);
                case "EISCELL",  onEisCell(f);
                case "PROG",     onEisProgress(f);
                case "PREPROG",  onPrecondProgress(f);
                case "PRERES",   onPrecondResult(f);
                case "PREEND",   onPrecondEnd(f);
                case "RES",      onEisResult(f);
                case "EISEND",   onEisEnd(f);
                case "EISDONE",  onEisDone(f);
                case "WARN",     onWarning(f);
                case "ERR",      onErrorReply(f, rxLine);
                case "OK"
                    if f(2) ~= "STAT"          % zyklische Abfrage nicht protokollieren
                        logMsg(['<<< ' char(rxLine)]);
                    else
                        drawTopology();        % alle BM-Zeilen dieser Abfrage sind da
                        manualRecord();        % Temperaturverlauf (letzte 60 min), auch waehrend der Automatik
                        if strcmp(plotView, 'temp') && ~autoRunning() && (isnat(tempPlotLast) || ...
                                seconds(datetime('now') - tempPlotLast) >= AUTO_PLOT_PERIOD_S)
                            tempPlotUpdate();  % in der Automatik zeichnet autoTick
                        end
                    end
                otherwise
                    logMsg(['<<< ' char(rxLine)]);
            end
        catch ex
            logMsg(['Fehler bei Zeile "' char(rxLine) '": ' ex.message]);
        end
    end

    function onBmStatus(f)
        % BM;k;addr;online;status;err;u_mV;i_mA;t_cdegC;numEis;progress;connectZ;imax_mA
        k = str2double(f(2));
        if k > numCells
            return;                                % Uebersicht noch nicht aufgebaut
        end
        status = str2double(f(5));  err = str2double(f(6));
        online = str2double(f(4)) == 1;
        bmLast(k).u = str2double(f(7));
        bmLast(k).t = str2double(f(9)) / CENTI;
        bmLast(k).online = online;
        bmLast(k).tValid = online && bitand(status, BM_ST_TEMP_VALID) ~= 0;
        bmLast(k).time   = datetime('now');
        bmLast(k).conz      = str2double(f(12));
        bmLast(k).eisActive = online && str2double(f(11)) ~= PROGRESS_IDLE;
        bmLast(k).numEis    = str2double(f(10));
        [stateText, stateColor] = bmState(online, status, err, str2double(f(11)));
        setGrid('bmState', k, stateText, stateColor);
        if ~online
            setGrid({'u', 'i', 'tTab', 'eis', 'conz'}, k, '-');
            return;
        end
        tText = 'ungültig';
        if bitand(status, BM_ST_TEMP_VALID)
            tText = sprintf('%.2f', bmLast(k).t);
        end
        eisText = sprintf('%d', str2double(f(10)));
        if str2double(f(10)) >= BM_NUM_EIS_WITH_STACK
            eisText = [eisText ' (Zelle + Stack)'];
        end
        setGrid('u',    k, sprintf('%d', bmLast(k).u));
        setGrid('i',    k, sprintf('%d', str2double(f(8))));
        setGrid('tTab', k, tText);
        setGrid('eis',  k, eisText);
        setGrid('conz', k, onOffText(str2double(f(12)) == 1));
        checkRailLimit(k, f);
    end

    function onPmStatus(f)
        % PM;k;addr;online;status;err;tset;tact;tpt;i_mA;duty;ilim;src
        k = str2double(f(2));
        if k > numCells
            return;                                % Uebersicht noch nicht aufgebaut
        end
        status = str2double(f(5));  err = str2double(f(6));
        online = str2double(f(4)) == 1;
        src = str2double(f(13));
        pmLast(k).tSet = str2double(f(7)) / CENTI;
        pmLast(k).tAct = str2double(f(8)) / CENTI;
        pmLast(k).tPt  = str2double(f(9)) / CENTI;
        pmLast(k).online = online;
        pmLast(k).error  = bitand(status, PM_ST_ERROR) ~= 0;
        pmLast(k).running = bitand(status, PM_ST_RUNNING) ~= 0;
        pmLast(k).time   = datetime('now');
        [stateText, stateColor] = pmState(online, status, err);
        setGrid('pmState', k, stateText, stateColor);
        setGrid('src', k, sourceText(src, k));
        if ~online
            setGrid({'tSet', 'tAct', 'tPt', 'iPm', 'duty', 'ilim'}, k, '-');
            return;
        end
        setGrid('tSet', k, sprintf('%.2f', pmLast(k).tSet));
        setGrid('tAct', k, sprintf('%.2f', pmLast(k).tAct));
        setGrid('tPt',  k, sprintf('%.2f', pmLast(k).tPt));
        setGrid('iPm',  k, sprintf('%.2f', str2double(f(10)) / MILLI));
        setGrid('duty', k, sprintf('%.1f', str2double(f(11)) / PERMILLE_PER_PERCENT));
        setGrid('ilim', k, sprintf('%.2f', str2double(f(12)) / MILLI));
    end

    function onErrorReply(f, rxLine)
        % ERR;<Befehl>;<Grund> - Ablehnung eines Befehls durch das MM
        logMsg(['<<< ' char(rxLine)]);
        if numel(f) >= 2 && f(2) == "EIS"
            reason = '';
            if numel(f) >= 3
                reason = char(f(3));
            end
            autoOnEisRejected(reason);
            intervalOnDone(false);
        end
    end

    function onWarning(f)
        % WARN;NOADDR;BM|PM;addr  - wird nur protokolliert; der Hinweisdialog kommt aus
        % der STAT-Zeile des MM (onMmStatus), damit er auch nach dem Verbinden erscheint
        logMsg(['<<< ' strjoin(cellstr(f), ';')]);
    end

    function onMmStatus(f)
        % MM;eisBusy;i2cErrors;bmOnDefaultAddr;pmOnDefaultAddr;rail;railMask
        if numel(f) >= MM_FIELD_NOADDR_PM
            nowNoAddr = [str2double(f(MM_FIELD_NOADDR_BM)), str2double(f(MM_FIELD_NOADDR_PM))] == 1;
            types = {'BM', 'PM'};  defaults = {'0x10', '0x20'};  examples = {'0x11', '0x21'};
            for k = find(nowNoAddr & ~noAddr)
                msg = sprintf(['Ein %s antwortet auf der Standardadresse %s - ihm wurde noch keine Adresse ' ...
                               'vergeben. Zuerst über die Konsole des Boards eine eigene Adresse setzen ' ...
                               '(z. B. "addr %s"), erst dann kann es genutzt werden.'], ...
                               types{k}, defaults{k}, examples{k});
                logMsg(['Hinweis: ' msg]);
                warndlg(msg, 'Board ohne Adresse');
            end
            noAddr = nowNoAddr;
        end
        updateEisButtons(str2double(f(2)) == 1);
        if numel(f) >= MM_FIELD_RAIL_MASK
            railState = [str2double(f(MM_FIELD_RAIL_MASK - 1)), str2double(f(MM_FIELD_RAIL_MASK))];
        end
        checkBalance(f);
    end

    % Schaubild Verschaltung: Rail + oben, Rail - unten, je Zelle ein Zweig mit Schalter
    % (CONNECT_Z) und Zelle. Gruen = an der Rail, grau = getrennt, hellgrau gestrichelt = offline /
    % unbekannt, "EIS" = auf diesem BM laeuft eine Messung. Vereinfacht: nur ein Schalter je Zweig
    % gezeichnet. Neu gezeichnet nur, wenn sich etwas aendert (nach jeder STAT-Abfrage geprueft).
    function drawTopology()
        if ~isvalid(hTopo)
            return;
        end
        n = numel(cfg.bmAddr);
        state = nan(n, 4);                         % [online, conz, eisActive, numEis]
        for k = 1:min(n, numel(bmLast))
            b = bmLast(k);
            if isfield(b, 'conz') && ~isempty(b.conz) && ~isempty(b.online)
                state(k, :) = [b.online, b.conz, b.eisActive, b.numEis];
            end
        end
        sig = sprintf('%d|%s|%s|%s', n, mat2str(state), mat2str(railState), strjoin(cellNames(1:min(n, numel(cellNames))), ','));
        if strcmp(sig, topoSignature)
            return;
        end
        topoSignature = sig;
        cla(hTopo);
        if n == 0
            text(hTopo, 0.5, 0.5, 'keine BMs in der Boardliste', 'HorizontalAlignment', 'center', 'FontSize', TOPO_FONT);
            return;
        end
        line(hTopo, [TOPO_X_LEFT TOPO_X_RIGHT], TOPO_Y_RAIL_PLUS * [1 1], 'Color', TOPO_COLOR_RAIL, 'LineWidth', TOPO_PLATE_W);
        line(hTopo, [TOPO_X_LEFT TOPO_X_RIGHT], TOPO_Y_RAIL_MINUS * [1 1], 'Color', TOPO_COLOR_RAIL, 'LineWidth', TOPO_PLATE_W);
        text(hTopo, 0.01, TOPO_Y_RAIL_PLUS, 'Rail +', 'FontSize', TOPO_FONT, 'FontWeight', 'bold');
        text(hTopo, 0.01, TOPO_Y_RAIL_MINUS, 'Rail −', 'FontSize', TOPO_FONT, 'FontWeight', 'bold');
        pitch = (TOPO_X_RIGHT - TOPO_X_LEFT) / n;
        onRail = [];
        for k = 1:n
            x = TOPO_X_LEFT + (k - 0.5) * pitch;
            online = state(k, 1) == 1;
            closed = online && state(k, 2) == 1;
            if ~online
                col = TOPO_COLOR_UNKNOWN;  style = '--';
            elseif closed
                col = TOPO_COLOR_ON;       style = '-';
                onRail(end + 1) = k; %#ok<AGROW>
            else
                col = TOPO_COLOR_OFF;      style = '-';
            end
            lw = {'Color', col, 'LineStyle', style, 'LineWidth', TOPO_LINE_W};
            % Rail + -> fester Kontakt, Schalter, Zelle, Rail -
            line(hTopo, [x x], [TOPO_Y_RAIL_PLUS TOPO_Y_SWITCH_TOP], lw{:});
            if closed
                line(hTopo, [x x], [TOPO_Y_SWITCH_TOP TOPO_Y_SWITCH_BOTTOM], lw{:});
            else
                line(hTopo, [x + TOPO_SWITCH_OPEN_DX x], [TOPO_Y_SWITCH_TOP TOPO_Y_SWITCH_BOTTOM], lw{:});
            end
            plot(hTopo, x, TOPO_Y_SWITCH_TOP, 'o', 'Color', col, 'MarkerSize', 3, 'MarkerFaceColor', col);
            line(hTopo, [x x], [TOPO_Y_SWITCH_BOTTOM TOPO_Y_CELL_PLUS], lw{:});
            line(hTopo, x + TOPO_CELL_HALF_W * [-1 1], TOPO_Y_CELL_PLUS * [1 1], 'Color', col, 'LineWidth', TOPO_LINE_W);
            line(hTopo, x + TOPO_CELL_HALF_W / 2 * [-1 1], TOPO_Y_CELL_MINUS * [1 1], 'Color', col, 'LineWidth', TOPO_PLATE_W);
            line(hTopo, [x x], [TOPO_Y_CELL_MINUS TOPO_Y_RAIL_MINUS], lw{:});
            name = sprintf('Zelle %d', k);
            if k <= numel(cellNames)
                name = sprintf('%s\n%s', name, cellNames(k));
            end
            text(hTopo, x + TOPO_CELL_HALF_W * 1.4, (TOPO_Y_CELL_PLUS + TOPO_Y_CELL_MINUS) / 2, name, ...
                 'FontSize', TOPO_FONT, 'Interpreter', 'none', 'Color', col);
            if ~online
                text(hTopo, x + TOPO_SWITCH_OPEN_DX * 1.3, TOPO_Y_SWITCH_TOP, 'offline', 'FontSize', TOPO_FONT, 'Color', col);
            end
            if online && state(k, 3) == 1
                text(hTopo, x - TOPO_CELL_HALF_W * 1.4, (TOPO_Y_CELL_PLUS + TOPO_Y_CELL_MINUS) / 2, 'EIS', ...
                     'FontSize', TOPO_FONT, 'FontWeight', 'bold', 'Color', TOPO_COLOR_EIS, 'HorizontalAlignment', 'right');
            end
            if online && state(k, 4) >= BM_NUM_EIS_WITH_STACK
                text(hTopo, x, (1 + TOPO_Y_RAIL_PLUS) / 2, 'Stack-Chip', 'FontSize', TOPO_FONT - 1, ...
                     'HorizontalAlignment', 'center', 'Color', TOPO_COLOR_OFF, 'FontAngle', 'italic');
            end
        end
        % Zusammenfassung unten
        if isempty(onRail)
            summary = 'alle Zellen getrennt';
        elseif numel(onRail) == 1
            summary = sprintf('an der Rail: Zelle %d', onRail);
        else
            summary = sprintf('parallel an der Rail: Zelle %s', strjoin(arrayfun(@num2str, onRail, 'UniformOutput', false), ', '));
        end
        if ~isnan(railState(1))
            summary = sprintf('%s   |   Balancing %s', summary, onOffText(railState(1) == 1));
        end
        text(hTopo, TOPO_X_LEFT, TOPO_Y_RAIL_MINUS / 2 - 0.02, summary, 'FontSize', TOPO_FONT, 'Interpreter', 'none');
    end

    % Start/Abbrechen der manuellen EIS-Messung: nur im Modus Manuell bedienbar
    function updateEisButtons(busy)
        mmBusy = busy;
        manual = ~isAutoMode();
        set(hStart, 'Enable', onOff(manual && ~busy && ~intervalRun.active));
        set(hAbort, 'Enable', onOff(manual && (busy || intervalRun.active)));
    end

    function onConfig(f)
        % CFG;BM;n;addr...  CFG;PM;n;addr...  CFG;SRC;src...
        switch f(2)
            case "BM"
                cfg.bmAddr = cellstr(f(4:end));
                set(hBmAddr, 'String', strjoin(cfg.bmAddr, ', '));
                bmLast = BM_LAST_EMPTY;
            case "PM"
                cfg.pmAddr = cellstr(f(4:end));
                set(hPmAddr, 'String', strjoin(cfg.pmAddr, ', '));
                pmLast = PM_LAST_EMPTY;
            case "SRC"                                 % letzte Zeile der Antwort auf CFG?
                cfg.pmSource = str2double(f(3:end));
                buildCellGrid();
                drawTopology();
                updateSelectionLists();
                resizeProgram();
        end
    end

    %% =========================================================================
    %  Zellenuebersicht
    %  =========================================================================
    % Aufbau (eine Spalte je Zelle, Zelle k = BM k + PM k):
    %
    %                  | Zelle 1     | Zelle 2     |
    %   Zellname       | [Zelle_A ]  | [Zelle_B ]  |   <- editierbar
    %   BM - EIS-Messung ---------------------------
    %   Adresse        | 0x10        | 0x11        |
    %   ...
    %   PM - Temperaturregelung --------------------
    %   ...
    % Jedes Feld ist ein Kaestchen mit Rahmen, so ergeben sich die Trennlinien.
    function buildCellGrid()
        delete(get(pGrid, 'Children'));
        gridH = struct();
        numCells = max(numel(cfg.bmAddr), numel(cfg.pmAddr));
        stackSel(end + 1:numel(cfg.bmAddr)) = true;     % neue Zellen: standardmaessig verbunden
        railLimitA(end + 1:numel(cfg.bmAddr)) = RAIL_LIMIT_DEFAULT_A;
        railLimitSent(end + 1:numel(cfg.bmAddr)) = NaT;
        balanceSel(end + 1:numel(cfg.bmAddr)) = true;   % neue Zellen: im Balancing
        for k = numel(cellNames) + 1:numCells
            cellNames(k) = string(sprintf('Zelle_%c', FIRST_CELL_LETTER + k - 1));
        end

        numRows   = size(GRID_ROWS, 1) + 1;              % + Kopfzeile
        rowHeight = 1 / numRows;
        colWidth  = (1 - GRID_LABEL_WIDTH) / max(numCells, 1);
        rowY      = @(r) 1 - r * rowHeight;              % r = 1: Kopfzeile

        gridBox(pGrid, 'text', '', [0 rowY(1) GRID_LABEL_WIDTH rowHeight], COLOR_HEADER, 'bold');
        for k = 1:numCells
            gridBox(pGrid, 'text', sprintf('Zelle %d', k), ...
                [GRID_LABEL_WIDTH + (k - 1) * colWidth, rowY(1), colWidth, rowHeight], COLOR_HEADER, 'bold');
        end

        for r = 1:size(GRID_ROWS, 1)
            key = GRID_ROWS{r, 1};
            y = rowY(r + 1);
            if key(1) == '#'                             % Abschnitt BM / PM ueber die ganze Breite
                gridBox(pGrid, 'text', GRID_ROWS{r, 2}, [0 y 1 rowHeight], COLOR_SECTION, 'bold');
                continue;
            end
            gridBox(pGrid, 'label', GRID_ROWS{r, 2}, [0 y GRID_LABEL_WIDTH rowHeight], COLOR_LABEL, 'normal');
            h = gobjects(1, numCells);
            for k = 1:numCells
                pos = [GRID_LABEL_WIDTH + (k - 1) * colWidth, y, colWidth, rowHeight];
                if strcmp(key, 'name')
                    h(k) = uicontrol(pGrid, 'Style', 'edit', 'String', char(cellNames(k)), ...
                        'Units', 'normalized', 'Position', pos, 'FontSize', GRID_FONT_SIZE, ...
                        'TooltipString', 'Name der Zelle (für Log und Ergebnisdatei)', ...
                        'Callback', @(src, ~) onCellNameEdited(k, src));
                elseif strcmp(key, 'railLimit') && k <= numel(cfg.bmAddr)
                    h(k) = uicontrol(pGrid, 'Style', 'edit', 'String', sprintf('%.2f', railLimitA(k)), ...
                        'Units', 'normalized', 'Position', pos, 'FontSize', GRID_FONT_SIZE, ...
                        'BackgroundColor', COLOR_VALUE, 'TooltipString', railLimitTooltip(k, NaN), ...
                        'Callback', @(src, ~) onRailLimitEdited(k, src));
                elseif strcmp(key, 'balance') && k <= numel(cfg.bmAddr)
                    h(k) = uicontrol(pGrid, 'Style', 'checkbox', 'String', 'aktiv', 'Value', balanceSel(k), ...
                        'Units', 'normalized', 'Position', pos, 'FontSize', GRID_FONT_SIZE, ...
                        'BackgroundColor', COLOR_VALUE, 'Enable', onOff(~isAutoMode()), 'TooltipString', ...
                        sprintf(['Haken gesetzt: Zelle %d ist ohne laufende Messung mit der Rail verbunden ' ...
                                 '(Ausgleich mit den anderen angehakten Zellen, Spannungsdifferenz max. 50 mV).\n' ...
                                 'Ohne Haken: Zelle %d wird von der Rail getrennt (CONNECT_Z = 0), z. B. damit\n' ...
                                 'ein Ladegerät an der Rail nur die angehakten Zellen lädt (auch eine einzelne).\n' ...
                                 'Nur im Modus Manuell änderbar, in der Automatik sind alle Zellen im Balancing.'], k, k), ...
                        'Callback', @(src, ~) onBalanceEdited(k, src));
                elseif strcmp(key, 'stackRail') && k <= numel(cfg.bmAddr)
                    h(k) = uicontrol(pGrid, 'Style', 'checkbox', 'String', 'verbunden', 'Value', stackSel(k), ...
                        'Units', 'normalized', 'Position', pos, 'FontSize', GRID_FONT_SIZE, ...
                        'BackgroundColor', COLOR_VALUE, 'TooltipString', ...
                        sprintf(['Haken gesetzt: Zelle %d ist bei der Stackmessung mit der Rail verbunden ' ...
                                 '(CONNECT_Z = 1), sonst CONNECT_Z = 0.\nGilt auch für Einzelzellmessungen ' ...
                                 'mit "%s" (EIS-Panel)'], k, CELL_RAIL_TEXT), ...
                        'Callback', @(src, ~) onStackSelEdited(k, src));
                else
                    h(k) = gridBox(pGrid, 'value', '-', pos, COLOR_VALUE, 'normal');
                end
            end
            gridH.(key) = h;
        end

        % Zellen ohne BM bzw. ohne PM kennzeichnen, Adressen eintragen
        for k = 1:numCells
            if k <= numel(cfg.bmAddr)
                setGrid('bmAddr', k, cfg.bmAddr{k});
            else
                setGrid({'bmAddr', 'bmState', 'u', 'i', 'tTab', 'eis', 'conz', 'railLimit', 'stackRail', 'balance'}, k, 'kein BM', COLOR_NO_BOARD);
            end
            if k <= numel(cfg.pmAddr)
                setGrid('pmAddr', k, cfg.pmAddr{k});
                setGrid('src', k, sourceText(cfg.pmSource(k), k));
            else
                setGrid({'pmAddr', 'pmState', 'tSet', 'tAct', 'tPt', 'iPm', 'duty', 'ilim', 'src'}, k, 'kein PM', COLOR_NO_BOARD);
            end
        end
    end

    % ein Feld der Uebersicht: 'text' = Ueberschrift, 'label' = Beschriftung, 'value' = Messwert
    function h = gridBox(parent, kind, str, pos, color, weight)
        align = 'center';
        if strcmp(kind, 'label')
            align = 'left';
        end
        if strcmp(kind, 'text')
            h = uicontrol(parent, 'Style', 'text', 'String', str, 'Units', 'normalized', 'Position', pos, ...
                          'BackgroundColor', color, 'FontWeight', weight, 'FontSize', GRID_FONT_SIZE, ...
                          'HorizontalAlignment', align);
        else
            % 'edit' mit Enable 'inactive': nicht editierbar, aber mit Rahmen -> Trennlinien
            h = uicontrol(parent, 'Style', 'edit', 'String', str, 'Enable', 'inactive', 'Units', 'normalized', ...
                          'Position', pos, 'BackgroundColor', color, 'FontWeight', weight, ...
                          'FontSize', GRID_FONT_SIZE, 'HorizontalAlignment', align);
        end
    end

    % setzt Text (und optional Hintergrundfarbe) eines oder mehrerer Felder von Zelle k
    function setGrid(keys, k, str, color)
        if ischar(keys)
            keys = {keys};
        end
        for n = 1:numel(keys)
            if ~isfield(gridH, keys{n}) || k > numel(gridH.(keys{n}))
                continue;
            end
            h = gridH.(keys{n})(k);
            if ~strcmp(get(h, 'String'), str)               % nur Aenderungen setzen (spart Neuzeichnen)
                set(h, 'String', str, 'TooltipString', str);  % Tooltip zeigt auch lange Texte ganz
            end
            if nargin >= 4
                set(h, 'BackgroundColor', color);
            end
        end
    end

    function onStackSelEdited(k, src)
        stackSel(k) = logical(get(src, 'Value'));
    end

    % Balancing von Zelle k ein/aus (nur Manuell)
    function onBalanceEdited(k, src)
        if isAutoMode()
            set(src, 'Value', 1);
            return;
        end
        balanceSel(k) = logical(get(src, 'Value'));
        sendBalance();
        logMsg(sprintf('Balancing %s: %s', cellLabel(k), onOffText(balanceSel(k))));
    end

    function mask = balanceMask()
        n = numel(cfg.bmAddr);
        mask = sum(bitshift(1, find(balanceSel(1:n)) - 1));
    end

    function sendBalance()
        balanceSent = datetime('now');
        sendCommand(sprintf('RAIL;1;%d', balanceMask()));
    end

    % MM meldet seine Balancing-Maske: abweichend (z. B. nach Reset des MM) -> erneut senden
    function checkBalance(f)
        if numel(f) < MM_FIELD_RAIL_MASK || isempty(cfg.bmAddr) || numel(balanceSel) < numel(cfg.bmAddr)
            return;
        end
        if str2double(f(MM_FIELD_RAIL_MASK)) ~= balanceMask() && ...
                (isnat(balanceSent) || seconds(datetime('now') - balanceSent) >= BALANCE_RESEND_S)
            sendBalance();
        end
    end

    % Ueberstromgrenze von BM k geaendert: pruefen und an das MM senden (auch waehrend einer Messung)
    function onRailLimitEdited(k, src)
        v = str2double(strrep(strtrim(get(src, 'String')), ',', '.'));
        if isnan(v) || v < RAIL_LIMIT_MIN_A || v > RAIL_LIMIT_MAX_A
            logMsg(sprintf('Überstromgrenze %s: %.2f bis %.2f A erlaubt', cellLabel(k), RAIL_LIMIT_MIN_A, RAIL_LIMIT_MAX_A));
            set(src, 'String', sprintf('%.2f', railLimitA(k)));
            return;
        end
        railLimitA(k) = v;
        set(src, 'String', sprintf('%.2f', v));
        sendRailLimit(k);
        logMsg(sprintf('Überstromgrenze %s: %.2f A (Laden und Entladen)', cellLabel(k), v));
    end

    function sendRailLimit(k)
        railLimitSent(k) = datetime('now');
        sendCommand(sprintf('BMIMAX;%d;%d', k, round(railLimitA(k) * MILLI)));
    end

    function s = railLimitTooltip(k, reportedA)
        s = sprintf(['Überstromgrenze von Zelle %d an der Rail (Betrag, Laden und Entladen):\n' ...
                     'bei |I| >= Grenze mit CONNECT_Z = 1 trennt das BM die Zelle von der Rail (BM-Fehler 9).\n' ...
                     '%.2f bis %.2f A, Standard %.2f A. Eingabe mit Enter übernehmen.'], ...
                    k, RAIL_LIMIT_MIN_A, RAIL_LIMIT_MAX_A, RAIL_LIMIT_DEFAULT_A);
        if ~isnan(reportedA)
            s = sprintf('%s\nBM meldet: %.2f A', s, reportedA);
        end
    end

    % BM meldet seine Grenze: abweichend (z. B. nach Reset von BM oder MM) -> Sollwert erneut senden
    function checkRailLimit(k, f)
        if numel(f) < STAT_BM_FIELD_IMAX || k > numel(railLimitA) || ~isfield(gridH, 'railLimit')
            return;
        end
        reportedA = str2double(f(STAT_BM_FIELD_IMAX)) / MILLI;
        h = gridH.railLimit(k);
        matches = abs(reportedA - railLimitA(k)) < 1 / MILLI;
        color = COLOR_VALUE;
        if ~matches
            color = COLOR_STATE_ACTIVE;
        end
        set(h, 'BackgroundColor', color, 'TooltipString', railLimitTooltip(k, reportedA));
        if ~matches && (isnat(railLimitSent(k)) || ...
                        seconds(datetime('now') - railLimitSent(k)) >= RAIL_LIMIT_RESEND_S)
            sendRailLimit(k);
        end
    end

    function onCellNameEdited(k, src)
        cellNames(k) = string(strtrim(get(src, 'String')));
        updateSelectionLists();
    end

    % Auswahllisten (Messung, Zelle der Temperaturregelung); die Temperaturquelle hat eine
    % feste Liste (SOURCE_TEXT), weil nur der Sensor der eigenen Zelle erlaubt ist
    function updateSelectionLists()
        nBm = numel(cfg.bmAddr);
        nPm = numel(cfg.pmAddr);
        targets = [arrayfun(@(k) cellLabel(k), 1:nBm, 'UniformOutput', false), ...
                   {'Stack', 'alle Zellen', 'alle Zellen + Stack'}];
        set(hTarget, 'String', targets, 'Value', min(get(hTarget, 'Value'), numel(targets)));
        pmList = [{'alle Zellen'}, arrayfun(@(k) cellLabel(k), 1:nPm, 'UniformOutput', false)];
        set(hPmSelect, 'String', pmList, 'Value', min(get(hPmSelect, 'Value'), numel(pmList)));
        updateAutoHint();
    end

    function s = cellLabel(k)
        s = sprintf('Zelle %d', k);
        if k <= numel(cellNames) && strlength(cellNames(k)) > 0
            s = sprintf('Zelle %d (%s)', k, cellNames(k));
        end
    end

    %% =========================================================================
    %  Boardliste
    %  =========================================================================
    function applyBoardList()
        bm = addressList(get(hBmAddr, 'String'));
        pm = addressList(get(hPmAddr, 'String'));
        if isempty(bm)
            logMsg('mindestens ein BM angeben');
            return;
        end
        sendCommand(['CFGBM;' strjoin(bm, ';')]);
        if isempty(pm)
            sendCommand('CFGPM');
        else
            sendCommand(['CFGPM;' strjoin(pm, ';')]);
        end
        sendCommand('CFG?');
        logMsg('Liste übernommen - mit "Im MM speichern" dauerhaft ablegen');
    end

    function list = addressList(text)
        parts = strtrim(split(string(text), {',', ';', ' '}));
        parts = parts(strlength(parts) > 0);
        list = cellstr(parts).';
    end

    %% =========================================================================
    %  Temperaturregelung
    %  =========================================================================
    function k = selectedPm()
        k = get(hPmSelect, 'Value') - 1;      % 0 = alle Zellen (alle PMs)
    end

    function pmCommand(cmd)
        sendCommand(sprintf('%s;%d', cmd, selectedPm()));
    end

    function pmSetpoint()
        t = str2double(strrep(get(hTset, 'String'), ',', '.'));
        if isnan(t)
            logMsg('Sollwert ist keine Zahl');
            return;
        end
        sendCommand(sprintf('PMSET;%d;%d', selectedPm(), round(t * CENTI)));
    end

    function pmCurrentLimit()
        i = str2double(strrep(get(hIlim, 'String'), ',', '.'));
        if isnan(i)
            logMsg('Stromgrenze ist keine Zahl');
            return;
        end
        sendCommand(sprintf('PMILIM;%d;%d', selectedPm(), round(i * MILLI)));
    end

    function pmSourceSet()
        % PM k regelt nach seinem PT1000 oder nach dem Tab-Sensor von BM k (derselben Zelle);
        % "alle Zellen": jedes PM bekommt die gewaehlte Quelle seiner eigenen Zelle
        k = selectedPm();
        cellsToSet = k;
        if k == 0
            cellsToSet = 1:numel(cfg.pmAddr);
        end
        useOwnTab = get(hPmSource, 'Value') == SOURCE_ITEM_OWN_TAB;
        for c = cellsToSet
            src = PM_SOURCE_PT1000;
            if useOwnTab
                if c > numel(cfg.bmAddr)
                    logMsg(sprintf('%s hat kein BM - Tab-Sensor nicht möglich, Quelle unverändert', cellLabel(c)));
                    continue;
                end
                src = c;                                % Tab-Sensor derselben Zelle
            end
            sendCommand(sprintf('PMSRC;%d;%d', c, src));
        end
        sendCommand('CFG?');
    end

    %% =========================================================================
    %  EIS
    %  =========================================================================
    function saveNyquist()
        % Speichert nur das Nyquist-Diagramm (ohne GUI-Elemente); das Format folgt aus dem
        % im Dialog gewaehlten Dateityp: PNG (Bild), PDF (Vektorgrafik) oder MATLAB-Figure
        pa = ax;  plotName = 'Nyquist';
        if strcmp(plotView, 'temp')                         % angezeigtes Diagramm speichern
            pa = axT;  plotName = 'Temperaturverlauf';
        end
        if isempty(get(pa, 'Children'))
            logMsg('Kein Diagramm zum Speichern vorhanden');
            return;
        end
        defaultName = fullfile(get(hFolder, 'String'), sprintf('%s_%s_%s.png', ...
            regexprep(get(hFilename, 'String'), '[^\w\-]', '_'), char(datetime('now', 'Format', 'yyyy-MM-dd_HHmmss')), plotName));
        [file, folder, typeIndex] = uiputfile(PLOT_FILE_TYPES, [plotName ' speichern'], defaultName);
        if isequal(file, 0)
            return;                                         % abgebrochen
        end
        [~, ~, ext] = fileparts(file);
        if isempty(ext)
            ext = extractAfter(PLOT_FILE_TYPES{typeIndex, 1}, '*');
            file = [file ext];
        end
        filePath = fullfile(folder, file);

        % Kopie des Diagramms (mit Legende) in einer unsichtbaren Figure
        tmp = figure('Visible', 'off', 'Color', 'w', 'Units', 'centimeters', ...
                     'Position', [0 0 PLOT_EXPORT_SIZE_CM]);
        cleanupFig = onCleanup(@() close(tmp));
        objs = pa;
        if ~isempty(pa.Legend)
            objs = [pa.Legend, pa];                         % Legende nur zusammen mit ihren Achsen kopierbar
        end
        copies = copyobj(objs, tmp);
        set(copies(end), 'Units', 'normalized', 'Position', PLOT_EXPORT_AXES_POS);
        curves = findobj(copies(end), 'Type', 'line');
        for c = 1:numel(curves)                             % copyobj uebernimmt den Datentipp nicht
            if numel(curves(c).UserData) == numel(curves(c).XData)
                applyFrequencyDataTip(curves(c));
            end
        end

        try
            switch lower(ext)
                case '.png'
                    if exist('exportgraphics', 'file')
                        exportgraphics(copies(end), filePath, 'Resolution', PLOT_EXPORT_DPI);
                    else
                        print(tmp, filePath, '-dpng', sprintf('-r%d', PLOT_EXPORT_DPI));
                    end
                case '.pdf'
                    if exist('exportgraphics', 'file')
                        exportgraphics(copies(end), filePath, 'ContentType', 'vector');
                    else
                        print(tmp, filePath, '-dpdf', '-bestfit');
                    end
                case '.fig'
                    % beim spaeteren Oeffnen sichtbar, obwohl die Kopie unsichtbar gespeichert wird
                    set(tmp, 'CreateFcn', 'set(gcbo, ''Visible'', ''on'')');
                    savefig(tmp, filePath);
                otherwise
                    logMsg(sprintf('Dateityp %s wird nicht unterstuetzt (PNG, PDF oder FIG)', ext));
                    return;
            end
            logMsg(sprintf('Nyquist-Diagramm gespeichert: %s', filePath));
        catch ex
            logMsg(sprintf('Diagramm konnte nicht gespeichert werden: %s', ex.message));
        end
        clear cleanupFig;                                   % schliesst die Kopie
    end

    function chooseFolder()
        d = uigetdir(get(hFolder, 'String'));
        if ischar(d)
            set(hFolder, 'String', d);
        end
    end

    % Liest die Einstellungen des EIS-Panels. ok = false bei ungueltiger Eingabe (Meldung im Log).
    % job.info hat den Aufbau von jobInfo (ohne Zeitstempel), die uebrigen Felder sind die
    % Parameter des EIS-Befehls.
    function [job, ok] = readEisJob()
        ok  = false;
        job = struct();
        n = numel(cfg.bmAddr);
        sel = get(hTarget, 'Value');
        if sel <= n
            job.target = sprintf('C%d', sel);
        elseif sel == n + 1
            job.target = 'S';
        elseif sel == n + 2
            job.target = 'ALL';
        else
            job.target = 'ALLS';
        end
        job.fStart = get(hFstart, 'Value') - 1;
        job.fStop  = get(hFstop, 'Value') - 1;
        if job.fStop < job.fStart
            logMsg('Stopp-Frequenz muss unter der Start-Frequenz liegen (Stopp-Index >= Start-Index)');
            return;
        end
        job.ampIndex  = get(hAmp, 'Value') - 1;
        job.waveIndex = get(hWave, 'Value') - 1;
        job.averages  = get(hAvg, 'Value');
        job.timeIndex = get(hMeasTime, 'Value') - 1;
        % Zellen an der Rail bei der Stackmessung: Bitmaske, Bit k-1 = BM k
        selected = find(stackSel(1:n));
        job.stackMask = sum(bitshift(1, selected - 1));
        if any(strcmp(job.target, {'S', 'ALLS'})) && job.stackMask == 0
            logMsg('Stackmessung: mindestens eine Zelle muss mit der Rail verbunden sein (Haken in der Zellenübersicht)');
            return;
        end
        % Testmodus Stackkonfiguration: nur Manuell und nur fuer Messungen mit Einzelzellen
        job.cellMode = CELL_MODE_ALONE;
        if ~isAutoMode() && get(hCellRail, 'Value') == 1 && ~strcmp(job.target, 'S')
            if isempty(selected)
                logMsg(['Stackkonfiguration: mindestens eine Zelle muss bei "Stackmessung: an Rail" ' ...
                        'angehakt sein']);
                return;
            end
            if sel <= n && ~stackSel(sel)
                logMsg(sprintf('Stackkonfiguration: %s ist bei "Stackmessung: an Rail" nicht angehakt', cellLabel(sel)));
                return;
            end
            if sel > n && numel(selected) < n
                logMsg(['Stackkonfiguration: bei "alle Zellen" müssen alle Zellen bei "Stackmessung: an Rail" ' ...
                        'angehakt sein, nicht angehakt: ' cellList(setdiff(1:n, selected))]);
                return;
            end
            job.cellMode = CELL_MODE_ON_RAIL;
        end
        job.precond = get(hPrecond, 'Value');
        info = struct();
        info.folder    = get(hFolder, 'String');
        info.baseName  = regexprep(get(hFilename, 'String'), '[^\w\-]', '_');
        info.timestamp = '';
        info.comment   = get(hComment, 'String');
        info.cellNames = cellNames;
        info.settings  = struct('fStart', job.fStart, 'fStop', job.fStop, ...
                                'amplitude', AMPLITUDE_TEXT{job.ampIndex + 1}, ...
                                'waveform', WAVEFORM_TEXT{job.waveIndex + 1}, ...
                                'averages', job.averages, ...
                                'measTime', MEAS_TIME_TEXT{job.timeIndex + 1}, ...
                                'stackCells', strjoin(arrayfun(@num2str, selected, 'UniformOutput', false), ', '), ...
                                'cellMode', job.cellMode, 'precond', job.precond);
        job.info = info;
        ok = true;
    end

    function sendEis(target, job)
        sendCommand(sprintf('EIS;%s;%d;%d;%d;%d;%d;%d;%d;%d;%d', target, job.fStart, job.fStop, ...
                            job.ampIndex, job.waveIndex, job.averages, job.timeIndex, job.stackMask, job.cellMode, ...
                            job.precond));
    end

    % neuer Messauftrag: Ergebnisse und Diagramm zuruecksetzen
    function beginJob(info)
        jobInfo = info;
        jobInfo.timestamp = char(datetime('now', 'Format', 'yyyy-MM-dd_HHmmss'));
        meas = containers.Map();
        cla(ax);
        plotHandles = containers.Map();
    end

    function startEis()
        [job, ok] = readEisJob();
        if ~ok
            return;
        end
        if get(hIntEnable, 'Value') == 1 && ~isAutoMode()
            startInterval(job);                      % Messreihe in festen Zeitabstaenden
            return;
        end
        beginJob(job.info);
        sendEis(job.target, job);
    end

    function onEisBegin(f)
        % EISBEGIN;target;fstart;fstop;amp;wave;avg;time;stackMask;onRail
        manualEisSpan(true);                         % Messzeitraum fuer den 60-min-Verlauf
        if autoRunning()                             % Automatik: waehrend der Messung Nyquist zeigen
            viewReturnAt = NaT;
            showPlotView('nyquist');
        end
        t = char(f(2));
        m.target = t;
        m.onRail = numel(f) >= EISBEGIN_FIELD_ON_RAIL && ...
                   str2double(f(EISBEGIN_FIELD_ON_RAIL)) == CELL_MODE_ON_RAIL;   % nur Einzelzellen
        m.cells  = zeros(0, 3);          % [BM, U mV, T degC]
        m.data   = zeros(0, 4);          % [Index, f Hz, Re uOhm, Im uOhm]
        m.pre    = zeros(0, 4);          % Vorlaufmessung, gleiche Spalten
        m.preStart = datetime('now');
        m.pm     = pmLast;
        m.start  = datetime('now');
        meas(t) = m;
        updateEisButtons(true);
        autoOnEisBegin();
        set(hProgress, 'String', sprintf('%s%s: Messung gestartet', intervalPrefix(), measLabel(t)));
        logMsg(sprintf('%sEIS %s gestartet', intervalPrefix(), measLabel(t)));
    end

    function onEisCell(f)
        % EISCELL;target;bm;u_mV;t_cdegC
        t = char(f(2));
        m = meas(t);
        m.cells(end + 1, :) = [str2double(f(3)), str2double(f(4)), str2double(f(5)) / CENTI];
        meas(t) = m;
    end

    function onEisProgress(f)
        % PROG;target;index
        t = char(f(2));
        idx = str2double(f(3));
        if idx ~= PROGRESS_IDLE
            s = jobInfo.settings;
            set(hProgress, 'String', sprintf('%s%s: Frequenz %d von %d (%.2f Hz)', intervalPrefix(), measLabel(t), ...
                idx - s.fStart + 1, s.fStop - s.fStart + 1, FREQ_HZ(idx + 1)));
        end
    end

    % ---- Vorlaufmessung (voller Sweep direkt vor der Messung des Ziels) --------
    function onPrecondProgress(f)
        % PREPROG;target;index
        t = char(f(2));
        idx = str2double(f(3));
        if idx ~= PROGRESS_IDLE
            set(hProgress, 'String', sprintf('%s%s: Vorlaufmessung, Frequenz %d von %d (%.2f Hz)', intervalPrefix(), ...
                measLabel(t), idx - PRECOND_F_START + 1, PRECOND_F_STOP - PRECOND_F_START + 1, FREQ_HZ(idx + 1)));
        end
    end

    function onPrecondResult(f)
        % PRERES;target;index;f_cHz;re_uOhm;im_uOhm
        t = char(f(2));
        m = meas(t);
        m.pre(end + 1, :) = [str2double(f(3)), str2double(f(4)) / CENTI, str2double(f(5)), str2double(f(6))];
        meas(t) = m;
    end

    % PREEND;target;OK: Vorlaufdaten speichern, die eigentliche Messung startet direkt danach
    function onPrecondEnd(f)
        t = char(f(2));
        m = meas(t);
        pre = m;
        pre.data  = m.pre;
        pre.start = m.preStart;
        if intervalRun.active && intervalRun.measuring
            intervalRun.curPreS = intervalRun.curPreS + seconds(datetime('now') - m.preStart);   % Dauer des Vorlaufs
        end
        if autoRunning() && isfield(autoRun, 'curPreS')
            autoRun.curPreS = autoRun.curPreS + seconds(datetime('now') - m.preStart);
        end
        info = jobInfo;
        info.folder    = fullfile(jobInfo.folder, sprintf('%s_%s', jobInfo.baseName, jobInfo.timestamp));
        info.timestamp = PRECOND_SUBFOLDER_SUFFIX;   % -> Unterordner <Dateiname>_Vorlauf
        info.comment   = strtrim(sprintf('[Vorlaufmessung] %s', jobInfo.comment));
        info.settings.fStart   = PRECOND_F_START;
        info.settings.fStop    = PRECOND_F_STOP;
        info.settings.averages = PRECOND_AVERAGES;
        info.settings.measTime = MEAS_TIME_TEXT{PRECOND_MEAS_TIME_ITEM};
        info.settings.precond  = 0;                  % Kopfzeile "Vorlauf davor" nicht in der Vorlaufdatei
        try
            if intervalTotalFile()
                sInfo = intervalSeriesInfo(['_' PRECOND_SUBFOLDER_SUFFIX]);
                sInfo.comment  = strtrim(sprintf('[Vorlaufmessung] %s', sInfo.comment));
                sInfo.settings = info.settings;
                file = EIS_Gesamtdatei_anhaengen(pre, sInfo, [measLabel(t) ' (Vorlaufmessung)'], intervalRun.done + 1);
            else
                file = EIS_Textdatei_schreiben(pre, info, [measLabel(t) ' (Vorlaufmessung)']);
            end
            logMsg(sprintf('Vorlaufmessung %s fertig: %s', measLabel(t), file));
        catch ex
            logMsg(sprintf('Vorlaufmessung %s: Datei nicht geschrieben (%s)', measLabel(t), ex.message));
        end
        m.start = datetime('now');                   % Beginn der eigentlichen Messung
        meas(t) = m;
        set(hProgress, 'String', sprintf('%s%s: Vorlauf fertig, Messung gestartet', intervalPrefix(), measLabel(t)));
    end

    function onEisResult(f)
        % RES;target;index;f_cHz;re_uOhm;im_uOhm
        t = char(f(2));
        m = meas(t);
        m.data(end + 1, :) = [str2double(f(3)), str2double(f(4)) / CENTI, str2double(f(5)), str2double(f(6))];
        meas(t) = m;
        re = m.data(:, 3) * MICRO_TO_MILLI;
        im = m.data(:, 4) * MICRO_TO_MILLI;
        if isKey(plotHandles, t) && isvalid(plotHandles(t))
            set(plotHandles(t), 'XData', re, 'YData', -im);
        else
            plotHandles(t) = plot(ax, re, -im, '-o', 'DisplayName', measLabel(t));
            legend(ax, 'show', 'Location', 'best');
        end
        set(plotHandles(t), 'UserData', m.data(:, 2), 'CreateFcn', FREQ_TIP_CREATE_FCN);
        applyFrequencyDataTip(plotHandles(t));
    end

    function applyFrequencyDataTip(h)
        % Datentipp beim Ueberfahren / Anklicken eines Punkts: Re, -Im und Frequenz
        % (Frequenzen aus UserData der Kurve; gleicher Code wie FREQ_TIP_CREATE_FCN)
        try                                                 % DataTipTemplate ab R2019a
            h.DataTipTemplate.DataTipRows = [ ...
                dataTipTextRow('Re(Z) [m\Omega]', 'XData'), ...
                dataTipTextRow('-Im(Z) [m\Omega]', 'YData'), ...
                dataTipTextRow('f [Hz]', h.UserData(:).')];
        catch ex
            if ~tipWarned                                   % nur einmal melden
                logMsg(sprintf('Frequenz-Datentipp nicht verfuegbar (MATLAB ab R2019a noetig): %s', ex.message));
                tipWarned = true;
            end
        end
    end

    function annotateFrequencies(t)
        % Beschriftet Start-, Endfrequenz und - falls vorhanden - den Knickpunkt
        % (Uebergang Halbkreis -> Diffusionsast = Minimum von -Im nach dem Scheitel)
        if ~isKey(plotHandles, t) || ~isvalid(plotHandles(t))
            return;
        end
        h = plotHandles(t);
        x = get(h, 'XData');  y = get(h, 'YData');
        fHz = meas(t).data(:, 2);
        n = numel(x);
        if n == 0
            return;
        end
        points = {1, 'Start: '; n, 'Ende: '};
        k = kneeIndex(y);
        if ~isempty(k)
            points(end + 1, :) = {k, 'Knick: '};
        end
        for p = 1:size(points, 1)
            i = points{p, 1};
            vAlign = 'bottom';
            if i == n
                vAlign = 'top';                          % Endfrequenz rechts unter dem letzten Punkt (sonst
            end                                          % oft ueber dem Rand / in der Ueberschrift)
            text(ax, x(i), y(i), sprintf('  %s%s', points{p, 2}, formatFrequency(fHz(i))), ...
                 'Color', get(h, 'Color'), 'FontSize', FREQ_LABEL_FONT_SIZE, 'Tag', FREQ_LABEL_TAG, ...
                 'HorizontalAlignment', 'left', 'VerticalAlignment', vAlign, 'Clipping', 'on');
        end
    end

    function k = kneeIndex(y)
        % Index des Knickpunkts: kleinstes -Im nach dem Scheitel des Halbkreises
        % (Daten von hoher nach niedriger Frequenz); leer, wenn danach kein Anstieg folgt
        k = [];
        [~, apex] = max(y);
        [~, rel] = min(y(apex:end));
        candidate = apex + rel - 1;
        if candidate > apex && candidate < numel(y)
            k = candidate;
        end
    end

    function s = formatFrequency(fHz)
        if fHz >= HZ_PER_KHZ
            s = sprintf('%.3g kHz', fHz / HZ_PER_KHZ);
        else
            s = sprintf('%.3g Hz', fHz);
        end
    end

    function onEisEnd(f)
        % EISEND;target;OK   |   EISEND;target;ERR;REASON[;BMk][;BM_ERRn]
        t = char(f(2));
        if f(3) == "OK"
            if intervalTotalFile()
                mt = meas(t);
                mt.precondDone = ~isempty(mt.pre);     % Spalte V der Gesamtdatei
                file = EIS_Gesamtdatei_anhaengen(mt, intervalSeriesInfo(''), measLabel(t), intervalRun.done + 1);
            else
                file = EIS_Textdatei_schreiben(meas(t), jobInfo, measLabel(t));
            end
            annotateFrequencies(t);
            logMsg(sprintf('EIS %s fertig: %s', measLabel(t), file));
            autoOnEisResult(t, true, file);
        else
            reason = char(f(4));
            if isKey(EIS_REASON_TEXT, reason)
                reason = [reason ' - ' EIS_REASON_TEXT(reason)];
            end
            for k = 5:numel(f)
                if startsWith(f(k), "BM_ERR")
                    bmErr = str2double(extractAfter(f(k), "BM_ERR"));
                    reason = sprintf('%s (BM-Fehler %d: %s)', reason, bmErr, errorText(BM_ERROR_TEXT, bmErr));
                elseif startsWith(f(k), "BM")
                    reason = sprintf('%s, betrifft BM %s', reason, extractAfter(f(k), "BM"));
                end
            end
            logMsg(sprintf('EIS %s fehlgeschlagen: %s', measLabel(t), reason));
            autoOnEisResult(t, false, reason);
        end
    end

    function onEisDone(f)
        % EISDONE;ok;total
        manualEisSpan(false);
        if autoRunning()                             % Nyquist noch kurz stehen lassen
            viewReturnAt = datetime('now') + seconds(VIEW_NYQUIST_HOLD_S);
            if isfield(autoRun, 'eisEndT') && ~isempty(autoRun.eisEndT) && isnan(autoRun.eisEndT(end))
                autoRun.eisEndT(end) = seconds(datetime('now') - autoRun.tStart);   % Ende der Messung
            end
        end
        updateEisButtons(false);
        set(hProgress, 'String', sprintf('Messauftrag beendet: %s von %s erfolgreich', f(2), f(3)));
        logMsg(get(hProgress, 'String'));
        autoOnEisDone();
        intervalOnDone(f(2) == f(3));
    end

    %% =========================================================================
    %  Betriebsart Manuell / Automatik
    %  =========================================================================
    function a = isAutoMode()
        a = isequal(get(hMode, 'SelectedObject'), hModeAuto);
    end

    function onModeChanged()
        % Manuell: Temperaturregelung von Hand sichtbar; Automatik: Automatik-Panel an derselben Stelle
        auto = isAutoMode();
        set(pTemp, 'Visible', onOff(~auto));
        set(pAuto, 'Visible', onOff(auto));
        updateEisButtons(mmBusy);
        if auto
            set(hCellRail, 'Value', 0);              % Automatik misst Einzelzellen immer getrennt
        end
        set(hCellRail, 'Enable', onOff(~auto));
        set([hIntEnable, hIntValue, hIntUnit, hIntCount, hIntFile], 'Enable', onOff(~auto));   % Intervallmessung nur Manuell
        % Balancing: in der Automatik immer alle Zellen
        if isfield(gridH, 'balance')
            hb = gridH.balance(1:min(numel(gridH.balance), numel(cfg.bmAddr)));
            if auto && ~all(balanceSel)
                balanceSel(:) = true;
                set(hb, 'Value', 1);
                if ~isempty(device)
                    sendBalance();
                end
                logMsg('Automatik: Balancing für alle Zellen eingeschaltet');
            end
            set(hb, 'Enable', onOff(~auto));
        end
        if auto
            resizeProgram();
            logMsg('Betriebsart: Automatik');
        else
            logMsg('Betriebsart: Manuell');
        end
    end

    %% =========================================================================
    %  Automatik: Ablaufsteuerung (Schrittliste)
    %  =========================================================================
    % Die Automatik arbeitet eine Schrittliste (autoProgram) ab. Schritttypen:
    %   TEMP    Solltemperaturen setzen (je Zelle, leer = unveraendert) und warten, bis alle
    %           temperierten Zellen die Haltezeit lang innerhalb der Toleranz liegen
    %   WAIT    feste Wartezeit (die Temperaturregelung laeuft weiter)
    %   EIS     EIS-Messung (Ziel je Schritt, alle anderen Einstellungen aus dem EIS-Panel)
    %   REPEAT  die Schritte ab Schritt <from> bis zum Schritt davor insgesamt <count>-mal
    % Zustaende (autoRun.state), geprueft im Takt AUTO_TICK_S (autoTick):
    %   IDLE    keine Automatik
    %   TEMP    Temperaturschritt: warten auf stabile Temperatur
    %   DELAY   Wartezeit laeuft
    %   MEAS    EIS-Auftrag(e) des Schritts laufen (Ende ueber EISDONE bzw. ERR;EIS)
    %   ASK     ein Auftrag ist fehlgeschlagen -> Dialog im naechsten Takt
    %   ASKING  Dialog offen (Wiederholen / Automatik abbrechen)
    %   RETURN  Ende oder Abbruch: temperierte Zellen auf AUTO_END_TEMP_DEGC zuruecktemperieren;
    %           sobald alle innerhalb der Toleranz liegen, wird die Temperaturregelung
    %           ausgeschaltet (die Zelle soll nicht lange ungeregelt bei hoher Temperatur
    %           bleiben -> Alterung)
    % Temperiert werden koennen die Zellen 1..min(Anzahl BM, Anzahl PM) (Zellen mit BM und PM).

    function n = autoCellCount()
        n = min(numel(cfg.bmAddr), numel(cfg.pmAddr));
    end

    % Zellen, die in einem Temperaturschritt der Schrittliste eine Vorgabe haben
    function cells = programTempCells(P)
        cells = [];
        for i = 1:numel(P)
            if any(strcmp(P(i).type, {STEP_TEMP, STEP_SET}))
                cells = union(cells, find(~isnan(P(i).temps)));
            end
        end
        cells = reshape(cells, 1, []);
    end

    function updateAutoHint()
        cells = programTempCells(autoProgram);
        if isempty(cells)
            set(hAutoHint, 'String', 'Temperiert: -');
        else
            set(hAutoHint, 'String', ['Temperiert: ' cellList(cells)]);
        end
    end

    function running = autoRunning()
        running = ~strcmp(autoRun.state, 'IDLE');
    end

    % Schrittliste an die Zahl der Zellen anpassen (Temperaturvorgaben neuer Zellen: leer)
    function resizeProgram()
        n = autoCellCount();
        if autoRunning()
            updateAutoSummary();
            return;
        end
        if isempty(autoProgram) && n > 0                 % Standard: alle Zellen 25 degC, dann alle messen
            autoProgram = [newStep(STEP_TEMP, n), newStep(STEP_EIS, n)];
        end
        for i = 1:numel(autoProgram)
            t = autoProgram(i).temps;
            if numel(t) < n
                t(end + 1:n) = NaN;
            end
            autoProgram(i).temps = t(1:n);
        end
        updateAutoSummary();
    end

    function updateAutoSummary()
        if isempty(autoProgram)
            set(hAutoSummary, 'String', 'keine Schrittliste - mit "Schritte bearbeiten ..." anlegen', 'TooltipString', '');
            updateAutoHint();
            return;
        end
        txt = arrayfun(@(i) sprintf('%d %s', i, stepShortText(autoProgram(i))), 1:numel(autoProgram), 'UniformOutput', false);
        if numel(txt) > PROGRAM_SUMMARY_MAX_STEPS
            txt = [txt(1:PROGRAM_SUMMARY_MAX_STEPS), {'...'}];
        end
        set(hAutoSummary, 'String', sprintf('%d Schritt(e):  %s', numel(autoProgram), strjoin(txt, '  →  ')), ...
            'TooltipString', strjoin(programToText(autoProgram), newline));
        updateAutoHint();
    end

    function startAuto()
        if isempty(device)
            logMsg('Automatik: nicht verbunden');
            return;
        end
        if autoRunning()
            return;
        end
        n = autoCellCount();
        msg = checkProgram(autoProgram, numel(cfg.bmAddr), n);
        if ~isempty(msg)
            logMsg(['Automatik: ' msg]);
            return;
        end
        tol     = str2double(strrep(get(hAutoTol, 'String'), ',', '.'));
        holdMin = str2double(strrep(get(hAutoHold, 'String'), ',', '.'));
        stable  = get(hAutoStable, 'Value');
        if stable == AUTO_STABLE_RATE && (~(tol > 0) || ~(holdMin > 0))
            logMsg('Automatik: Grenze der Änderung muss > 0 K und Zeitfenster > 0 min sein');
            return;
        end
        if stable == AUTO_STABLE_DEVIATION && (~(tol > 0) || ~(holdMin >= 0))
            logMsg('Automatik: Toleranz muss > 0 K und Haltezeit >= 0 min sein');
            return;
        end
        if mmBusy
            logMsg('Automatik: es läuft noch eine EIS-Messung');
            return;
        end
        [job, ok] = readEisJob();                % Einstellungen des EIS-Panels (Ziel je Schritt)
        if ~ok
            return;
        end
        targets = {autoProgram(ismember({autoProgram.type}, {STEP_EIS, STEP_IVAL})).target};
        if any(ismember(targets, {'S', 'ALLS'})) && job.stackMask == 0
            logMsg('Automatik: Stackmessung in der Schrittliste - mindestens eine Zelle muss bei "Stackmessung: an Rail" angehakt sein');
            return;
        end
        folder = fullfile(job.info.folder, sprintf('%s_Automatik_%s', job.info.baseName, ...
                          char(datetime('now', 'Format', 'yyyy-MM-dd_HHmmss'))));
        [created, mkMsg] = mkdir(folder);
        if ~created
            logMsg(['Automatik: Ordner nicht anlegbar: ' mkMsg]);
            return;
        end

        autoRun = struct('state', 'IDLE', 'folder', folder, 'program', autoProgram, 'n', n, 'pc', 0, ...
                         'repeatDone', zeros(1, numel(autoProgram)), 'setpoints', nan(1, n), 'cells', [], ...
                         'tol', tol, 'holdS', holdMin * SECONDS_PER_MINUTE, 'stable', stable, ...
                         'history', {repmat({zeros(0, 2)}, 1, n)}, 'criterion', get(hAutoCrit, 'Value'), 'job', job, ...
                         'stableSince', NaT, 'stepStart', NaT, 'waitUntil', NaT, 'queue', {{}}, 'failed', {{}}, ...
                         'sentTarget', '', 'sentAt', NaT, 'eisBegun', false, 'eisCount', 0, ...
                         'tempStable', false, 'ivalDone', 0, 'ivalStart', NaT, 'ivalPreNext', true, 'ivalPreS', 0, ...
                         'ivalPreMode', get(hPrecondMode, 'Value'), 'curPrecond', false, 'curPreS', 0, ...
                         'tStart', datetime('now'), 'histN', 0, 'histT', nan(AUTO_HIST_CHUNK, 1), ...
                         'histTab', nan(AUTO_HIST_CHUNK, n), 'histPm', nan(AUTO_HIST_CHUNK, n), ...
                         'histSaved', datetime('now'), 'spT', zeros(0, 1), 'spVal', zeros(0, n), ...
                         'eisT', zeros(0, 1), 'eisEndT', zeros(0, 1), 'guiLogActive', true);
        writeProfileFile(fullfile(folder, AUTO_PROFILE_FILE), autoRun);
        autoLog(sprintf('gestartet: %d Schritt(e), stabil bei %s, Sensor %s, Ordner %s', ...
                        numel(autoProgram), stableText(autoRun), AUTO_CRITERION_TEXT{autoRun.criterion}, folder));
        setAutoLock(true);
        tempPlot.ready = false;                  % neuer Lauf: Temperaturverlauf neu aufbauen
        showPlotView('temp');                    % Live-Verfolgung
        autoRunStep(1);
        if autoRunning() && ~isRunning(autoTimer)
            start(autoTimer);
        end
    end

    function setAutoLock(locked)
        set(autoLockHandles, 'Enable', onOff(~locked));
        set(hAutoStart, 'Enable', onOff(~locked));
        set(hAutoStop, 'Enable', onOff(locked));
    end

    % fuehrt die Schrittliste ab Schritt pc aus, bis ein Schritt Zeit braucht (Temperatur,
    % Wartezeit, Messung); Wiederholungsschritte springen sofort zurueck
    function autoRunStep(pc)
        P = autoRun.program;
        while true
            if pc > numel(P)
                autoFinish();
                return;
            end
            autoRun.pc = pc;
            st = P(pc);
            switch st.type
                case STEP_REPEAT
                    done = autoRun.repeatDone(pc) + 1;          % abgeschlossene Durchlaeufe des Blocks
                    if done < st.count
                        autoRun.repeatDone(pc) = done;
                        autoRun.repeatDone(st.from:pc - 1) = 0; % innere Wiederholungen beginnen neu
                        autoLog(sprintf('Schritt %d: Durchlauf %d/%d beendet, weiter mit Schritt %d', ...
                                        pc, done, st.count, st.from));
                        pc = st.from;
                    else
                        autoRun.repeatDone(pc) = 0;             % falls ein aeusserer Block erneut kommt
                        autoLog(sprintf('Schritt %d: alle %d Durchläufe beendet', pc, st.count));
                        pc = pc + 1;
                    end
                case STEP_TEMP
                    autoEnterTempStep(st);
                    return;
                case STEP_SET                               % Sollwerte setzen, sofort weiter
                    autoApplySetpoints(st);
                    autoLog(sprintf('Schritt %d/%d%s: Sollwerte gesetzt (ohne Warten) %s', pc, numel(P), ...
                                    loopText(pc), setpointText(autoRun.cells)));
                    pc = pc + 1;
                case STEP_WAIT
                    autoRun.state     = 'DELAY';
                    autoRun.stepStart = datetime('now');
                    autoRun.waitUntil = autoRun.stepStart + minutes(st.minutes);
                    autoLog(sprintf('Schritt %d/%d%s: Wartezeit %s', pc, numel(P), loopText(pc), minSec(st.minutes * SECONDS_PER_MINUTE)));
                    autoCheckDelay();
                    return;
                case STEP_EIS
                    autoStartMeasurement(st.target);
                    return;
                case STEP_IVAL                              % Messungen in festen Abstaenden
                    autoRun.ivalDone    = 0;
                    autoRun.ivalPreNext = true;
                    autoRun.ivalPreS    = 0;
                    autoRun.ivalPreMode = get(hPrecondMode, 'Value');
                    autoLog(sprintf('Schritt %d/%d%s: EIS-Intervall %s alle %s, %d-mal', pc, numel(P), loopText(pc), ...
                                    autoTargetText(st.target), formatDuration(st.minutes), st.count));
                    autoStartMeasurement(st.target);
                    return;
            end
        end
    end

    function autoAdvance()
        autoRunStep(autoRun.pc + 1);
    end

    % Sollwerte des Schritts an die PMs, Regelung einschalten, auf stabile Temperatur warten
    function autoEnterTempStep(st)
        autoRun.state       = 'TEMP';
        autoRun.stableSince = NaT;
        autoRun.history     = repmat({zeros(0, 2)}, 1, autoRun.n);   % Verlauf je Zelle [s, T] fuer die Aenderungsrate
        autoRun.stepStart   = datetime('now');
        autoApplySetpoints(st);
        autoLog(sprintf('Schritt %d/%d%s: Solltemperaturen %s', autoRun.pc, autoStepCount(), loopText(autoRun.pc), ...
                        setpointText(autoRun.cells)));
        set(hAutoStatus, 'String', sprintf('Schritt %d/%d: Sollwerte gesetzt (%s)', autoRun.pc, autoStepCount(), ...
            setpointText(autoRun.cells)), 'ForegroundColor', 'k');
    end

    % Sollwerte eines Temperatur-/Sollwertschritts an die PMs, Regelung einschalten
    function autoApplySetpoints(st)
        autoRun.tempStable = false;                      % neue Sollwerte: Temperaturbedingung (noch) nicht erfuellt
        set_ = find(~isnan(st.temps));
        autoRun.setpoints(set_) = st.temps(set_);
        autoRun.cells = reshape(union(autoRun.cells, set_), 1, []);
        autoRecordSetpoints(autoRun.setpoints);
        for k = set_
            sendCommand(sprintf('PMSET;%d;%d', k, round(st.temps(k) * CENTI)));
            sendCommand(sprintf('PMSTART;%d', k));
        end
    end

    function r = isRunning(t)
        r = ~isempty(t) && isvalid(t) && strcmp(get(t, 'Running'), 'on');
    end

    function n = autoStepCount()
        n = numel(autoRun.program);
    end

    % Zusatz "(Durchlauf x/n)" fuer alle Wiederholungsbloecke, in denen Schritt pc liegt
    function s = loopText(pc)
        s = '';
        P = autoRun.program;
        for r = pc + 1:numel(P)
            if strcmp(P(r).type, STEP_REPEAT) && P(r).from <= pc
                s = sprintf('%s, Durchlauf %d/%d', s, autoRun.repeatDone(r) + 1, P(r).count);
            end
        end
        if ~isempty(s)
            s = [' (' s(3:end) ')'];
        end
    end

    function s = setpointText(cells)
        if isempty(cells)
            s = 'keine Zelle temperiert';
            return;
        end
        s = strjoin(arrayfun(@(k) sprintf('Z%d %g °C', k, autoRun.setpoints(k)), cells, 'UniformOutput', false), ', ');
    end

    function autoTick()
        if ~isvalid(fig)
            return;
        end
        try
            autoRecord();
            switch autoRun.state
                case 'TEMP',   autoCheckTemperatures();
                case 'DELAY',  autoCheckDelay();
                case 'IWAIT',  autoCheckIvalWait();
                case 'MEAS',   autoCheckEisStart();
                case 'ASK',    autoAskRepeat();
                case 'RETURN', autoCheckReturn();
            end
            if ~isnat(viewReturnAt) && datetime('now') >= viewReturnAt && ~strcmp(autoRun.state, 'MEAS')
                viewReturnAt = NaT;                  % Messung vorbei: zurueck zum Temperaturverlauf
                showPlotView('temp');
            elseif strcmp(plotView, 'temp') && ...
                    (isnat(tempPlotLast) || seconds(datetime('now') - tempPlotLast) >= AUTO_PLOT_PERIOD_S)
                tempPlotUpdate();                    % nur zeichnen, wenn sichtbar
            end
        catch ex
            logMsg(['Automatik: ' ex.message]);
        end
    end

    % Abweichung jeder temperierten Zelle von ihrer Solltemperatur; problem = Grund, warum die
    % Bedingung gerade nicht pruefbar ist (Board offline, Wert ungueltig, Sollwert nicht uebernommen)
    % temps: Solltemperaturen aller Zellen; dev: je temperierte Zelle (autoRun.cells)
    % criterion (optional): AUTO_CRITERION_TAB / AUTO_CRITERION_PM, sonst die Auswahl des Laufs
    function [dev, problem] = autoDeviations(temps, nowT, criterion)
        if nargin < 3
            criterion = autoRun.criterion;
        end
        dev = nan(1, numel(autoRun.cells));
        problem = '';
        for idx = 1:numel(autoRun.cells)
            k = autoRun.cells(idx);
            [t, valid, why] = autoCellTemperature(k, nowT, criterion);
            if ~valid
                problem = sprintf('Zelle %d: %s', k, why);
                continue;
            end
            if k > numel(pmLast) || isempty(pmLast(k).tSet) || abs(pmLast(k).tSet - temps(k)) > AUTO_SETPOINT_MATCH_K
                problem = sprintf('Zelle %d: PM hat den Sollwert noch nicht übernommen', k);
            elseif pmLast(k).error
                problem = sprintf('Zelle %d: PM meldet einen Fehler', k);
            end
            dev(idx) = t - temps(k);
        end
    end

    function autoCheckTemperatures()
        if autoRun.stable == AUTO_STABLE_RATE
            autoCheckTemperatureRate();
            return;
        end
        pc = autoRun.pc;
        nowT = datetime('now');
        [dev, problem] = autoDeviations(autoRun.setpoints, nowT);
        inTol = isempty(problem) && all(abs(dev) < autoRun.tol);
        if inTol
            if isnat(autoRun.stableSince)
                autoRun.stableSince = nowT;
                autoLog(sprintf('Schritt %d: alle temperierten Zellen innerhalb ±%.2f K', pc, autoRun.tol), false);
            end
            held = seconds(nowT - autoRun.stableSince);
        else
            if ~isnat(autoRun.stableSince)
                autoLog(sprintf('Schritt %d: Toleranz verlassen (Abweichungen %s K)', pc, deviationList(dev)), false);
            end
            autoRun.stableSince = NaT;
            held = 0;
        end

        status = sprintf('Schritt %d/%d%s Temperatur (%s): warte %s, stabil %s von %s, Abweichung %s K', ...
            pc, autoStepCount(), loopText(pc), setpointText(autoRun.cells), minSec(seconds(nowT - autoRun.stepStart)), ...
            minSec(held), minSec(autoRun.holdS), deviationList(dev));
        color = 'k';
        if ~isempty(problem)
            status = [status ' - ' problem];
            color = COLOR_TEXT_ERROR;
        end
        set(hAutoStatus, 'String', status, 'TooltipString', status, 'ForegroundColor', color);

        if inTol && held >= autoRun.holdS
            autoLog(sprintf('Schritt %d: Temperatur %s gehalten (Wartezeit gesamt %s)', ...
                            pc, minSec(autoRun.holdS), minSec(seconds(nowT - autoRun.stepStart))));
            autoRun.tempStable = true;               % Messungen bis zum naechsten Sollwert: T Soll im Dateinamen
            autoAdvance();
        end
    end

    % Stabilitaet ueber die Aenderung: jede temperierte Zelle schwankt im Zeitfenster (holdS)
    % um weniger als tol (max - min). Vorher muss der Schritt mindestens das Zeitfenster lang
    % laufen und die Daten muessen das Fenster abdecken.
    function autoCheckTemperatureRate()
        pc = autoRun.pc;
        nowT = datetime('now');
        [dev, problem] = autoDeviations(autoRun.setpoints, nowT);
        tS = seconds(nowT - autoRun.stepStart);
        span = nan(1, numel(autoRun.cells));
        covered = false(1, numel(autoRun.cells));
        for idx = 1:numel(autoRun.cells)
            k = autoRun.cells(idx);
            h = autoRun.history{k};
            if ~isnan(dev(idx))
                h(end + 1, :) = [tS, dev(idx) + autoRun.setpoints(k)];   %#ok<AGROW> [s seit Schrittbeginn, T]
            end
            h = h(h(:, 1) >= tS - autoRun.holdS, :);                    % nur das Zeitfenster behalten
            autoRun.history{k} = h;
            if ~isempty(h)
                span(idx) = max(h(:, 2)) - min(h(:, 2));
                covered(idx) = tS - h(1, 1) >= autoRun.holdS - AUTO_RATE_COVER_TOL_S;
            end
        end
        stable = isempty(problem) && all(covered) && all(span < autoRun.tol);

        status = sprintf('Schritt %d/%d%s Temperatur (%s): warte %s, Änderung in %s: %s K (Grenze %.2f K in %s), Abweichung %s K', ...
            pc, autoStepCount(), loopText(pc), setpointText(autoRun.cells), minSec(tS), minSec(min(tS, autoRun.holdS)), ...
            spanList(span), autoRun.tol, minSec(autoRun.holdS), deviationList(dev));
        color = 'k';
        if ~isempty(problem)
            status = [status ' - ' problem];
            color = COLOR_TEXT_ERROR;
        end
        set(hAutoStatus, 'String', status, 'TooltipString', status, 'ForegroundColor', color);

        if stable
            autoLog(sprintf('Schritt %d: Temperatur stabil (Änderung %s K in %s, Abweichung %s K, Wartezeit gesamt %s)', ...
                            pc, spanList(span), minSec(autoRun.holdS), deviationList(dev), minSec(tS)));
            autoRun.tempStable = true;               % Messungen bis zum naechsten Sollwert: T Soll im Dateinamen
            autoAdvance();
        end
    end

    function s = spanList(span)
        s = strjoin(arrayfun(@(x) sprintf('%.2f', x), span, 'UniformOutput', false), ' / ');
    end

    % Text der Stabilitaetsbedingung fuer Log und Schrittlisten-Datei
    function s = stableText(run)
        if run.stable == AUTO_STABLE_RATE
            s = sprintf('Änderung < %.2f K in %g min', run.tol, run.holdS / SECONDS_PER_MINUTE);
        else
            s = sprintf('Abweichung < %.2f K für %g min', run.tol, run.holdS / SECONDS_PER_MINUTE);
        end
    end

    % Umschalten der Stabilitaetsbedingung: Einheitentext und Standardwerte anpassen
    function onAutoStableChanged()
        if get(hAutoStable, 'Value') == AUTO_STABLE_RATE
            set(hAutoTol,  'String', num2str(AUTO_RATE_DEFAULT_K));
            set(hAutoHold, 'String', num2str(AUTO_RATE_WINDOW_DEFAULT_MIN));
        else
            set(hAutoTol,  'String', num2str(AUTO_TOL_DEFAULT_K));
            set(hAutoHold, 'String', num2str(AUTO_HOLD_DEFAULT_MIN));
        end
        set(hAutoTolUnit, 'String', AUTO_STABLE_UNIT_TEXT{get(hAutoStable, 'Value')});
        setAutoStableTooltips();
    end

    function setAutoStableTooltips()
        if get(hAutoStable, 'Value') == AUTO_STABLE_RATE
            set(hAutoTol,  'TooltipString', 'zulässige Änderung der Temperatur (max - min) im Zeitfenster');
            set(hAutoHold, 'TooltipString', 'Zeitfenster, in dem sich die Temperatur jeder Zelle kaum ändern darf');
        else
            set(hAutoTol,  'TooltipString', 'zulässige Abweichung |T - T Soll| jeder Zelle');
            set(hAutoHold, 'TooltipString', 'so lange müssen alle Zellen ohne Unterbrechung innerhalb der Toleranz liegen');
        end
    end

    function autoCheckDelay()
        nowT = datetime('now');
        status = sprintf('Schritt %d/%d%s Wartezeit: noch %s von %s', autoRun.pc, autoStepCount(), loopText(autoRun.pc), ...
            minSec(seconds(autoRun.waitUntil - nowT)), minSec(seconds(autoRun.waitUntil - autoRun.stepStart)));
        if ~isempty(autoRun.cells)
            dev = autoDeviations(autoRun.setpoints, nowT);
            status = sprintf('%s, Abweichung %s K', status, deviationList(dev));
        end
        set(hAutoStatus, 'String', status, 'TooltipString', status, 'ForegroundColor', 'k');
        if nowT >= autoRun.waitUntil
            autoLog(sprintf('Schritt %d: Wartezeit abgelaufen', autoRun.pc), false);
            autoAdvance();
        end
    end

    % Temperatur von Zelle k nach dem gewaehlten Kriterium; valid = false mit Begruendung,
    % wenn das Board nicht antwortet, der Wert ungueltig oder veraltet ist
    function [t, valid, why] = autoCellTemperature(k, nowT, criterion)
        if nargin < 3
            criterion = autoRun.criterion;
        end
        t = NaN;  valid = false;  why = '';
        if criterion == AUTO_CRITERION_TAB
            if k > numel(bmLast) || isempty(bmLast(k).time)
                why = 'noch kein BM-Status';  return;
            end
            r = bmLast(k);
            if ~r.online
                why = 'BM offline';  return;
            end
            if ~r.tValid
                why = 'Tab-Temperatur ungültig';  return;
            end
            t = r.t;
        else
            if k > numel(pmLast) || isempty(pmLast(k).time)
                why = 'noch kein PM-Status';  return;
            end
            r = pmLast(k);
            if ~r.online
                why = 'PM offline';  return;
            end
            t = r.tAct;
        end
        if seconds(nowT - r.time) > AUTO_DATA_MAX_AGE_S
            t = NaN;  why = 'Status veraltet';  return;
        end
        valid = true;
    end

    function autoStartMeasurement(target)
        autoRun.eisCount = autoRun.eisCount + 1;
        autoRun.eisT(end + 1, 1)    = seconds(datetime('now') - autoRun.tStart);   % Beginn (Verlauf)
        autoRun.eisEndT(end + 1, 1) = NaN;                                          % Ende: EISDONE
        info = autoRun.job.info;
        info.folder    = autoRun.folder;
        info.baseName  = sprintf('%s_M%03d_S%02d', autoRun.job.info.baseName, autoRun.eisCount, autoRun.pc);
        info.setpoints = [];                         % nur nach erfuellter Temperaturbedingung: T Soll der
        if autoRun.tempStable                        % gemessenen Zellen im Dateinamen (EIS_Textdatei_schreiben)
            info.setpoints = autoRun.setpoints;
        end
        info.comment   = strtrim(sprintf('%s [Automatik Schritt %d/%d%s, Messung %d, T Soll %s]', autoRun.job.info.comment, ...
                                         autoRun.pc, autoStepCount(), loopText(autoRun.pc), autoRun.eisCount, ...
                                         setpointText(autoRun.cells)));
        info.cellNames = cellNames;
        stepNow = autoRun.program(autoRun.pc);
        pre = stepPrecondBase(stepNow);              % Vorlauf: Einstellung des Schritts bzw. Haken im EIS-Panel,
        if strcmp(stepNow.type, STEP_IVAL) && autoRun.ivalDone >= 1   % im EIS-Intervall danach nach Entscheidung
            pre = pre && autoRun.ivalPreNext;
        end
        autoRun.curPrecond = pre;
        info.settings.precond = pre;
        autoRun.ivalStart = datetime('now');
        beginJob(info);
        autoRun.queue  = {target};
        autoRun.failed = {};
        autoRun.state  = 'MEAS';
        autoLog(sprintf('Schritt %d/%d%s: EIS-Messung %s (Messung %d)', autoRun.pc, autoStepCount(), loopText(autoRun.pc), ...
                        autoTargetText(target), autoRun.eisCount));
        autoSendNext();
    end

    function autoSendNext()
        autoRun.sentTarget = autoRun.queue{1};
        autoRun.queue(1)   = [];
        autoRun.eisBegun   = false;
        autoRun.sentAt     = datetime('now');
        set(hAutoStatus, 'String', sprintf('Schritt %d/%d%s: EIS-Messung %s', autoRun.pc, autoStepCount(), ...
            loopText(autoRun.pc), autoTargetText(autoRun.sentTarget)), 'ForegroundColor', 'k');
        autoRun.curPreS    = 0;
        job = autoRun.job;
        job.precond = autoRun.curPrecond;
        sendEis(autoRun.sentTarget, job);
    end

    function autoCheckEisStart()
        if ~autoRun.eisBegun && seconds(datetime('now') - autoRun.sentAt) > AUTO_EIS_START_TIMEOUT_S
            autoMarkFailed(autoRun.sentTarget, sprintf('keine Antwort vom MM nach %d s', AUTO_EIS_START_TIMEOUT_S));
            autoAfterTarget();
        end
    end

    % ---- Rueckmeldungen der EIS-Messung (aus dem Empfang) ----
    function autoOnEisBegin()
        if strcmp(autoRun.state, 'MEAS')
            autoRun.eisBegun = true;
        end
    end

    function autoOnEisResult(target, ok, detail)
        if ~strcmp(autoRun.state, 'MEAS')
            return;
        end
        if ok
            autoLog(sprintf('Schritt %d: EIS %s gespeichert: %s', autoRun.pc, autoTargetText(target), detail), false);
        else
            autoMarkFailed(target, detail);
        end
    end

    function autoOnEisRejected(reason)
        % ERR;EIS;<Grund>: der Auftrag wurde gar nicht gestartet
        if strcmp(autoRun.state, 'MEAS') && ~autoRun.eisBegun
            autoMarkFailed(autoRun.sentTarget, ['vom MM abgelehnt: ' reason]);
            autoAfterTarget();
        end
    end

    function autoOnEisDone()
        if strcmp(autoRun.state, 'MEAS') && autoRun.eisBegun
            autoAfterTarget();
        end
    end

    function autoMarkFailed(target, reason)
        autoRun.failed{end + 1} = target;
        autoLog(sprintf('Schritt %d: EIS %s fehlgeschlagen: %s', autoRun.pc, autoTargetText(target), reason));
    end

    % ein Auftrag ist fertig: naechster aus der Warteschlange, sonst naechster Schritt
    function autoAfterTarget()
        if ~isempty(autoRun.queue)
            autoSendNext();
        elseif isempty(autoRun.failed)
            if strcmp(autoRun.program(autoRun.pc).type, STEP_IVAL)
                autoIvalAfterMeasurement();          % naechste Messung des Intervalls planen
                return;
            end
            autoLog(sprintf('Schritt %d/%d abgeschlossen', autoRun.pc, autoStepCount()), false);
            autoAdvance();
        else
            autoRun.state = 'ASK';          % Dialog im naechsten Takt, nicht im Empfangs-Callback
        end
    end

    % EIS-Intervall: Messung fertig -> naechste nach Intervall (von Messbeginn zu Messbeginn) oder
    % Schritt beendet. Nach der ersten Messung Vorlauf fuer die weiteren festlegen (wie bei der
    % manuellen Intervallmessung, Einstellung "Vorlauf (Reihe)").
    function autoIvalAfterMeasurement()
        st = autoRun.program(autoRun.pc);
        nowT = datetime('now');
        preS = 0;
        if autoRun.curPrecond
            preS = autoRun.curPreS;
            autoRun.ivalPreS = preS;                     % Schaetzwert fuer die naechsten Vorlaeufe
        end
        measS = seconds(nowT - autoRun.ivalStart) - preS;
        T = st.minutes * SECONDS_PER_MINUTE;
        autoRun.ivalDone = autoRun.ivalDone + 1;
        if autoRun.ivalDone == 1 && autoRun.curPrecond
            autoRun.ivalPreNext = autoIvalDecidePrecond(preS, measS, T);
        end
        if autoRun.ivalDone >= st.count
            autoLog(sprintf('Schritt %d/%d: EIS-Intervall abgeschlossen (%d Messungen)', autoRun.pc, autoStepCount(), ...
                            autoRun.ivalDone), false);
            autoAdvance();
            return;
        end
        lead = 0;                                        % Vorlauf startet so frueh, dass die Messung im Raster beginnt
        if stepPrecondBase(st) && autoRun.ivalPreNext
            lead = autoRun.ivalPreS;
        end
        autoRun.waitUntil = max(autoRun.ivalStart + seconds(preS + T - lead), nowT);
        autoRun.state = 'IWAIT';
        autoCheckIvalWait();
    end

    function next = autoIvalDecidePrecond(tV, measS, T)
        switch autoRun.ivalPreMode
            case PRECOND_MODE_EACH
                next = true;  why = 'vor jeder Messung eingestellt';
            case PRECOND_MODE_FIRST
                next = false; why = 'nur vor der ersten eingestellt';
            otherwise
                if tV + measS + INTERVAL_TIMING_RESERVE_S > T
                    next = false;
                    why = sprintf('Vorlauf %.0f s + Messung %.0f s + Reserve %g s > Intervall %g s', tV, measS, ...
                                  INTERVAL_TIMING_RESERVE_S, T);
                elseif T - measS <= INTERVAL_REST_MAX_S
                    next = false;
                    why = sprintf('Ruhezeit %.0f s <= %g s', T - measS, INTERVAL_REST_MAX_S);
                else
                    next = true;
                    why = sprintf('Vorlauf %.0f s + Messung %.0f s passen ins Intervall', tV, measS);
                end
        end
        if next
            autoLog(sprintf('Schritt %d: Vorlauf vor jeder Messung des Intervalls (%s)', autoRun.pc, why));
        else
            autoLog(sprintf('Schritt %d: Vorlauf nur vor der ersten Messung des Intervalls (%s)', autoRun.pc, why));
        end
    end

    function autoCheckIvalWait()
        st = autoRun.program(autoRun.pc);
        nowT = datetime('now');
        status = sprintf('Schritt %d/%d%s EIS-Intervall %s alle %s: %d von %d fertig, nächste Messung in %s', ...
            autoRun.pc, autoStepCount(), loopText(autoRun.pc), autoTargetText(st.target), formatDuration(st.minutes), ...
            autoRun.ivalDone, st.count, minSec(ceil(seconds(max(autoRun.waitUntil - nowT, seconds(0))))));
        set(hAutoStatus, 'String', status, 'TooltipString', status, 'ForegroundColor', 'k');
        if nowT >= autoRun.waitUntil && ~mmBusy
            autoStartMeasurement(st.target);
        end
    end

    function autoAskRepeat()
        autoRun.state = 'ASKING';
        failedText = strjoin(cellfun(@autoTargetText, unique(autoRun.failed, 'stable'), 'UniformOutput', false), ', ');
        set(hAutoStatus, 'String', sprintf('Schritt %d/%d: EIS fehlgeschlagen (%s) - Entscheidung nötig', ...
            autoRun.pc, autoStepCount(), failedText), 'ForegroundColor', COLOR_TEXT_ERROR);
        answer = questdlg(sprintf(['Schritt %d/%d: Die EIS-Messung von %s ist fehlgeschlagen (Grund im Log).\n\n' ...
                                   '%s: nur die fehlgeschlagenen Messungen erneut starten, die Temperatur wird gehalten.\n' ...
                                   '%s: Automatik beenden, Zellen auf %g °C temperieren, danach Temperaturregelung aus.'], ...
                                  autoRun.pc, autoStepCount(), failedText, AUTO_ANSWER_REPEAT, AUTO_ANSWER_ABORT, ...
                                  AUTO_END_TEMP_DEGC), ...
                          'Automatik: Messfehler', AUTO_ANSWER_REPEAT, AUTO_ANSWER_ABORT, AUTO_ANSWER_REPEAT);
        if ~strcmp(autoRun.state, 'ASKING')
            return;                          % inzwischen anders beendet (z. B. Abbrechen-Knopf)
        end
        switch answer
            case AUTO_ANSWER_REPEAT
                autoRun.queue  = unique(autoRun.failed, 'stable');
                autoRun.failed = {};
                autoRun.state  = 'MEAS';
                autoLog(sprintf('Schritt %d: Wiederholung von %s', autoRun.pc, failedText));
                autoSendNext();
            case AUTO_ANSWER_ABORT
                autoStop('Abbruch nach fehlgeschlagener EIS-Messung', 'return');
            otherwise
                autoRun.state = 'ASK';      % Dialog geschlossen ohne Auswahl: erneut fragen
        end
    end

    function onAutoStopPressed()
        if strcmp(autoRun.state, 'RETURN')
            answer = questdlg(sprintf(['Die Zellen werden gerade auf %g °C zurücktemperiert. Temperaturregelung ' ...
                                       'sofort ausschalten? Die Zellen kühlen bzw. erwärmen sich dann ungeregelt.'], AUTO_END_TEMP_DEGC), ...
                              'Temperierung ausschalten', AUTO_ANSWER_OFF_NOW, 'Weiter zurücktemperieren', 'Weiter zurücktemperieren');
            if strcmp(answer, AUTO_ANSWER_OFF_NOW) && strcmp(autoRun.state, 'RETURN')
                autoStop('Temperierung von Hand ausgeschaltet', 'now');
            end
            return;
        end
        answer = questdlg(sprintf(['Automatik abbrechen? Eine laufende EIS-Messung wird abgebrochen, die Zellen werden ' ...
                                   'auf %g °C temperiert und danach wird die Temperaturregelung ausgeschaltet.'], AUTO_END_TEMP_DEGC), ...
                          'Automatik abbrechen', AUTO_ANSWER_ABORT, 'Weiterlaufen lassen', 'Weiterlaufen lassen');
        if strcmp(answer, AUTO_ANSWER_ABORT) && autoRunning() && ~strcmp(autoRun.state, 'RETURN')
            autoStop('vom Benutzer abgebrochen', 'return');
        end
    end

    function autoFinish()
        autoLog(sprintf('Schrittliste abgeschlossen (%d EIS-Messung(en))', autoRun.eisCount));
        autoReturnToEndTemp(sprintf('Automatik abgeschlossen (%d Messung(en))', autoRun.eisCount), COLOR_TEXT_OK);
    end

    % Abbruch. mode:
    %   'return'   Zellen auf AUTO_END_TEMP_DEGC temperieren, dann Regelung aus (Normalfall)
    %   'now'      Regelung sofort aus (nur aus dem Zuruecktemperieren heraus, von Hand)
    %   'handover' GUI wird geschlossen/getrennt: PMs auf AUTO_END_TEMP_DEGC setzen und
    %              eingeschaltet lassen - sie regeln selbstaendig weiter, ausschalten von Hand
    function autoStop(reason, mode)
        if ~autoRunning()
            return;
        end
        if strcmp(autoRun.state, 'MEAS')
            sendCommand('ABORT');                    % laufende EIS-Messung beenden
        end
        switch mode
            case 'now'
                autoStopPms();
                autoLog(sprintf('%s - Temperaturregelung ausgeschaltet', reason));
                autoCleanup(sprintf('%s - Temperaturregelung aus', reason), COLOR_TEXT_ERROR);
            case 'handover'
                autoSetEndTemp();
                autoLog(sprintf('abgebrochen in Schritt %d/%d: %s - PMs regeln selbständig auf %g °C weiter (von Hand ausschalten)', ...
                                autoRun.pc, autoStepCount(), reason, AUTO_END_TEMP_DEGC));
                autoCleanup(sprintf('Automatik abgebrochen (%s) - PMs regeln auf %g °C', reason, AUTO_END_TEMP_DEGC), COLOR_TEXT_ERROR);
            otherwise
                autoLog(sprintf('abgebrochen in Schritt %d/%d: %s', autoRun.pc, autoStepCount(), reason));
                autoReturnToEndTemp(sprintf('Automatik abgebrochen (%s)', reason), COLOR_TEXT_ERROR);
        end
    end

    function autoSetEndTemp()
        for k = autoRun.cells
            sendCommand(sprintf('PMSET;%d;%d', k, round(AUTO_END_TEMP_DEGC * CENTI)));
            sendCommand(sprintf('PMSTART;%d', k));
        end
    end

    % temperierte Zellen auf die Endtemperatur bringen; autoCheckReturn schaltet danach die Regelung aus
    function autoReturnToEndTemp(summary, color)
        autoRun.state      = 'RETURN';
        autoRun.endSummary = summary;
        autoRun.endColor   = color;
        autoRun.stepStart  = datetime('now');
        autoSetEndTemp();
        sp = autoRun.setpoints;
        sp(autoRun.cells) = AUTO_END_TEMP_DEGC;
        autoRecordSetpoints(sp);
        if ~isempty(autoRun.cells)
            autoLog(sprintf('Zellen werden auf %g °C temperiert, danach wird die Temperaturregelung ausgeschaltet', AUTO_END_TEMP_DEGC));
        end
        set(hAutoStop, 'String', 'Temperierung sofort aus');
        if ~isRunning(autoTimer)
            start(autoTimer);
        end
    end

    function autoCheckReturn()
        nowT = datetime('now');
        temps = AUTO_END_TEMP_DEGC * ones(1, autoRun.n);
        % Regelgroesse des PM statt Tab-Sensor: der Tab kann dauerhaft vom Sollwert abweichen
        [dev, problem] = autoDeviations(temps, nowT, AUTO_CRITERION_PM);
        status = sprintf('%s - Zellen auf %g °C (seit %s), Abweichung T Ist %s K', autoRun.endSummary, AUTO_END_TEMP_DEGC, ...
                         minSec(seconds(nowT - autoRun.stepStart)), deviationList(dev));
        color = 'k';
        if ~isempty(problem)
            status = [status ' - ' problem];
            color = COLOR_TEXT_ERROR;
        end
        set(hAutoStatus, 'String', status, 'TooltipString', status, 'ForegroundColor', color);
        if isempty(problem) && all(abs(dev) < AUTO_RETURN_TOL_K)
            autoStopPms();
            if isempty(autoRun.cells)
                autoCleanup(autoRun.endSummary, autoRun.endColor);
                return;
            end
            autoLog(sprintf('%g °C erreicht (nach %s) - Temperaturregelung ausgeschaltet', AUTO_END_TEMP_DEGC, ...
                            minSec(seconds(nowT - autoRun.stepStart))));
            autoCleanup(sprintf('%s - %g °C erreicht, Temperaturregelung aus', autoRun.endSummary, AUTO_END_TEMP_DEGC), ...
                        autoRun.endColor);
        end
    end

    function autoStopPms()
        for k = autoRun.cells
            sendCommand(sprintf('PMSTOP;%d', k));
        end
    end

    function autoCleanup(statusText, color)
        if ~isempty(autoTimer) && isvalid(autoTimer)
            stop(autoTimer);
        end
        autoLog(['Ende: ' statusText], false);
        autoGuiLog(['Automatik beendet: ' statusText]);
        autoRun.state = 'IDLE';
        viewReturnAt = NaT;
        if isfield(autoRun, 'eisEndT')               % abgebrochene Messung: Ende = Ende der Automatik
            autoRun.eisEndT(isnan(autoRun.eisEndT)) = seconds(datetime('now') - autoRun.tStart);
        end
        if strcmp(plotView, 'temp')
            tempPlotUpdate();                        % Endstand
        end
        autoSaveHistory(true);                       % Aufzeichnung und Diagramm in den Ordner des Laufs
        set(hAutoStop, 'String', 'Automatik abbrechen');
        setAutoLock(false);
        updateEisButtons(mmBusy);
        set(hAutoStatus, 'String', statusText, 'TooltipString', statusText, 'ForegroundColor', color);
        autoRun.guiLogActive = false;                % GUI-Log des Laufs abgeschlossen
    end

    % Meldung ins GUI-Log (optional) und in die Ablaufdatei des Laufs
    function autoLog(msg, showInGui)
        if nargin < 2
            showInGui = true;
        end
        if showInGui
            logMsg(['Automatik: ' msg]);
        end
        if isempty(autoRun.folder)
            return;
        end
        fid = fopen(fullfile(autoRun.folder, AUTO_LOG_FILE), 'a', 'n', 'UTF-8');
        if fid > 0
            fprintf(fid, '%s  %s\n', char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss')), msg);
            fclose(fid);
        end
    end

    % waehrend der Automatik jede Zeile des GUI-Logs (Befehle, Antworten, Fehler, Dateien) mit Datum
    % in GUI-Log.txt im Ordner des Laufs anhaengen - laufend, damit bei einem Absturz nichts fehlt
    function autoGuiLog(msg)
        if ~isfield(autoRun, 'guiLogActive') || ~autoRun.guiLogActive || isempty(autoRun.folder)
            return;
        end
        fid = fopen(fullfile(autoRun.folder, AUTO_GUI_LOG_FILE), 'a', 'n', 'UTF-8');
        if fid > 0
            fprintf(fid, '%s  %s\n', char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss')), msg);
            fclose(fid);
        end
    end

    function writeProfileFile(filePath, run)
        fid = fopen(filePath, 'w', 'n', 'UTF-8');
        if fid < 0
            logMsg(['Automatik: Datei der Schrittliste nicht schreibbar: ' filePath]);
            return;
        end
        s = run.job.info.settings;
        fprintf(fid, '# Schrittliste der Automatik\n');
        fprintf(fid, '# Start: %s\n', char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss')));
        fprintf(fid, '# Stabil bei: %s, Sensor: %s\n', stableText(run), AUTO_CRITERION_TEXT{run.criterion});
        fprintf(fid, '# EIS-Einstellungen: Frequenzindex %d..%d, Amplitude %s, Signalform %s, Mittelung %d, Messdauer %s\n', ...
                s.fStart, s.fStop, s.amplitude, s.waveform, s.averages, s.measTime);
        lines = programToText(run.program);
        fprintf(fid, '%s\n', lines{:});
        fclose(fid);
    end

    function s = autoTargetText(t)
        switch t
            case 'ALL',  s = 'alle Zellen';
            case 'ALLS', s = 'alle Zellen + Stack';
            otherwise,   s = targetText(t);
        end
    end

    function s = cellList(cells)
        s = strjoin(arrayfun(@(k) cellLabel(k), cells, 'UniformOutput', false), ', ');
    end

    function s = deviationList(dev)
        s = strjoin(arrayfun(@(x) sprintf('%+.2f', x), dev, 'UniformOutput', false), ' / ');
    end

    function s = minSec(sec)
        sec = max(0, floor(sec));
        s = sprintf('%d:%02d', floor(sec / SECONDS_PER_MINUTE), mod(sec, SECONDS_PER_MINUTE));
    end

    %% =========================================================================
    %  Schrittliste: Text <-> Struktur
    %  =========================================================================
    % Textformat: ein Schritt je Zeile (eine fuehrende Nummer "3." wird ignoriert, Zeilen mit
    % '#' sind Kommentare, Dezimalpunkt):
    %   Temperatur: Zelle 1 = 25, Zelle 2 = 35     (nicht genannte Zellen: unveraendert)
    %   Temperatur: alle = 25
    %   Warten: 5 min                              (auch "30 s" oder "1.5 h")
    %   EIS: alle Zellen                           (Zelle k, Stack, alle Zellen, alle Zellen + Stack)
    %   Wiederholen: ab Schritt 6, insgesamt 13-mal (Schritte 6 bis zum Schritt davor)
    % Alte Temperaturprofile ("Zelle 1: 25, 15, 5") werden beim Einlesen umgewandelt:
    % je Profilschritt ein Temperaturschritt und eine EIS-Messung (Ziel aus dem EIS-Panel).

    function st = newStep(type, n)
        st = struct('type', type, 'temps', nan(1, n), 'minutes', NaN, 'target', '', 'from', NaN, 'count', NaN, ...
                    'precond', STEP_PRE_DEFAULT);
        switch type
            case {STEP_TEMP, STEP_SET}, st.temps = DEFAULT_TSET_DEGC * ones(1, n);
            case STEP_WAIT,   st.minutes = AUTO_WAIT_DEFAULT_MIN;
            case STEP_EIS,    st.target = 'ALL';
            case STEP_IVAL,   st.target = 'ALL';  st.minutes = AUTO_IVAL_DEFAULT_MIN;  st.count = AUTO_IVAL_DEFAULT_COUNT;
            case STEP_REPEAT, st.from = 1;  st.count = AUTO_REPEAT_DEFAULT;
        end
    end

    function lines = programToText(P)
        lines = arrayfun(@(i) sprintf('%d. %s', i, stepToText(P(i))), 1:numel(P), 'UniformOutput', false);
    end

    function s = stepToText(st)
        switch st.type
            case {STEP_TEMP, STEP_SET}
                key = 'Temperatur';
                if strcmp(st.type, STEP_SET)
                    key = 'Sollwert';
                end
                set_ = find(~isnan(st.temps));
                if ~isempty(set_) && numel(set_) == numel(st.temps) && all(st.temps == st.temps(1))
                    s = sprintf('%s: alle = %g', key, st.temps(1));
                else
                    s = [key ': ' strjoin(arrayfun(@(k) sprintf('Zelle %d = %g', k, st.temps(k)), set_, ...
                                                   'UniformOutput', false), ', ')];
                end
            case STEP_WAIT
                s = ['Warten: ' formatDuration(st.minutes)];
            case STEP_EIS
                s = ['EIS: ' autoTargetText(st.target) stepPrecondText(st)];
            case STEP_IVAL
                s = sprintf('EIS-Intervall: %s, alle %s, %d-mal%s', autoTargetText(st.target), formatDuration(st.minutes), ...
                            st.count, stepPrecondText(st));
            case STEP_REPEAT
                s = sprintf('Wiederholen: ab Schritt %d, insgesamt %d-mal', st.from, st.count);
            otherwise
                s = '?';
        end
    end

    function s = stepShortText(st)
        switch st.type
            case STEP_TEMP
                set_ = find(~isnan(st.temps));
                s = ['T ' strjoin(arrayfun(@(k) sprintf('%g', st.temps(k)), set_, 'UniformOutput', false), '/') ' °C'];
            case STEP_SET
                set_ = find(~isnan(st.temps));
                s = ['Soll ' strjoin(arrayfun(@(k) sprintf('%g', st.temps(k)), set_, 'UniformOutput', false), '/') ' °C'];
            case STEP_WAIT,   s = formatDuration(st.minutes);
            case STEP_EIS,    s = ['EIS ' autoTargetText(st.target) stepPrecondText(st)];
            case STEP_IVAL,   s = sprintf('EIS %s alle %s ×%d%s', autoTargetText(st.target), formatDuration(st.minutes), ...
                                          st.count, stepPrecondText(st));
            case STEP_REPEAT, s = sprintf('ab %d ×%d', st.from, st.count);
            otherwise,        s = '?';
        end
    end

    % nBm: Zahl der BMs (EIS-Ziele), n: Zahl der Zellen mit BM und PM (Temperaturvorgaben)
    function [P, msg] = parseProgramText(txt, nBm, n)
        P = struct('type', {}, 'temps', {}, 'minutes', {}, 'target', {}, 'from', {}, 'count', {}, 'precond', {});
        msg = '';
        if ischar(txt)
            txt = cellstr(txt);                          % mehrzeiliges Edit-Feld: Zeichenmatrix
        end
        txt = splitlines(strjoin(reshape(cellstr(txt), 1, []), newline));
        lines = {};
        for i = 1:numel(txt)
            line = strtrim(txt{i});
            if ~isempty(line) && line(1) ~= '#'
                lines{end + 1} = line; %#ok<AGROW>
            end
        end
        if isempty(lines)
            msg = 'Schrittliste ist leer';
            return;
        end
        if isempty(regexpi(strjoin(lines, newline), STEP_KEYWORD_PATTERN, 'once', 'lineanchors'))
            [P, msg] = convertOldProfile(lines, nBm, n);     % altes Temperaturprofil
            return;
        end
        for i = 1:numel(lines)
            line = regexprep(lines{i}, '^\d+\s*[.):]\s*', '');   % fuehrende Schrittnummer
            colon = strfind(line, ':');
            if isempty(colon)
                msg = sprintf('Zeile "%s": Schritttyp fehlt (Temperatur:, Sollwert:, Warten:, EIS:, EIS-Intervall:, Wiederholen:)', lines{i});
                return;
            end
            key  = lower(strtrim(line(1:colon(1) - 1)));
            rest = strtrim(line(colon(1) + 1:end));
            switch key
                case {'temperatur', 'temp', 't'}
                    [st, err] = parseTempStep(rest, n);
                case {'sollwert', 'soll'}                   % wie Temperatur, aber ohne Warten
                    [st, err] = parseTempStep(rest, n);
                    st.type = STEP_SET;
                case {'warten', 'wartezeit', 'pause'}
                    [st, err] = parseWaitStep(rest, n);
                case {'eis', 'messung', 'eis-messung'}
                    [rest, pre] = stripPrecond(rest);
                    [st, err] = parseEisStep(rest, nBm, n);
                    st.precond = pre;
                case {'eis-intervall', 'intervall'}
                    [rest, pre] = stripPrecond(rest);
                    [st, err] = parseIvalStep(rest, nBm, n);
                    st.precond = pre;
                case {'wiederholen', 'wiederholung'}
                    [st, err] = parseRepeatStep(rest, n);
                otherwise
                    err = sprintf('Schritttyp "%s" unbekannt', key);
            end
            if ~isempty(err)
                msg = sprintf('Zeile "%s": %s', lines{i}, err);
                return;
            end
            P(end + 1) = st; %#ok<AGROW>
        end
        msg = checkProgram(P, nBm, n);
    end

    function [st, err] = parseTempStep(rest, n)
        st = newStep(STEP_TEMP, n);
        st.temps = nan(1, n);
        err = '';
        parts = strtrim(regexp(rest, '[,;]', 'split'));
        parts = parts(~cellfun(@isempty, parts));
        pos = 0;                                         % Zaehler fuer Werte ohne Zellangabe
        for p = 1:numel(parts)
            item = parts{p};
            eq = strfind(item, '=');
            if isempty(eq)
                pos = pos + 1;
                cells = pos;
                value = item;
            else
                label = lower(strtrim(item(1:eq(1) - 1)));
                value = item(eq(1) + 1:end);
                if ~isempty(regexp(label, '^(alle|all)$', 'once'))
                    cells = 1:n;
                else
                    tok = regexp(label, '^(?:zelle|z)\s*(\d+)$', 'tokens', 'once');
                    if isempty(tok)
                        err = sprintf('"%s" nicht erkannt (z. B. "Zelle 1 = 25" oder "alle = 25")', item);
                        return;
                    end
                    cells = str2double(tok{1});
                end
            end
            value = strtrim(regexprep(value, '°?\s*C$', ''));
            if strcmp(value, '-')
                continue;                                % Zelle bleibt unveraendert
            end
            v = str2double(value);
            if isnan(v)
                err = sprintf('"%s": keine Zahl', item);
                return;
            end
            if any(cells < 1 | cells > n)
                err = sprintf('nur Zelle 1 bis %d haben BM und PM', n);
                return;
            end
            st.temps(cells) = v;
        end
    end

    function [st, err] = parseWaitStep(rest, n)
        st = newStep(STEP_WAIT, n);
        err = '';
        st.minutes = parseDuration(rest);
        if isnan(st.minutes)
            err = 'Wartezeit nicht erkannt (z. B. "5 min", "30 s", "1.5 h", "500 ms")';
        end
    end

    % Zusatz ", mit Vorlauf" / ", ohne Vorlauf" am Ende eines EIS-Schritts abtrennen
    function [rest, pre] = stripPrecond(rest)
        pre = STEP_PRE_DEFAULT;
        tok = regexpi(rest, '^(.*?)[,;]?\s*(mit|ohne)\s+vorlauf\s*$', 'tokens', 'once');
        if isempty(tok)
            return;
        end
        rest = strtrim(tok{1});
        if strcmpi(tok{2}, 'mit')
            pre = STEP_PRE_ON;
        else
            pre = STEP_PRE_OFF;
        end
    end

    function s = stepPrecondText(st)
        s = '';
        if isfield(st, 'precond') && st.precond == STEP_PRE_ON
            s = ', mit Vorlauf';
        elseif isfield(st, 'precond') && st.precond == STEP_PRE_OFF
            s = ', ohne Vorlauf';
        end
    end

    % Vorlauf eines EIS-Schritts (erste Messung eines EIS-Intervalls): Schritt-Einstellung, sonst Haken
    function pre = stepPrecondBase(st)
        switch st.precond
            case STEP_PRE_ON,  pre = true;
            case STEP_PRE_OFF, pre = false;
            otherwise,         pre = logical(autoRun.job.precond);
        end
    end

    % Zeitangabe "500 ms", "30 s", "5 min", "1.5 h" (ohne Einheit: min) -> Minuten, sonst NaN
    function v = parseDuration(txt)
        v = NaN;
        tok = regexpi(strtrim(strrep(char(txt), ',', '.')), '^([\d.]+)\s*(ms|s|sek|min|m|h|std)?\.?$', 'tokens', 'once');
        if isempty(tok)
            return;
        end
        v = str2double(tok{1});
        switch lower(tok{2})
            case 'ms',          v = v / (SECONDS_PER_MINUTE * MS_PER_SECOND);
            case {'s', 'sek'},  v = v / SECONDS_PER_MINUTE;
            case {'h', 'std'},  v = v * MINUTES_PER_HOUR;
        end
    end

    % Minuten -> Text in passender Einheit (ms, s, min, h)
    function s = formatDuration(minutes)
        if minutes * SECONDS_PER_MINUTE < 1
            u = 1;
        elseif minutes < 1
            u = 2;
        elseif minutes < MINUTES_PER_HOUR || mod(minutes, MINUTES_PER_HOUR) ~= 0
            u = 3;
        else
            u = 4;
        end
        s = sprintf('%g %s', round(minutes / DURATION_UNIT_MIN(u), 6), DURATION_UNITS{u});
    end

    % "alle Zellen, alle 1 min, 30-mal" (Ziel wie bei EIS, Intervall mit Einheit, Anzahl)
    function [st, err] = parseIvalStep(rest, nBm, n)
        st = newStep(STEP_IVAL, n);
        err = '';
        parts = strtrim(regexp(rest, '[,;]', 'split'));
        parts = parts(~cellfun(@isempty, parts));
        if numel(parts) ~= 3
            err = 'erwartet: "<Ziel>, alle <Zeit>, <Anzahl>-mal", z. B. "Zelle 1, alle 1 min, 30-mal"';
            return;
        end
        [e, err] = parseEisStep(parts{1}, nBm, n);
        if ~isempty(err)
            return;
        end
        st.target = e.target;
        tok = regexpi(parts{2}, '^(?:alle\s+)?(.+)$', 'tokens', 'once');
        st.minutes = parseDuration(tok{1});
        if isnan(st.minutes)
            err = sprintf('Intervall "%s" nicht erkannt (z. B. "alle 30 s", "alle 1 min")', parts{2});
            return;
        end
        tok = regexpi(parts{3}, '^(\d+)\s*(-?\s*mal|x|×)?$', 'tokens', 'once');
        if isempty(tok)
            err = sprintf('Anzahl "%s" nicht erkannt (z. B. "30-mal")', parts{3});
            return;
        end
        st.count = str2double(tok{1});
    end

    function [st, err] = parseEisStep(rest, nBm, n)
        st = newStep(STEP_EIS, n);
        err = '';
        r = lower(regexprep(strtrim(rest), '\s+', ' '));
        tok = regexp(r, '^(?:zelle|z)\s*(\d+)$', 'tokens', 'once');
        if ~isempty(tok)
            k = str2double(tok{1});
            if k < 1 || k > nBm
                err = sprintf('es gibt nur Zelle 1 bis %d', nBm);
                return;
            end
            st.target = sprintf('C%d', k);
        elseif strcmp(r, 'stack')
            st.target = 'S';
        elseif ~isempty(regexp(r, '^(alle( zellen)? ?\+ ?stack|alls)$', 'once'))
            st.target = 'ALLS';
        elseif ~isempty(regexp(r, '^(alle( zellen)?|all)$', 'once'))
            st.target = 'ALL';
        else
            err = 'Ziel nicht erkannt (Zelle k, Stack, alle Zellen, alle Zellen + Stack)';
        end
    end

    function [st, err] = parseRepeatStep(rest, n)
        st = newStep(STEP_REPEAT, n);
        err = '';
        nums = str2double(regexp(rest, '\d+', 'match'));
        if numel(nums) ~= 2
            err = 'erwartet: "ab Schritt <Nr>, insgesamt <Anzahl>-mal"';
            return;
        end
        st.from  = nums(1);
        st.count = nums(2);
    end

    % altes Format (eine Zeile je Zelle) -> je Profilschritt Temperatur + EIS (Ziel aus dem EIS-Panel)
    function [P, msg] = convertOldProfile(lines, nBm, n)
        P = struct('type', {}, 'temps', {}, 'minutes', {}, 'target', {}, 'from', {}, 'count', {}, 'precond', {});
        [T, msg] = parseOldProfileText(lines, n);
        if ~isempty(msg)
            msg = ['weder Schrittliste noch altes Temperaturprofil: ' msg];
            return;
        end
        target = panelTarget();
        for s = 1:size(T, 1)
            st = newStep(STEP_TEMP, n);
            st.temps = T(s, :);
            P(end + 1) = st; %#ok<AGROW>
            st = newStep(STEP_EIS, n);
            st.target = target;
            P(end + 1) = st; %#ok<AGROW>
        end
        msg = checkProgram(P, nBm, n);
    end

    % EIS-Ziel, das im EIS-Panel unter "Messung" gewaehlt ist
    function t = panelTarget()
        nBm = numel(cfg.bmAddr);
        sel = get(hTarget, 'Value');
        if sel <= nBm
            t = sprintf('C%d', sel);
        elseif sel == nBm + 1
            t = 'S';
        elseif sel == nBm + 2
            t = 'ALL';
        else
            t = 'ALLS';
        end
    end

    % altes Temperaturprofil: "Zelle 1: 25, 15, 5" / "alle: 25, 15" / Zeile ohne Bezeichnung
    function [P, msg] = parseOldProfileText(lines, n)
        P = [];  msg = '';
        cols = cell(1, n);
        nextCol = 1;
        for i = 1:numel(lines)
            line = lines{i};
            label = '';
            values = line;
            colon = strfind(line, ':');
            if ~isempty(colon)
                label  = strtrim(line(1:colon(1) - 1));
                values = line(colon(1) + 1:end);
            end
            parts = regexp(strtrim(values), '[,;\s]+', 'split');
            parts = parts(~cellfun(@isempty, parts));
            v = str2double(parts);
            if isempty(v) || any(isnan(v))
                msg = sprintf('Zeile "%s" nicht erkannt', line);
                return;
            end
            if isempty(label)
                targets = nextCol;
            elseif ~isempty(regexpi(label, '^(alle|all)\>', 'once'))
                targets = 1:n;
            else
                tok = regexpi(label, '^(?:zelle|cell|z)\s*(\d+)', 'tokens', 'once');
                if isempty(tok)
                    msg = sprintf('Zeile "%s": Bezeichnung nicht erkannt', line);
                    return;
                end
                targets = str2double(tok{1});
            end
            if any(targets < 1 | targets > n)
                msg = sprintf('Zeile "%s": es gibt nur Zelle 1 bis %d', line, n);
                return;
            end
            for c = targets
                cols{c} = v(:);
            end
            nextCol = max(targets) + 1;
        end
        missing = cellfun(@isempty, cols);
        if all(missing)
            msg = 'keine Werte';
            return;
        end
        len = max(cellfun(@numel, cols));
        for c = find(missing)
            cols{c} = nan(len, 1);                       % Zelle ohne Zeile: nicht temperiert
        end
        if any(cellfun(@numel, cols) ~= len)
            msg = 'alle Zellen brauchen gleich viele Schritte';
            return;
        end
        P = [cols{:}];
    end

    function msg = checkProgram(P, nBm, n)
        msg = '';
        if isempty(P)
            msg = 'Schrittliste ist leer';
            return;
        end
        if n == 0 && any(ismember({P.type}, {STEP_TEMP, STEP_SET}))
            msg = 'Temperaturschritt, aber keine Zelle mit BM und PM';
            return;
        end
        for i = 1:numel(P)
            st = P(i);
            switch st.type
                case {STEP_TEMP, STEP_SET}
                    t = st.temps(~isnan(st.temps));
                    if numel(st.temps) ~= n
                        msg = sprintf('Schritt %d: Zahl der Zellen passt nicht (Liste neu laden)', i);
                    elseif isempty(t)
                        msg = sprintf('Schritt %d: keine Solltemperatur angegeben', i);
                    elseif any(t < PROFILE_T_MIN_DEGC | t > PROFILE_T_MAX_DEGC)
                        msg = sprintf('Schritt %d: Solltemperaturen müssen zwischen %g und %g °C liegen', ...
                                      i, PROFILE_T_MIN_DEGC, PROFILE_T_MAX_DEGC);
                    end
                case STEP_WAIT
                    if ~(st.minutes > 0) || st.minutes > AUTO_WAIT_MAX_MIN
                        msg = sprintf('Schritt %d: Wartezeit muss > 0 und <= %g min sein', i, AUTO_WAIT_MAX_MIN);
                    end
                case STEP_EIS
                    if st.target(1) == 'C' && str2double(st.target(2:end)) > nBm
                        msg = sprintf('Schritt %d: %s hat kein BM', i, autoTargetText(st.target));
                    end
                case STEP_IVAL
                    if st.target(1) == 'C' && str2double(st.target(2:end)) > nBm
                        msg = sprintf('Schritt %d: %s hat kein BM', i, autoTargetText(st.target));
                    elseif ~(st.minutes > 0) || st.minutes > AUTO_WAIT_MAX_MIN
                        msg = sprintf('Schritt %d: Intervall muss > 0 und <= %g min sein', i, AUTO_WAIT_MAX_MIN);
                    elseif ~(st.count >= 1 && st.count <= AUTO_IVAL_MAX_COUNT && st.count == round(st.count))
                        msg = sprintf('Schritt %d: Anzahl muss eine ganze Zahl von 1 bis %d sein', i, AUTO_IVAL_MAX_COUNT);
                    end
                case STEP_REPEAT
                    if ~(st.from >= 1 && st.from < i && st.from == round(st.from))
                        msg = sprintf('Schritt %d: Wiederholung muss bei einem früheren Schritt (1 bis %d) beginnen', i, i - 1);
                    elseif ~(st.count >= 1 && st.count <= AUTO_REPEAT_MAX && st.count == round(st.count))
                        msg = sprintf('Schritt %d: Anzahl muss eine ganze Zahl von 1 bis %d sein', i, AUTO_REPEAT_MAX);
                    elseif all(strcmp({P(st.from:i - 1).type}, STEP_REPEAT))
                        msg = sprintf('Schritt %d: der wiederholte Bereich braucht mindestens einen anderen Schritt', i);
                    end
                otherwise
                    msg = sprintf('Schritt %d: unbekannter Schritttyp', i);
            end
            if ~isempty(msg)
                return;
            end
        end
    end

    %% =========================================================================
    %  Temperaturverlauf: Vorschau der Schrittliste und Live-Verfolgung der Automatik
    %  =========================================================================
    % Vorschau (Editor, Fenster "Verlauf ..." vor dem Start): Solltemperaturen in der Reihenfolge
    % des Ablaufs (Wiederholungen ausgerollt) OHNE Zeitachse - wie lange das Temperieren dauert,
    % ist vorher nicht bekannt. EIS-Messungen als senkrechte Linien, Wartezeiten als Text, am
    % Ende Ruecktemperieren auf AUTO_END_TEMP_DEGC.
    % Live (Fenster "Verlauf ..." ab dem Start): ueber der Zeit seit Start die Solltemperatur
    % (hell, breit), die Regeltemperatur des PM (T Ist, dunkel, durchgezogen) und der Tab-Sensor
    % des BM (gestrichelt); EIS-Messungen als senkrechte Linien, rot = jetzt.

    % Aufzeichnung waehrend der Automatik (jede Sekunde aus autoTick)
    function autoRecord()
        if ~isfield(autoRun, 'histN')
            return;
        end
        nowT = datetime('now');
        tTab = nan(1, autoRun.n);  tPm = nan(1, autoRun.n);
        for k = 1:autoRun.n
            [t, valid] = autoCellTemperature(k, nowT, AUTO_CRITERION_TAB);   % Tab-Sensor des BM
            if valid
                tTab(k) = t;
            end
            [t, valid] = autoCellTemperature(k, nowT, AUTO_CRITERION_PM);    % Regelgroesse des PM (T Ist)
            if valid
                tPm(k) = t;
            end
        end
        i = autoRun.histN + 1;
        if i > numel(autoRun.histT)                  % Speicher blockweise erweitern
            autoRun.histT(end + AUTO_HIST_CHUNK, 1) = NaN;
            autoRun.histTab(end + AUTO_HIST_CHUNK, :) = NaN;
            autoRun.histPm(end + AUTO_HIST_CHUNK, :)  = NaN;
        end
        autoRun.histT(i)      = seconds(nowT - autoRun.tStart);
        autoRun.histTab(i, :) = tTab;
        autoRun.histPm(i, :)  = tPm;
        autoRun.histN         = i;
        if seconds(nowT - autoRun.histSaved) >= AUTO_HISTORY_SAVE_S
            autoSaveHistory(false);                  % Zwischenstand (nur Daten)
        end
    end

    % Aufzeichnung als Text in den Ordner des Laufs; withPlot: zusaetzlich Diagramm (.png, .fig)
    function autoSaveHistory(withPlot)
        if ~isfield(autoRun, 'histN') || isempty(autoRun.folder)
            return;
        end
        autoRun.histSaved = datetime('now');
        n = autoRun.n;
        try
            fid = fopen(fullfile(autoRun.folder, AUTO_HISTORY_FILE), 'w');
            assert(fid > 0, 'Datei nicht anlegbar');
            cleanup = onCleanup(@() fclose(fid));
            fprintf(fid, '# Temperaturverlauf der Automatik, Start %s\n', char(autoRun.tStart, 'yyyy-MM-dd HH:mm:ss'));
            fprintf(fid, ['# T_Soll = gesetzter Sollwert (NaN = keine Vorgabe), T_Ist = Regeltemperatur des PM ' ...
                          '(meist PT1000), T_Tab = Tab-Sensor (BM)\n']);
            for i = 1:numel(autoRun.eisT)
                fprintf(fid, '# EIS-Messung M%d: t = %.0f s bis %.0f s\n', i, autoRun.eisT(i), autoRun.eisEndT(i));
            end
            fprintf(fid, '%10s\t%-19s', 't/s', 'Zeit');
            for k = 1:n
                fprintf(fid, '\tT_Soll%d/degC\tT_Ist%d/degC\tT_Tab%d/degC', k, k, k);
            end
            fprintf(fid, '\n');
            for i = 1:autoRun.histN
                t = autoRun.histT(i);
                sp = nan(1, n);
                j = find(autoRun.spT <= t, 1, 'last');   % zu diesem Zeitpunkt gueltiger Sollwert
                if ~isempty(j)
                    sp = autoRun.spVal(j, :);
                end
                fprintf(fid, '%10.0f\t%s', t, char(autoRun.tStart + seconds(t), 'yyyy-MM-dd''T''HH:mm:ss'));
                fprintf(fid, '\t%.2f\t%.2f\t%.2f', [sp; autoRun.histPm(i, :); autoRun.histTab(i, :)]);
                fprintf(fid, '\n');
            end
            clear cleanup;
            if withPlot
                f = figure('Visible', 'off', 'Units', 'pixels', 'Position', [0 0 AUTO_PLOT_FIG_SIZE_PX]);
                a = axes(f);
                drawLiveHistory(a);
                base = fullfile(autoRun.folder, AUTO_HISTORY_PLOT);
                try
                    exportgraphics(a, [base '.png'], 'Resolution', AUTO_HISTORY_PNG_DPI);
                catch
                    saveas(f, [base '.png']);            % aeltere MATLAB-Versionen
                end
                set(f, 'CreateFcn', 'set(gcbo, ''Visible'', ''on'')');   % .fig geht beim Oeffnen sichtbar auf
                savefig(f, [base '.fig']);
                delete(f);
                autoLog(sprintf('Temperaturverlauf gespeichert: %s (.txt, .png, .fig)', base), false);
            end
        catch ex
            logMsg(['Automatik: Temperaturverlauf nicht gespeichert: ' ex.message]);
        end
    end

    function autoRecordSetpoints(sp)
        if ~isfield(autoRun, 'spT')
            return;
        end
        autoRun.spT(end + 1, 1)   = seconds(datetime('now') - autoRun.tStart);
        autoRun.spVal(end + 1, :) = sp;
    end

    % Schrittliste in Ablaufreihenfolge ausrollen (Wiederholungen wie autoRunStep).
    % Position x = 1, 2, ... je ausgefuehrtem Schritt (ohne Wiederholen-Schritte), am Ende
    % "Ende" (Ruecktemperieren). xs/spp: Positionen mit den ab dort geltenden Sollwerten,
    % stepNo: Nummer des Schritts in der Liste je Position.
    function q = planSequence(P, n)
        q = struct('xs', zeros(0, 1), 'spp', zeros(0, n), 'eisX', zeros(0, 1), 'eisTarget', {{}}, ...
                   'waitX', zeros(0, 1), 'waitMin', zeros(0, 1), 'stepNo', zeros(0, 1), 'xEnd', 0);
        rd = zeros(1, numel(P));
        sp = nan(1, n);
        pc = 1;  x = 0;
        for guard = 1:PLAN_MAX_STEPS %#ok<FXUP>
            if pc > numel(P)
                break;
            end
            st = P(pc);
            if strcmp(st.type, STEP_REPEAT)
                done = rd(pc) + 1;
                if done < st.count
                    rd(pc) = done;
                    rd(st.from:pc - 1) = 0;
                    pc = st.from;
                else
                    rd(pc) = 0;
                    pc = pc + 1;
                end
                continue;
            end
            x = x + 1;
            q.stepNo(x, 1) = pc;
            switch st.type
                case {STEP_TEMP, STEP_SET}
                    set_ = ~isnan(st.temps);
                    sp(set_) = st.temps(set_);
                    q.xs(end + 1, 1) = x;  q.spp(end + 1, :) = sp;
                case STEP_WAIT
                    q.waitX(end + 1, 1) = x;  q.waitMin(end + 1, 1) = st.minutes;
                case STEP_EIS
                    q.eisX(end + 1, 1) = x;  q.eisTarget{end + 1} = ['EIS ' eisShortText(st.target) stepPrecondText(st)];
                case STEP_IVAL
                    q.eisX(end + 1, 1) = x;
                    q.eisTarget{end + 1} = sprintf('EIS %s alle %s ×%d%s', eisShortText(st.target), ...
                                                   formatDuration(st.minutes), st.count, stepPrecondText(st));
            end
            pc = pc + 1;
        end
        x = x + 1;                                       % Ende: zuruecktemperieren
        sp(~isnan(sp)) = AUTO_END_TEMP_DEGC;
        q.xs(end + 1, 1) = x;  q.spp(end + 1, :) = sp;
        q.xEnd = x;
    end

    function s = eisShortText(t)
        switch t
            case 'S',    s = 'Stack';
            case 'ALL',  s = 'alle';
            case 'ALLS', s = 'alle + Stack';
            otherwise,   s = sprintf('Zelle %s', t(2:end));
        end
    end

    % Vorschau der Schrittliste: Solltemperaturen je Zelle in Ablaufreihenfolge, ohne Zeitachse
    function drawPlanPreview(a, P, n)
        cla(a);  legend(a, 'off');
        hold(a, 'on'); grid(a, 'on'); box(a, 'on');
        if isempty(P)
            title(a, 'keine Schritte', 'FontWeight', 'normal');
            return;
        end
        q = planSequence(P, n);
        colors = get(a, 'ColorOrder');
        vals = q.spp(isfinite(q.spp));
        if isempty(vals)
            yl = [PROFILE_T_MIN_DEGC PROFILE_T_MAX_DEGC];
        else
            yl = [floor(min(vals)) - PLAN_Y_MARGIN_K, ceil(max(vals)) + PLAN_Y_MARGIN_K];
        end
        for k = 1:n
            c = colors(mod(k - 1, size(colors, 1)) + 1, :);
            stairs(a, [q.xs; q.xEnd + 1] - 0.5, [q.spp(:, k); q.spp(end, k)], '-', 'Color', c, ...
                   'LineWidth', PLAN_LINE_W_SOLL, 'DisplayName', sprintf('Zelle %d Soll', k));
        end
        for i = 1:numel(q.eisX)
            line(a, q.eisX(i) * [1 1], yl, 'Color', PLAN_COLOR_EIS, 'LineStyle', '--', 'HandleVisibility', 'off');
            text(a, q.eisX(i), yl(2), [' ' q.eisTarget{i}], 'Color', PLAN_COLOR_EIS, ...
                 'FontSize', PLAN_FONT_SMALL, 'Rotation', 90, 'HorizontalAlignment', 'right', 'VerticalAlignment', 'top');
        end
        for i = 1:numel(q.waitX)
            text(a, q.waitX(i), yl(1), [' warten ' formatDuration(q.waitMin(i))], 'Color', PLAN_COLOR_EIS, ...
                 'FontSize', PLAN_FONT_SMALL, 'Rotation', 90, 'HorizontalAlignment', 'left', 'VerticalAlignment', 'middle');
        end
        ylim(a, yl);
        xlim(a, [0.5, q.xEnd + 0.5]);
        if q.xEnd <= PLAN_MAX_TICK_LABELS
            labels = [arrayfun(@(v) sprintf('%d', v), q.stepNo', 'UniformOutput', false), {'Ende'}];
            set(a, 'XTick', 1:q.xEnd, 'XTickLabel', labels);
            xlabel(a, 'Schritt');
        else
            set(a, 'XTickMode', 'auto', 'XTickLabelMode', 'auto');
            xlabel(a, 'Schritt (Wiederholungen ausgerollt)');
        end
        ylabel(a, 'T Soll [°C]');
        title(a, sprintf('Vorschau: Solltemperaturen im Ablauf, am Ende %g °C', AUTO_END_TEMP_DEGC), ...
              'FontWeight', 'normal');
        legend(a, 'Location', 'best', 'Interpreter', 'none');
    end

    % Live-Verlauf der laufenden bzw. letzten Automatik ueber der Zeit seit Start
    function drawLiveHistory(a)
        cla(a);  legend(a, 'off');
        hold(a, 'on'); grid(a, 'on'); box(a, 'on');
        set(a, 'XTickMode', 'auto', 'XTickLabelMode', 'auto');
        n = autoRun.n;
        colors = get(a, 'ColorOrder');
        histT  = autoRun.histT(1:autoRun.histN);
        histTab = autoRun.histTab(1:autoRun.histN, :);
        histPm  = autoRun.histPm(1:autoRun.histN, :);
        spT = autoRun.spT;  spVal = autoRun.spVal;  eisT = autoRun.eisT;
        running = autoRunning();
        if running
            endS = seconds(datetime('now') - autoRun.tStart);
        else
            endS = max([histT; spT; eisT; 0]);
        end
        if endS / SECONDS_PER_MINUTE > PLAN_HOURS_FROM_MIN
            scale = 1 / (SECONDS_PER_MINUTE * SECONDS_PER_MINUTE);  unit = 'h';
        else
            scale = 1 / SECONDS_PER_MINUTE;  unit = 'min';
        end
        vals = [histTab(:); histPm(:); spVal(:)];
        vals = vals(isfinite(vals));
        if isempty(vals)
            yl = [PROFILE_T_MIN_DEGC PROFILE_T_MAX_DEGC];
        else
            yl = [floor(min(vals)) - PLAN_Y_MARGIN_K, ceil(max(vals)) + PLAN_Y_MARGIN_K];
        end
        for k = 1:n
            c = colors(mod(k - 1, size(colors, 1)) + 1, :);
            if ~isempty(spT)                             % Soll: hell und breit im Hintergrund
                stairs(a, [spT; max(endS, spT(end))] * scale, [spVal(:, k); spVal(end, k)], '-', ...
                       'Color', c + (1 - c) * PLAN_LIGHTEN_SOLL, 'LineWidth', PLAN_LINE_W_SOLL, ...
                       'DisplayName', sprintf('Zelle %d T Soll', k));
            end
            if ~isempty(histT)
                plot(a, histT * scale, histPm(:, k), PLAN_STYLE_PM, 'Color', c, 'LineWidth', PLAN_LINE_W_IST, ...
                     'DisplayName', sprintf('Zelle %d T Ist (PM-Regelung)', k));
                plot(a, histT * scale, histTab(:, k), PLAN_STYLE_TAB, 'Color', c, 'LineWidth', PLAN_LINE_W_IST, ...
                     'DisplayName', sprintf('Zelle %d T Tab (BM)', k));
            end
        end
        spans = eisSpans(endS);
        for i = 1:size(spans, 1)                         % Messungen grau hinterlegt, hinter den Kurven
            x = spans(i, :) * scale;
            h = patch(a, x([1 2 2 1]), yl([1 1 2 2]), PLAN_COLOR_EIS_AREA, 'EdgeColor', 'none', 'HandleVisibility', 'off');
            uistack(h, 'bottom');
            text(a, x(1), yl(2), sprintf(' M%d', i), 'Color', PLAN_COLOR_EIS, 'FontSize', PLAN_FONT_SMALL, ...
                 'VerticalAlignment', 'top');
        end
        if running
            line(a, endS * scale * [1 1], yl, 'Color', PLAN_COLOR_NOW, 'LineWidth', 1, 'DisplayName', 'jetzt');
        end
        ylim(a, yl);
        xlim(a, [0, max(endS * scale, eps)]);
        xlabel(a, sprintf('t [%s]', unit));
        ylabel(a, 'T [°C]');
        title(a, sprintf('Verlauf der Automatik (Stabilität nach %s)', AUTO_CRITERION_TEXT{autoRun.criterion}), ...
              'FontWeight', 'normal');
        if ~isempty(get(a, 'Children'))
            legend(a, 'Location', 'best', 'Interpreter', 'none');
        end
    end

    % Zeitraeume der EIS-Messungen der Automatik [Beginn Ende] in s seit Start; eine laufende
    % Messung (noch kein EISDONE) reicht bis endS
    function spans = eisSpans(endS)
        spans = zeros(0, 2);
        if ~isfield(autoRun, 'eisT')
            return;
        end
        e = autoRun.eisEndT;
        e(isnan(e)) = endS;
        spans = [autoRun.eisT, e];
    end

    % rechter Diagrammbereich: 'nyquist' oder 'temp' (Temperaturverlauf)
    function showPlotView(view)
        plotView = view;
        isTemp = strcmp(view, 'temp');
        set(pNyquist, 'Visible', onOff(~isTemp));
        set(pTempView, 'Visible', onOff(isTemp));
        set(hViewNyquist, 'Value', ~isTemp);
        set(hViewTemp, 'Value', isTemp);
        if isTemp
            tempPlotUpdate();
        end
    end

    % Temperatur-Log: eine Zeile je Sekunde sammeln, alle TEMP_LOG_FLUSH_S in die Datei schreiben
    function tempLogAdd(nowT, soll, ist, tab, eisOn)
        if get(hTempLog, 'Value') ~= 1
            return;
        end
        n = numel(soll);
        day = char(nowT, 'yyyy-MM-dd');
        if ~strcmp(day, tempLog.day) || n ~= tempLog.n   % neuer Tag / andere Zellenzahl: neue Datei
            tempLogFlush();
            tempLogOpen(nowT, n);
        end
        if isempty(tempLog.file)
            return;
        end
        row = sprintf('%s\t%d', char(nowT, 'yyyy-MM-dd HH:mm:ss'), eisOn);
        row = [row sprintf('\t%.2f\t%.2f\t%.2f', [soll; ist; tab])];
        tempLog.buf{end + 1} = row;
        if isnat(tempLog.last) || seconds(nowT - tempLog.last) >= TEMP_LOG_FLUSH_S
            tempLogFlush();
        end
    end

    % Datei des Tages (bei anderer Zellenzahl mit Uhrzeit im Namen) waehlen, Kopf schreiben
    function tempLogOpen(nowT, n)
        tempLog.day = char(nowT, 'yyyy-MM-dd');
        tempLog.n   = n;
        tempLog.file = '';
        folder = fullfile(get(hFolder, 'String'), TEMP_LOG_SUBFOLDER);
        if ~exist(folder, 'dir') && ~mkdir(folder)
            tempLogWarn(['Ordner nicht anlegbar: ' folder]);
            return;
        end
        file = fullfile(folder, [TEMP_LOG_PREFIX tempLog.day '.txt']);
        if exist(file, 'file') && tempLogFileCells(file) ~= n
            file = fullfile(folder, [TEMP_LOG_PREFIX char(nowT, 'yyyy-MM-dd_HHmmss') '.txt']);
        end
        if ~exist(file, 'file')
            head = sprintf(['# Temperaturlog MM_GUI, angelegt %s\n' ...
                            '# EIS = 1: EIS-Messung laeuft; T_Soll = Sollwert des PM (NaN = Regelung aus), ' ...
                            'T_Ist = Regelgroesse des PM, T_Tab = Tab-Sensor des BM, alle in degC\n' ...
                            '# Zellen: %d\n'], char(nowT, 'yyyy-MM-dd HH:mm:ss'), n);
            cols = sprintf('%-19s\tEIS', 'Zeit');
            for k = 1:n
                cols = [cols sprintf('\tT_Soll%d\tT_Ist%d\tT_Tab%d', k, k, k)]; %#ok<AGROW>
            end
            fid = fopen(file, 'w');
            if fid < 0
                tempLogWarn(['Datei nicht anlegbar: ' file]);
                return;
            end
            fprintf(fid, '%s%s\n', head, cols);
            fclose(fid);
        end
        tempLog.file = file;
    end

    function n = tempLogFileCells(file)
        n = -1;
        fid = fopen(file, 'r');
        if fid < 0
            return;
        end
        for i = 1:TEMP_LOG_HEADER_LINES
            l = fgetl(fid);
            if ~ischar(l)
                break;
            end
            tok = regexp(l, '^# Zellen:\s*(\d+)', 'tokens', 'once');
            if ~isempty(tok)
                n = str2double(tok{1});
                break;
            end
        end
        fclose(fid);
    end

    function tempLogFlush()
        tempLog.last = datetime('now');
        if isempty(tempLog.buf) || isempty(tempLog.file)
            tempLog.buf = {};
            return;
        end
        fid = fopen(tempLog.file, 'a');
        if fid < 0
            tempLogWarn(['Datei nicht beschreibbar: ' tempLog.file]);
        else
            fprintf(fid, '%s\n', tempLog.buf{:});
            fclose(fid);
        end
        tempLog.buf = {};
    end

    function tempLogWarn(msg)
        if ~tempLog.warned                               % nur einmal melden
            logMsg(['Temperatur-Log: ' msg]);
            tempLog.warned = true;
        end
    end

    % Temperaturverlauf im manuellen Betrieb: bei jeder STAT-Antwort (1 s) Tab-Sensor, Regel-
    % temperatur des PM und Sollwert (nur bei eingeschalteter Regelung) aller Zellen merken
    function manualRecord()
        n = numCells;
        nowT = datetime('now');
        if manHist.n ~= n                                % neue Boardliste: Puffer neu anlegen
            manHist = struct('n', n, 't0', nowT, 'N', 0, 't', nan(MAN_HIST_CAP, 1), ...
                             'tab', nan(MAN_HIST_CAP, n), 'ist', nan(MAN_HIST_CAP, n), ...
                             'soll', nan(MAN_HIST_CAP, n), 'eis', zeros(0, 2));
        end
        nowS = seconds(nowT - manHist.t0);
        if manHist.N >= MAN_HIST_CAP                     % voll: alles vor dem Zeitfenster verwerfen
            keep = find(manHist.t(1:manHist.N) >= nowS - MAN_HIST_S);
            if numel(keep) >= MAN_HIST_CAP
                keep = keep(2:end);
            end
            m = numel(keep);
            manHist.t(1:m) = manHist.t(keep);
            manHist.tab(1:m, :) = manHist.tab(keep, :);
            manHist.ist(1:m, :) = manHist.ist(keep, :);
            manHist.soll(1:m, :) = manHist.soll(keep, :);
            manHist.N = m;
            if ~isempty(manHist.eis)
                manHist.eis = manHist.eis(isnan(manHist.eis(:, 2)) | manHist.eis(:, 2) >= nowS - MAN_HIST_S, :);
            end
        end
        tab = nan(1, n);  ist = nan(1, n);  soll = nan(1, n);
        for k = 1:n
            [t, valid] = autoCellTemperature(k, nowT, AUTO_CRITERION_TAB);
            if valid
                tab(k) = t;
            end
            [t, valid] = autoCellTemperature(k, nowT, AUTO_CRITERION_PM);
            if valid
                ist(k) = t;
                if isfield(pmLast(k), 'running') && ~isempty(pmLast(k).running) && pmLast(k).running
                    soll(k) = pmLast(k).tSet;            % Sollwert nur bei laufender Regelung
                end
            end
        end
        tempLogAdd(nowT, soll, ist, tab, mmBusy);
        i = manHist.N + 1;
        manHist.t(i) = nowS;
        manHist.tab(i, :) = tab;  manHist.ist(i, :) = ist;  manHist.soll(i, :) = soll;
        manHist.N = i;
    end

    % Messzeitraum fuer den 60-min-Verlauf: begin = true bei EISBEGIN, false bei EISDONE
    function manualEisSpan(begin)
        if manHist.n < 0
            return;
        end
        nowS = seconds(datetime('now') - manHist.t0);
        isOpen = ~isempty(manHist.eis) && isnan(manHist.eis(end, 2));
        if begin && ~isOpen
            manHist.eis(end + 1, :) = [nowS, NaN];
        elseif ~begin && isOpen
            manHist.eis(end, 2) = nowS;
        end
    end

    % graue Flaechen [Beginn Ende] (Zeilen von x) als ein Patch-Objekt
    function setSpanPatch(h, x, yl)
        k = size(x, 1);
        if k == 0
            set(h, 'Faces', 1:4, 'Vertices', nan(4, 2));
            return;
        end
        v = zeros(4 * k, 2);
        v(1:4:end, :) = [x(:, 1), repmat(yl(1), k, 1)];
        v(2:4:end, :) = [x(:, 2), repmat(yl(1), k, 1)];
        v(3:4:end, :) = [x(:, 2), repmat(yl(2), k, 1)];
        v(4:4:end, :) = [x(:, 1), repmat(yl(2), k, 1)];
        set(h, 'Vertices', v, 'Faces', reshape(1:4 * k, 4, []).');
    end

    function yl = tempLimits(vals)
        vals = vals(isfinite(vals));
        if isempty(vals)
            yl = [PROFILE_T_MIN_DEGC PROFILE_T_MAX_DEGC];
        else
            yl = [floor(min(vals)) - PLAN_Y_MARGIN_K, ceil(max(vals)) + PLAN_Y_MARGIN_K];
        end
    end

    function idx = thinIndex(sel)
        % ausduennen auf hoechstens PLOT_MAX_POINTS, letzter Punkt immer dabei
        idx = sel(1:max(1, ceil(numel(sel) / PLOT_MAX_POINTS)):end);
        if ~isempty(sel) && idx(end) ~= sel(end)
            idx(end + 1) = sel(end);
        end
    end

    % Temperaturverlauf: Grafikobjekte einmal anlegen, danach nur die Daten setzen.
    % mode 'auto' = Lauf der Automatik (Zeit seit Start), 'manual' = letzte 60 min
    function tempPlotInit(n, mode)
        cla(axT);  legend(axT, 'off');
        hold(axT, 'on'); grid(axT, 'on'); box(axT, 'on');
        set(axT, 'XTickMode', 'auto', 'XTickLabelMode', 'auto', 'XLimMode', 'auto', 'YLimMode', 'manual');
        colors = get(axT, 'ColorOrder');
        run = NaT;
        if strcmp(mode, 'auto')
            run = autoRun.tStart;
        end
        tempPlot = struct('ready', true, 'mode', mode, 'run', run, 'n', n, 'soll', gobjects(1, n), ...
                          'ist', gobjects(1, n), 'tab', gobjects(1, n), 'eisLbl', gobjects(1, 0));
        tempPlot.eisArea = patch(axT, 'Faces', 1:4, 'Vertices', nan(4, 2), 'FaceColor', PLAN_COLOR_EIS_AREA, ...
                                 'EdgeColor', 'none', 'HandleVisibility', 'off');   % alle Messungen, hinter den Kurven
        for k = 1:n
            c = colors(mod(k - 1, size(colors, 1)) + 1, :);
            tempPlot.soll(k) = line(axT, NaN, NaN, 'LineStyle', '-', 'Color', c + (1 - c) * PLAN_LIGHTEN_SOLL, ...
                                    'LineWidth', PLAN_LINE_W_SOLL, 'DisplayName', sprintf('Zelle %d T Soll', k));
            tempPlot.ist(k)  = line(axT, NaN, NaN, 'LineStyle', PLAN_STYLE_PM, 'Color', c, 'LineWidth', PLAN_LINE_W_IST, ...
                                    'DisplayName', sprintf('Zelle %d T Ist (PM-Regelung)', k));
            tempPlot.tab(k)  = line(axT, NaN, NaN, 'LineStyle', PLAN_STYLE_TAB, 'Color', c, 'LineWidth', PLAN_LINE_W_IST, ...
                                    'DisplayName', sprintf('Zelle %d T Tab (BM)', k));
        end
        tempPlot.now = xline(axT, 0, 'Color', PLAN_COLOR_NOW, 'HandleVisibility', 'off', ...
                             'Visible', onOff(strcmp(mode, 'auto')));
        if n > 0
            hLeg = [tempPlot.soll; tempPlot.ist; tempPlot.tab];   % je Zelle: Soll, Ist, Tab
            legend(axT, hLeg(:), 'Location', 'northwest', 'Interpreter', 'none', ...
                   'AutoUpdate', 'off');                     % feste Position: kein Neuberechnen bei jedem Update
        end
        ylabel(axT, 'T [°C]');
        if strcmp(mode, 'auto')
            title(axT, sprintf('Verlauf der Automatik (Stabilität nach %s)', AUTO_CRITERION_TEXT{autoRun.criterion}), ...
                  'FontWeight', 'normal');
            xlabel(axT, 't [min]');
        else
            title(axT, sprintf('Temperaturverlauf der letzten %g min', MAN_HIST_S / SECONDS_PER_MINUTE), ...
                  'FontWeight', 'normal');
            xlabel(axT, 't [min]');
        end
    end

    function tempPlotUpdate()
        tempPlotLast = datetime('now');
        try
            if autoRunning() && isfield(autoRun, 'tStart')
                tempPlotUpdateAuto();
            else
                tempPlotUpdateManual();
            end
        catch ex
            tempPlot.ready = false;
            title(axT, ['Verlauf nicht darstellbar: ' ex.message], 'Interpreter', 'none');
        end
    end

    % manueller Betrieb: letzte MAN_HIST_S, x = Minuten relativ zu jetzt
    function tempPlotUpdateManual()
        n = max(manHist.n, 0);
        if ~tempPlot.ready || ~strcmp(tempPlot.mode, 'manual') || tempPlot.n ~= n
            tempPlotInit(n, 'manual');
        end
        if n == 0 || manHist.N == 0
            xlim(axT, [-MAN_HIST_S / SECONDS_PER_MINUTE, 0]);
            return;
        end
        nowS = seconds(datetime('now') - manHist.t0);
        % Zeitachse = bisherige Aufzeichnung, hoechstens MAN_HIST_S (Diagramm immer gefuellt)
        windowMin = max(min(MAN_HIST_S, nowS - manHist.t(1)), 1) / SECONDS_PER_MINUTE;
        xlim(axT, [-windowMin, 0]);
        sel = find(manHist.t(1:manHist.N) >= nowS - MAN_HIST_S);
        idx = thinIndex(sel);
        tx = (manHist.t(idx) - nowS) / SECONDS_PER_MINUTE;
        for k = 1:n
            set(tempPlot.soll(k), 'XData', tx, 'YData', manHist.soll(idx, k));
            set(tempPlot.ist(k),  'XData', tx, 'YData', manHist.ist(idx, k));
            set(tempPlot.tab(k),  'XData', tx, 'YData', manHist.tab(idx, k));
        end
        yl = tempLimits([manHist.tab(sel, :); manHist.ist(sel, :); manHist.soll(sel, :)]);
        spans = manHist.eis;
        if ~isempty(spans)
            spans(isnan(spans(:, 2)), 2) = nowS;              % laufende Messung bis jetzt
            spans = spans(spans(:, 2) >= nowS - MAN_HIST_S, :);
        end
        setSpanPatch(tempPlot.eisArea, max((spans - nowS) / SECONDS_PER_MINUTE, -windowMin), yl);
        ylim(axT, yl);
    end

    % Automatik: Zeit seit Start, Sollwert als Treppe, Messungen M1, M2, ...
    function tempPlotUpdateAuto()
        if ~tempPlot.ready || ~strcmp(tempPlot.mode, 'auto') || ~isequal(tempPlot.run, autoRun.tStart)
            tempPlotInit(autoRun.n, 'auto');
        end
        N = autoRun.histN;
        idx = thinIndex(1:N);
        endS = seconds(datetime('now') - autoRun.tStart);
        if endS / SECONDS_PER_MINUTE > PLAN_HOURS_FROM_MIN
            scale = 1 / (SECONDS_PER_MINUTE * SECONDS_PER_MINUTE);  unit = 'h';
        else
            scale = 1 / SECONDS_PER_MINUTE;  unit = 'min';
        end
        tx = autoRun.histT(idx) * scale;
        for k = 1:autoRun.n
            set(tempPlot.ist(k), 'XData', tx, 'YData', autoRun.histPm(idx, k));
            set(tempPlot.tab(k), 'XData', tx, 'YData', autoRun.histTab(idx, k));
            if ~isempty(autoRun.spT)                     % Treppe der gesetzten Sollwerte bis jetzt
                xs = [autoRun.spT; max(endS, autoRun.spT(end))] * scale;
                ys = autoRun.spVal(:, k);
                sx = reshape([xs(1:end - 1)'; xs(2:end)'], [], 1);
                sy = reshape([ys'; ys'], [], 1);
                set(tempPlot.soll(k), 'XData', sx, 'YData', sy);
            end
        end
        yl = tempLimits([autoRun.histTab(1:N, :); autoRun.histPm(1:N, :); autoRun.spVal]);
        spans = eisSpans(endS) * scale;
        setSpanPatch(tempPlot.eisArea, spans, yl);
        for i = numel(tempPlot.eisLbl) + 1:size(spans, 1)   % Beschriftung neuer Messungen
            tempPlot.eisLbl(i) = text(axT, NaN, NaN, sprintf(' M%d', i), 'Color', PLAN_COLOR_EIS, ...
                                      'FontSize', PLAN_FONT_SMALL, 'VerticalAlignment', 'top');
        end
        for i = 1:numel(tempPlot.eisLbl)
            set(tempPlot.eisLbl(i), 'Position', [spans(i, 1), yl(2), 0]);
        end
        ylim(axT, yl);
        set(tempPlot.now, 'Value', endS * scale);
        xlim(axT, [0, max(endS * scale, eps)]);
        xlabel(axT, sprintf('t [%s]', unit));
    end

    %% =========================================================================
    %  Schrittliste: Editor (Tabelle + Text)
    %  =========================================================================
    % Tabelle: eine Zeile je Schritt. Spalte "Typ" waehlt den Schritttyp; je nach Typ werden
    % die passenden Spalten verwendet (Temperaturen je Zelle, Wartezeit, EIS-Ziel, ab Schritt /
    % Anzahl). Leeres Temperaturfeld = Solltemperatur der Zelle bleibt unveraendert.
    function openProfileEditor()
        if ~isempty(profileEdit.fig) && isvalid(profileEdit.fig)
            figure(profileEdit.fig);                    % schon offen: nach vorne holen
            return;
        end
        if isempty(cfg.bmAddr)
            logMsg('Schrittliste: zuerst verbinden - die Zahl der Zellen kommt vom MM');
            return;
        end
        resizeProgram();
        n = autoCellCount();
        pe = struct();
        pe.P      = autoProgram;
        pe.n      = n;
        pe.nBm    = numel(cfg.bmAddr);
        pe.selRow = [];
        pe.targets = [arrayfun(@(k) sprintf('C%d', k), 1:pe.nBm, 'UniformOutput', false), {'S', 'ALL', 'ALLS'}];
        pe.targetText = cellfun(@autoTargetText, pe.targets, 'UniformOutput', false);
        pe.colTemp   = 1 + (1:n);                        % Spaltenindizes der Tabelle
        pe.colWait   = n + 2;
        pe.colTarget = n + 3;
        pe.colFrom   = n + 4;
        pe.colCount  = n + 5;
        pe.colPre    = n + 6;
        pe.numCols   = n + 6;
        pe.fig = figure('Name', 'Schrittliste (Automatik)', 'NumberTitle', 'off', 'MenuBar', 'none', ...
            'ToolBar', 'none', 'Units', 'pixels', 'Position', [120 120 PROFILE_FIG_SIZE_PX]);
        colNames = [{'Typ'}, arrayfun(@(k) sprintf('Zelle %d [°C]', k), 1:n, 'UniformOutput', false), ...
                    {'Wartezeit / Intervall', 'EIS-Ziel', 'ab Schritt', 'Anzahl', 'Vorlauf'}];
        colFormat = [{STEP_TYPE_TEXT}, repmat({'char'}, 1, n), {'char', pe.targetText, 'char', 'char', STEP_PRE_TEXT}];
        pe.table = uitable(pe.fig, 'Units', 'normalized', 'Position', [0.02 0.42 0.52 0.55], ...
            'ColumnName', colNames, 'ColumnFormat', colFormat, 'ColumnEditable', true(1, numel(colNames)), ...
            'CellEditCallback', @(src, ev) profileCellEdited(ev), ...
            'CellSelectionCallback', @(~, ev) profileCellSelected(ev));
        uicontrol(pe.fig, 'Style', 'text', 'String', 'Neuer Schritt:', 'Units', 'normalized', ...
            'Position', [0.02 0.355 0.08 0.04], 'HorizontalAlignment', 'left');
        pe.newType = uicontrol(pe.fig, 'Style', 'popupmenu', 'String', STEP_TYPE_TEXT, 'Units', 'normalized', ...
            'Position', [0.10 0.36 0.11 0.045]);
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Davor einfügen', 'Units', 'normalized', 'Position', [0.22 0.355 0.095 0.05], ...
            'TooltipString', 'neuen Schritt vor dem markierten Schritt einfügen (ohne Markierung: am Anfang)', ...
            'Callback', @(~, ~) profileInsertStep(PROFILE_INSERT_BEFORE));
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Danach einfügen', 'Units', 'normalized', 'Position', [0.32 0.355 0.095 0.05], ...
            'TooltipString', 'neuen Schritt nach dem markierten Schritt einfügen (ohne Markierung: am Ende)', ...
            'Callback', @(~, ~) profileInsertStep(PROFILE_INSERT_AFTER));
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Löschen', 'Units', 'normalized', 'Position', [0.42 0.355 0.08 0.05], ...
            'TooltipString', 'markierten (sonst letzten) Schritt löschen', 'Callback', @(~, ~) profileRemoveStep());
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', '▲ nach oben', 'Units', 'normalized', 'Position', [0.505 0.355 0.085 0.05], ...
            'TooltipString', 'markierten Schritt eine Position früher ausführen', ...
            'Callback', @(~, ~) profileMoveStep(PROFILE_INSERT_BEFORE));
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', '▼ nach unten', 'Units', 'normalized', 'Position', [0.595 0.355 0.085 0.05], ...
            'TooltipString', 'markierten Schritt eine Position später ausführen', ...
            'Callback', @(~, ~) profileMoveStep(PROFILE_INSERT_AFTER));
        pe.selText = uicontrol(pe.fig, 'Style', 'text', 'String', 'kein Schritt markiert', 'Units', 'normalized', ...
            'Position', [0.69 0.355 0.29 0.04], 'HorizontalAlignment', 'left');
        pe.ax = axes(pe.fig, 'Units', 'normalized', 'Position', [0.60 0.48 0.38 0.46]);
        pe.status = uicontrol(pe.fig, 'Style', 'text', 'String', '', 'Units', 'normalized', 'Position', [0.02 0.30 0.96 0.045], ...
            'HorizontalAlignment', 'left', 'FontWeight', 'bold');
        uicontrol(pe.fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.02 0.235 0.62 0.065], 'HorizontalAlignment', 'left', ...
            'String', sprintf(['Texteingabe: ein Schritt je Zeile, z. B. "Temperatur: Zelle 1 = 25, Zelle 2 = 35", "Warten: 5 min",\n' ...
                               '"EIS: Zelle 1, ohne Vorlauf", "EIS-Intervall: Zelle 1, alle 1 min, 30-mal", "Wiederholen: ab Schritt 6, insgesamt 13-mal"']));
        pe.text = uicontrol(pe.fig, 'Style', 'edit', 'Max', 2, 'Min', 0, 'Units', 'normalized', 'Position', [0.02 0.03 0.62 0.20], ...
            'HorizontalAlignment', 'left', 'FontName', 'Consolas', 'BackgroundColor', 'w');
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Text → Tabelle', 'Units', 'normalized', 'Position', [0.66 0.17 0.15 0.06], ...
            'Callback', @(~, ~) profileTextApply());
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Laden ...', 'Units', 'normalized', 'Position', [0.66 0.10 0.15 0.06], ...
            'TooltipString', 'Schrittliste laden (alte Temperaturprofile werden umgewandelt)', 'Callback', @(~, ~) profileLoad());
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Speichern ...', 'Units', 'normalized', 'Position', [0.66 0.03 0.15 0.06], ...
            'Callback', @(~, ~) profileSave());
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Übernehmen', 'Units', 'normalized', 'Position', [0.83 0.10 0.15 0.06], ...
            'FontWeight', 'bold', 'TooltipString', 'Schrittliste für die Automatik übernehmen', 'Callback', @(~, ~) profileApply());
        uicontrol(pe.fig, 'Style', 'pushbutton', 'String', 'Schließen', 'Units', 'normalized', 'Position', [0.83 0.03 0.15 0.06], ...
            'Callback', @(~, ~) delete(pe.fig));
        profileEdit = pe;
        profileRefresh(true);
    end

    % Tabelle (und auf Wunsch den Text) aus profileEdit.P neu aufbauen
    function profileRefresh(updateText)
        pe = profileEdit;
        P = pe.P;
        numSteps = numel(P);
        if ~isempty(pe.selRow) && pe.selRow > numSteps
            profileEdit.selRow = [];
        end
        sel = profileEdit.selRow;
        data = repmat({''}, numSteps, pe.numCols);
        for i = 1:numSteps
            st = P(i);
            data{i, 1} = STEP_TYPE_TEXT{strcmp(STEP_TYPES, st.type)};
            switch st.type
                case {STEP_TEMP, STEP_SET}
                    for k = 1:pe.n
                        if ~isnan(st.temps(k))
                            data{i, pe.colTemp(k)} = sprintf('%g', st.temps(k));
                        end
                    end
                case STEP_WAIT
                    data{i, pe.colWait} = formatDuration(st.minutes);
                case STEP_EIS
                    data{i, pe.colTarget} = pe.targetText{strcmp(pe.targets, st.target)};
                    data{i, pe.colPre}    = STEP_PRE_TEXT{st.precond + 1};
                case STEP_IVAL
                    data{i, pe.colWait}   = formatDuration(st.minutes);
                    data{i, pe.colTarget} = pe.targetText{strcmp(pe.targets, st.target)};
                    data{i, pe.colCount}  = sprintf('%d', st.count);
                    data{i, pe.colPre}    = STEP_PRE_TEXT{st.precond + 1};
                case STEP_REPEAT
                    data{i, pe.colFrom}  = sprintf('%d', st.from);
                    data{i, pe.colCount} = sprintf('%d', st.count);
            end
        end
        rowNames = arrayfun(@(s) sprintf('%d', s), 1:numSteps, 'UniformOutput', false);
        if ~isempty(sel)
            rowNames{sel} = [rowNames{sel} PROFILE_SEL_MARK];
            set(pe.selText, 'String', sprintf('markiert: Schritt %d', sel));
        else
            set(pe.selText, 'String', 'kein Schritt markiert');
        end
        set(pe.table, 'Data', data, 'RowName', rowNames);
        if updateText
            set(pe.text, 'String', programToText(P));
        end
        try
            drawPlanPreview(pe.ax, P, pe.n);
        catch ex
            cla(pe.ax);
            title(pe.ax, ['Plan nicht darstellbar: ' ex.message], 'Interpreter', 'none');
        end
    end

    function profileStatus(msg, isError)
        color = COLOR_TEXT_OK;
        if isError
            color = COLOR_TEXT_ERROR;
        end
        set(profileEdit.status, 'String', msg, 'TooltipString', msg, 'ForegroundColor', color);
    end

    % eine Zelle der Tabelle geaendert: in die Schrittliste uebernehmen (ungueltig -> alter Wert)
    function profileCellEdited(ev)
        pe = profileEdit;
        i = ev.Indices(1);  c = ev.Indices(2);
        st = pe.P(i);
        v = ev.NewData;
        err = '';
        if c == 1                                        % Typ geaendert: Schritt mit Standardwerten
            type = STEP_TYPES{strcmp(STEP_TYPE_TEXT, v)};
            if ~strcmp(type, st.type)
                st = newStep(type, pe.n);
                if strcmp(type, STEP_REPEAT)
                    st.from = max(1, i - 1);
                end
            end
        elseif any(strcmp(st.type, {STEP_TEMP, STEP_SET})) && any(c == pe.colTemp)
            k = find(c == pe.colTemp);
            x = strtrim(strrep(char(v), ',', '.'));
            if isempty(x) || strcmp(x, '-')
                st.temps(k) = NaN;                       % Zelle bleibt unveraendert
            elseif isnan(str2double(x)) || str2double(x) < PROFILE_T_MIN_DEGC || str2double(x) > PROFILE_T_MAX_DEGC
                err = sprintf('ungültige Temperatur - erlaubt sind %g bis %g °C (leer = unverändert)', PROFILE_T_MIN_DEGC, PROFILE_T_MAX_DEGC);
            else
                st.temps(k) = str2double(x);
            end
        elseif any(strcmp(st.type, {STEP_WAIT, STEP_IVAL})) && c == pe.colWait
            x = parseDuration(v);                        % "30 s", "1 min", "500 ms", "2 h"; ohne Einheit: min
            if ~(x > 0) || x > AUTO_WAIT_MAX_MIN
                err = sprintf('Zeit nicht erkannt oder außerhalb 0 … %g min (z. B. "30 s", "1 min", "500 ms")', AUTO_WAIT_MAX_MIN);
            else
                st.minutes = x;
            end
        elseif any(strcmp(st.type, {STEP_EIS, STEP_IVAL})) && c == pe.colTarget
            st.target = pe.targets{strcmp(pe.targetText, v)};
        elseif any(strcmp(st.type, {STEP_EIS, STEP_IVAL})) && c == pe.colPre
            st.precond = find(strcmp(STEP_PRE_TEXT, v)) - 1;
        elseif strcmp(st.type, STEP_IVAL) && c == pe.colCount
            x = str2double(char(v));
            if ~(x >= 1 && x <= AUTO_IVAL_MAX_COUNT && x == round(x))
                err = sprintf('Anzahl muss eine ganze Zahl von 1 bis %d sein', AUTO_IVAL_MAX_COUNT);
            else
                st.count = x;
            end
        elseif strcmp(st.type, STEP_REPEAT) && (c == pe.colFrom || c == pe.colCount)
            x = str2double(char(v));
            if c == pe.colFrom
                if ~(x >= 1 && x < i && x == round(x))
                    err = sprintf('"ab Schritt" muss ein früherer Schritt sein (1 bis %d)', i - 1);
                else
                    st.from = x;
                end
            elseif ~(x >= 1 && x <= AUTO_REPEAT_MAX && x == round(x))
                err = sprintf('Anzahl muss eine ganze Zahl von 1 bis %d sein', AUTO_REPEAT_MAX);
            else
                st.count = x;
            end
        else
            err = sprintf('dieses Feld gehört nicht zum Schritttyp "%s"', STEP_TYPE_TEXT{strcmp(STEP_TYPES, st.type)});
        end
        if isempty(err)
            profileEdit.P(i) = st;
            profileStatus('geändert - mit "Übernehmen" für die Automatik setzen', false);
        else
            profileStatus(err, true);
        end
        profileRefresh(true);
    end

    function profileCellSelected(ev)
        if ~isempty(ev.Indices) && ~isequal(profileEdit.selRow, ev.Indices(1, 1))
            profileEdit.selRow = ev.Indices(1, 1);
            set(profileEdit.selText, 'String', sprintf('markiert: Schritt %d', profileEdit.selRow));
        end
    end

    % Nach Einfuegen / Loeschen / Verschieben: "ab Schritt" der Wiederholungen nachfuehren.
    % newPos(i) = neue Nummer des bisherigen Schritts i
    function P = remapRepeats(P, newPos)
        for i = 1:numel(P)
            if strcmp(P(i).type, STEP_REPEAT) && P(i).from >= 1 && P(i).from <= numel(newPos)
                P(i).from = newPos(P(i).from);
            end
        end
    end

    function profileInsertStep(direction)
        P = profileEdit.P;
        numSteps = numel(P);
        r = profileEdit.selRow;
        if isempty(r)
            pos = (direction == PROFILE_INSERT_AFTER) * numSteps + 1;   % Anfang bzw. Ende
        elseif direction == PROFILE_INSERT_AFTER
            pos = r + 1;
        else
            pos = r;
        end
        type = STEP_TYPES{get(profileEdit.newType, 'Value')};
        st = newStep(type, profileEdit.n);
        if strcmp(type, STEP_REPEAT)
            st.from = max(1, pos - 1);
        end
        oldPos = 1:numSteps;
        P = remapRepeats(P, oldPos + (oldPos >= pos));
        if isempty(P)
            P = st;
        else
            P = [P(1:pos - 1), st, P(pos:end)];
        end
        profileEdit.P = P;
        profileEdit.selRow = pos;                        % neuer Schritt ist markiert -> direkt anpassen
        profileRefresh(true);
        profileStatus(sprintf('Schritt %d eingefügt - mit "Übernehmen" für die Automatik setzen', pos), false);
    end

    % markierten Schritt um eine Position verschieben (PROFILE_INSERT_BEFORE = nach oben)
    function profileMoveStep(direction)
        r = profileEdit.selRow;
        if isempty(r)
            profileStatus('zuerst einen Schritt in der Tabelle markieren', true);
            return;
        end
        target = r + direction;
        if target < 1 || target > numel(profileEdit.P)
            return;                                      % schon am Anfang / Ende
        end
        newPos = 1:numel(profileEdit.P);
        newPos([r, target]) = [target, r];
        P = remapRepeats(profileEdit.P, newPos);
        P([r, target]) = P([target, r]);
        profileEdit.P = P;
        profileEdit.selRow = target;                     % Markierung wandert mit
        profileRefresh(true);
        profileStatus(sprintf('Schritt %d -> %d verschoben - "ab Schritt" der Wiederholungen bitte prüfen', r, target), false);
    end

    function profileRemoveStep()
        P = profileEdit.P;
        if isempty(P)
            return;
        end
        r = numel(P);
        if ~isempty(profileEdit.selRow) && profileEdit.selRow <= numel(P)
            r = profileEdit.selRow;
        end
        oldPos = 1:numel(P);
        P = remapRepeats(P, max(1, oldPos - (oldPos > r)));
        P(r) = [];
        profileEdit.P = P;
        profileEdit.selRow = [];
        profileRefresh(true);
        profileStatus(sprintf('Schritt %d gelöscht - mit "Übernehmen" für die Automatik setzen', r), false);
    end

    function ok = profileTextApply()
        [P, msg] = parseProgramText(get(profileEdit.text, 'String'), profileEdit.nBm, profileEdit.n);
        ok = isempty(msg);
        if ~ok
            profileStatus(msg, true);
            return;
        end
        profileEdit.P = P;
        profileRefresh(true);
        profileStatus('Text übernommen - mit "Übernehmen" für die Automatik setzen', false);
    end

    function profileLoad()
        [file, folder] = uigetfile({'*.txt', 'Schrittliste / Temperaturprofil (*.txt)'}, 'Schrittliste laden', [PROFILE_FOLDER filesep]);
        if isequal(file, 0)
            return;
        end
        set(profileEdit.text, 'String', splitlines(fileread(fullfile(folder, file))));
        if profileTextApply()
            profileStatus(sprintf('geladen: %s - mit "Übernehmen" für die Automatik setzen', file), false);
        end
    end

    function profileSave()
        if ~profileTextApply()
            return;
        end
        [file, folder] = uiputfile({'*.txt', 'Schrittliste (*.txt)'}, 'Schrittliste speichern', ...
                                   fullfile(PROFILE_FOLDER, AUTO_PROFILE_FILE));
        if isequal(file, 0)
            return;
        end
        fid = fopen(fullfile(folder, file), 'w', 'n', 'UTF-8');
        if fid < 0
            profileStatus('Datei nicht schreibbar', true);
            return;
        end
        fprintf(fid, '# Schrittliste der Automatik (ein Schritt je Zeile)\n');
        lines = programToText(profileEdit.P);
        fprintf(fid, '%s\n', lines{:});
        fclose(fid);
        profileStatus(sprintf('gespeichert: %s', file), false);
    end

    function profileApply()
        if autoRunning()
            profileStatus('Automatik läuft - die Schrittliste kann erst danach geändert werden', true);
            return;
        end
        % Text geaendert, aber nicht uebernommen? Dann gilt der Text.
        current = strjoin(reshape(cellstr(get(profileEdit.text, 'String')), 1, []), newline);
        if ~strcmp(strtrim(current), strjoin(programToText(profileEdit.P), newline)) && ~profileTextApply()
            return;
        end
        if profileEdit.n ~= autoCellCount() || profileEdit.nBm ~= numel(cfg.bmAddr)
            profileStatus('Zahl der Zellen hat sich geändert - Editor schließen und neu öffnen', true);
            return;
        end
        msg = checkProgram(profileEdit.P, profileEdit.nBm, profileEdit.n);
        if ~isempty(msg)
            profileStatus(msg, true);
            return;
        end
        autoProgram = profileEdit.P;
        updateAutoSummary();
        profileStatus(sprintf('übernommen: %d Schritt(e)', numel(autoProgram)), false);
        logMsg(sprintf('Schrittliste übernommen: %d Schritt(e)', numel(autoProgram)));
    end

    %% =========================================================================
    %  Intervallmessung (nur Manuell): EIS-Messung in festen Zeitabstaenden
    %  =========================================================================
    % Das Intervall zaehlt von Start zu Start. Dauert eine Messung laenger als das Intervall,
    % beginnt die naechste direkt danach. Intervall 0 = Dauermessung (jede Messung startet
    % direkt nach der vorigen). Anzahl 0 = bis "Abbrechen". Alle Messungen einer Reihe landen
    % in einem Ordner <Zielordner>/<Dateiname>_Intervall_<Zeitstempel> (bzw. _Dauermessung_).
    function startInterval(job)
        value   = str2double(strrep(get(hIntValue, 'String'), ',', '.'));
        unitIdx = get(hIntUnit, 'Value');
        count   = str2double(get(hIntCount, 'String'));
        if ~(value >= INTERVAL_CONTINUOUS) || isinf(value)
            logMsg('Intervallmessung: Intervall muss eine Zahl >= 0 sein (0 = Dauermessung)');
            return;
        end
        if ~(count >= INTERVAL_COUNT_ENDLESS && count == round(count))
            logMsg('Intervallmessung: Anzahl muss eine ganze Zahl >= 0 sein (0 = bis Abbrechen)');
            return;
        end
        continuous = (value == INTERVAL_CONTINUOUS);
        seriesName = 'Intervall';
        if continuous
            seriesName = 'Dauermessung';
        end
        folder = fullfile(job.info.folder, sprintf('%s_%s_%s', job.info.baseName, seriesName, ...
                          char(datetime('now', 'Format', 'yyyy-MM-dd_HHmmss'))));
        [created, mkMsg] = mkdir(folder);
        if ~created
            logMsg(['Intervallmessung: Ordner nicht anlegbar: ' mkMsg]);
            return;
        end
        intervalRun = struct('active', true, 'measuring', false, ...
                             'intervalS', value * INTERVAL_UNIT_SECONDS(unitIdx), 'value', value, ...
                             'unit', INTERVAL_UNITS{unitIdx}, 'fileMode', get(hIntFile, 'Value'), ...
                             'seriesStart', datetime('now'), 'preMode', get(hPrecondMode, 'Value'), ...
                             'preNext', true, 'curPre', false, 'curPreS', 0, 'preS', 0, ...
                             'count', count, 'done', 0, 'failed', 0, 'lastStart', NaT, 'nextAt', NaT, ...
                             'job', job, 'folder', folder);
        set(intervalLockHandles, 'Enable', 'off');
        logMsg(sprintf('%s gestartet: %s %s, %s, %s, Vorlauf %s, Ordner %s', intervalSeriesText(), ...
                       autoTargetText(job.target), intervalSpacingText(), intervalCountText(), ...
                       INTERVAL_FILE_TEXT{intervalRun.fileMode}, intervalPrecondText(), folder));
        intervalMeasure();
        if ~isRunning(intervalTimer)
            start(intervalTimer);
        end
    end

    % "Dauermessung" bei Intervall 0, sonst "Intervallmessung"
    function s = intervalSeriesText()
        if isfield(intervalRun, 'intervalS') && intervalRun.intervalS == INTERVAL_CONTINUOUS
            s = 'Dauermessung';
        else
            s = 'Intervallmessung';
        end
    end

    function s = intervalSpacingText()
        if intervalRun.intervalS == INTERVAL_CONTINUOUS
            s = 'ohne Pause';
        else
            s = sprintf('alle %g %s', intervalRun.value, intervalRun.unit);   % in der gewaehlten Einheit
        end
    end

    % Zaehler fuer die Anzeige waehrend einer Messung der Reihe, z. B. "Dauermessung 3 von 10 – "
    % (ohne Gesamtzahl bei Anzahl 0 = bis Abbrechen); leer, wenn keine Reihe laeuft
    function s = intervalPrefix()
        s = '';
        if ~intervalRun.active || ~intervalRun.measuring
            return;
        end
        current = intervalRun.done + 1;
        if intervalRun.count == INTERVAL_COUNT_ENDLESS
            s = sprintf('%s %d – ', intervalSeriesText(), current);
        else
            s = sprintf('%s %d von %d – ', intervalSeriesText(), current, intervalRun.count);
        end
    end

    function s = intervalCountText()
        if intervalRun.count == INTERVAL_COUNT_ENDLESS
            s = 'bis Abbrechen';
        else
            s = sprintf('%d Messungen', intervalRun.count);
        end
    end

    % true, solange eine Messung einer Reihe mit Gesamtdatei laeuft
    function tf = intervalTotalFile()
        tf = intervalRun.active && intervalRun.measuring && isfield(intervalRun, 'fileMode') && ...
             intervalRun.fileMode == INTERVAL_FILE_TOTAL;
    end

    % Angaben fuer EIS_Gesamtdatei_anhaengen; suffix '' = Messung, '_Vorlauf' = Vorlaufmessung
    function info = intervalSeriesInfo(suffix)
        info = intervalRun.job.info;
        info.folder      = intervalRun.folder;
        info.cellNames   = cellNames;
        info.seriesText  = sprintf('%s %s, %s', intervalSeriesText(), intervalSpacingText(), intervalCountText());
        info.seriesStart = intervalRun.seriesStart;
        info.suffix      = suffix;
        info.precondText = intervalPrecondText();
    end

    function s = intervalPrecondText()
        if intervalRun.job.precond
            s = PRECOND_MODE_TEXT{intervalRun.preMode};
        else
            s = 'aus';
        end
    end

    function intervalMeasure()
        i = intervalRun.done + 1;
        info = intervalRun.job.info;
        info.folder    = intervalRun.folder;
        info.baseName  = sprintf('%s_N%03d', intervalRun.job.info.baseName, i);
        info.comment   = strtrim(sprintf('%s [%s %d, %s]', intervalRun.job.info.comment, intervalSeriesText(), i, ...
                                         intervalSpacingText()));
        info.cellNames = cellNames;
        job = intervalRun.job;
        job.precond = intervalRun.job.precond && intervalRun.preNext;   % Vorlauf vor dieser Messung?
        info.settings.precond = job.precond;
        beginJob(info);
        intervalRun.measuring = true;
        intervalRun.lastStart = datetime('now');
        intervalRun.curPre    = job.precond;
        intervalRun.curPreS   = 0;
        updateEisButtons(true);
        sendEis(job.target, job);
    end

    % Nach der ersten Messung (mit Vorlauf): Vorlauf fuer die weiteren Messungen festlegen.
    % t_V = Dauer der Vorlaeufe, t_M = Dauer der Messung(en) ohne Vorlauf, T = Intervall.
    %   vor jeder Messung:  immer
    %   nur vor der ersten: nie
    %   automatisch:        nur wenn t_V + t_M + Reserve <= T (sonst wird das Intervall nicht
    %                       eingehalten) und die Ruhezeit T - t_M > INTERVAL_REST_MAX_S ist
    %                       (sonst bleibt die Zelle ohnehin nahe am Arbeitspunkt)
    function intervalDecidePrecond(measS)
        tV = intervalRun.preS;
        T  = intervalRun.intervalS;
        switch intervalRun.preMode
            case PRECOND_MODE_EACH
                intervalRun.preNext = true;
                if tV + measS > T
                    logMsg(sprintf(['Vorlauf vor jeder Messung: Vorlauf %.0f s + Messung %.0f s > Intervall ' ...
                                    '%g s, die Messungen folgen direkt aufeinander'], tV, measS, T));
                end
                return;
            case PRECOND_MODE_FIRST
                intervalRun.preNext = false;
                return;
        end
        restS = T - measS;
        if tV + measS + INTERVAL_TIMING_RESERVE_S > T
            intervalRun.preNext = false;
            why = sprintf('Vorlauf %.0f s + Messung %.0f s + Reserve %g s > Intervall %g s', tV, measS, ...
                          INTERVAL_TIMING_RESERVE_S, T);
        elseif restS <= INTERVAL_REST_MAX_S
            intervalRun.preNext = false;
            why = sprintf('Ruhezeit %.0f s <= %g s', restS, INTERVAL_REST_MAX_S);
        else
            intervalRun.preNext = true;
            why = sprintf('Vorlauf %.0f s + Messung %.0f s passen ins Intervall, Ruhezeit %.0f s > %g s', ...
                          tV, measS, restS, INTERVAL_REST_MAX_S);
        end
        if intervalRun.preNext
            logMsg(['Vorlauf automatisch: vor jeder Messung, Start jeweils vor der Messung (' why ')']);
        else
            logMsg(['Vorlauf automatisch: nur vor der ersten Messung (' why ')']);
        end
    end

    % Messung der Reihe beendet (EISDONE) oder vom MM abgelehnt (ERR;EIS)
    function intervalOnDone(ok)
        if ~intervalRun.active || ~intervalRun.measuring
            return;
        end
        intervalRun.measuring = false;
        intervalRun.done = intervalRun.done + 1;
        if ~ok
            intervalRun.failed = intervalRun.failed + 1;
        end
        if intervalRun.count ~= INTERVAL_COUNT_ENDLESS && intervalRun.done >= intervalRun.count
            intervalFinish(sprintf('%s beendet: %d Messung(en), davon %d fehlgeschlagen', ...
                                   intervalSeriesText(), intervalRun.done, intervalRun.failed));
            return;
        end
        % Dauern dieser Messung: Vorlauf(e) und Messung(en); das Intervall zaehlt von Messbeginn zu
        % Messbeginn (Ende des Vorlaufs), ein Vorlauf startet entsprechend frueher
        jobS  = seconds(datetime('now') - intervalRun.lastStart);
        preS  = 0;
        if intervalRun.curPre
            preS = intervalRun.curPreS;
            intervalRun.preS = preS;                 % Schaetzwert fuer die naechsten Vorlaeufe
        end
        measS = jobS - preS;
        if intervalRun.done == 1 && intervalRun.curPre
            intervalDecidePrecond(measS);
        end
        measStart = intervalRun.lastStart + seconds(preS);
        lead = 0;
        if intervalRun.job.precond && intervalRun.preNext
            lead = intervalRun.preS;
        end
        intervalRun.nextAt = max(measStart + seconds(intervalRun.intervalS - lead), datetime('now'));
        intervalTick();
    end

    function intervalTick()
        if ~isvalid(fig) || ~intervalRun.active || intervalRun.measuring
            return;
        end
        nowT = datetime('now');
        if nowT >= intervalRun.nextAt && ~mmBusy
            intervalMeasure();
            return;
        end
        total = '';
        if intervalRun.count ~= INTERVAL_COUNT_ENDLESS
            total = sprintf(' von %d', intervalRun.count);
        end
        set(hProgress, 'String', sprintf('%s: %d%s fertig, nächste Messung in %s', intervalSeriesText(), ...
            intervalRun.done, total, minSec(ceil(seconds(max(intervalRun.nextAt - nowT, seconds(0)))))));
    end

    function intervalFinish(msg)
        if ~intervalRun.active
            return;
        end
        intervalRun.active = false;
        intervalRun.measuring = false;
        if ~isempty(intervalTimer) && isvalid(intervalTimer)
            stop(intervalTimer);
        end
        set(intervalLockHandles, 'Enable', 'on');
        set(hCellRail, 'Enable', onOff(~isAutoMode()));
        updateEisButtons(mmBusy);
        set(hProgress, 'String', msg);
        logMsg(msg);
    end

    % Knopf "Abbrechen" im EIS-Panel: laufende Messung abbrechen, eine Intervallreihe beenden
    function n = intervalDoneCount()
        n = 0;
        if isfield(intervalRun, 'done')
            n = intervalRun.done;
        end
    end

    function onEisAbortPressed()
        if intervalRun.active
            if intervalRun.measuring
                sendCommand('ABORT');
            end
            intervalFinish(sprintf('%s abgebrochen nach %d Messung(en)', intervalSeriesText(), intervalRun.done));
        else
            sendCommand('ABORT');
        end
    end

    %% =========================================================================
    %  Hilfsfunktionen
    %  =========================================================================
    function s = targetText(t)
        if t(1) == 'S'
            s = 'Stack';
        else
            s = cellLabel(str2double(t(2:end)));
        end
    end

    % wie targetText, Einzelzelle im Testmodus Stackkonfiguration mit Zusatz
    function s = measLabel(t)
        s = targetText(t);
        if isKey(meas, t)
            entry = meas(t);                         % Map: nur eine Indexebene moeglich
            if isfield(entry, 'onRail') && entry.onRail
                s = sprintf('%s (%s)', s, CELL_RAIL_LABEL);
            end
        end
    end

    function [s, color] = bmState(online, status, err, progress)
        if ~online
            s = 'offline';                       color = COLOR_STATE_OFFLINE;
        elseif bitand(status, BM_ST_EIS_BUSY)
            s = sprintf('EIS läuft (%.2f Hz)', FREQ_HZ(min(progress, NUM_FREQ - 1) + 1));
            color = COLOR_STATE_ACTIVE;
        elseif bitand(status, BM_ST_ERROR)
            s = ['Fehler: ' errorText(BM_ERROR_TEXT, err)];  color = COLOR_STATE_ERROR;
        else
            s = 'bereit';                        color = COLOR_STATE_OK;
        end
    end

    function [s, color] = pmState(online, status, err)
        if ~online
            s = 'offline';                       color = COLOR_STATE_OFFLINE;
        elseif bitand(status, PM_ST_ERROR)
            s = ['Fehler: ' errorText(PM_ERROR_TEXT, err)];  color = COLOR_STATE_ERROR;
        elseif bitand(status, PM_ST_RUNNING)
            color = COLOR_STATE_ACTIVE;
            if bitand(status, PM_ST_COOLING)
                s = 'regelt (kühlt)';
            else
                s = 'regelt (heizt)';
            end
        elseif ~bitand(status, PM_ST_TEMP_VALID)
            s = 'Temperatur ungültig';           color = COLOR_STATE_ERROR;
        else
            s = 'aus';                           color = COLOR_STATE_OK;
        end
    end

    function s = sourceText(src, k)
        if src == PM_SOURCE_PT1000
            s = 'PT1000 am PM';
        elseif src == k
            s = 'Tab-Sensor (eigene Zelle)';
        else
            s = sprintf('FEHLER: Tab-Sensor Zelle %d', src);   % unzulaessig - aeltere MM-Firmware?
        end
    end

    function s = errorText(table, code)
        if code >= 0 && code < numel(table)
            s = table{code + 1};
        else
            s = sprintf('Code %d', code);
        end
    end

    function s = onOffText(b)
        if b, s = 'ein'; else, s = 'aus'; end
    end

    function s = onOff(b)
        if b, s = 'on'; else, s = 'off'; end
    end

    function hz = frequencyTable()
        % gleiche Rechnung wie EIS_FreqCentiHz() im BM
        idx  = 0:NUM_FREQ - 1;
        fund = mod(idx, FREQ_STEPS_PER_OCTAVE);
        div  = floor(idx / FREQ_STEPS_PER_OCTAVE);
        centi = floor((floor(floor(2 * FREQ_STEPS_PER_OCTAVE * F_MAX_CENTI_HZ ./ (FREQ_STEPS_PER_OCTAVE + fund)) ./ 2 .^ div) + 1) / 2);
        hz = centi / CENTI;
    end

    function logMsg(msg)
        if ~isvalid(fig)
            return;
        end
        autoGuiLog(msg);
        old = get(hLog, 'String');
        if ischar(old)
            old = cellstr(old);
        end
        lines = [old; {sprintf('[%s] %s', char(datetime('now', 'Format', 'HH:mm:ss')), msg)}];
        if numel(lines) > LOG_MAX_LINES
            lines = lines(end - LOG_MAX_LINES + 1:end);  % Liste klein halten (jede Meldung kopiert sie)
        end
        set(hLog, 'String', lines, 'Value', numel(lines));
        drawnow limitrate;
    end
end
