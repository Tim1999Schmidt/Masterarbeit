function d = EIS_Datei_lesen(datei)
% EIS_Datei_lesen  Liest eine EIS-Messdatei
%
%   d = EIS_Datei_lesen(datei)
%
%   Unterstuetzte Formate:
%     - Messdatei der MM-GUI (*.txt): Kopfzeilen mit '#', dann die Spalten
%       freq/Hz, Re(Z)/Ohm, Im(Z)/Ohm (auch die Variante *_Komma.txt mit Dezimalkomma)
%     - Tabellen (*.csv, *.xlsx, *.xls), z. B. vom Potentiostaten: Spalten werden
%       ueber ihre Namen erkannt (freq..., Re..., Im... bzw. minusIm... / -Im...)
%
%   Rueckgabe (Struktur):
%     d.f    Frequenz [Hz] (Spaltenvektor, Reihenfolge wie in der Datei)
%     d.re   Re(Z) [Ohm]
%     d.im   Im(Z) [Ohm], induktiv positiv (wie in der MM-GUI)
%     d.name Dateiname ohne Endung (fuer Legenden)
%     d.zellen  Zellen aus dem Dateikopf (MM-GUI): Struktur-Array mit .bm (Nummer), .name
%               (Zellname) und .tSoll (Solltemperatur des PM derselben Zelle in degC, NaN wenn
%               unbekannt oder die Regelung aus war); leer bei anderen Formaten
%     d.messobjekt  Text der Kopfzeile "# Messobjekt:" ('' wenn nicht vorhanden)
%     d.tTab     Tab-Temperatur je BM in degC (Index = BM-Nummer, NaN wenn unbekannt)
%     d.tPt1000  PT1000-Temperatur je PM in degC (Index = PM-Nummer, NaN wenn unbekannt);
%                auch bei "Regelung: aus" (der PT1000 misst dann weiterhin den Kupferblock)
%     d.stackZellen  bei Stackmessungen die an der Rail verbundenen Zellen (Kopfzeile
%                "# Stack: an der Rail verbunden (CONNECT_Z = 1): Zelle 1, 2"), sonst []
%     d.kontaktTemp  bei Kontaktierungsdateien (EIS_Kontaktierung) die Temperatur der Zelle
%                waehrend der Bestimmung: Struktur mit .bm, .pt1000, .tab; sonst []
%     d.verweise Kopfzeilen der Form "# <Bezeichnung>: <Dateiname>": Struktur-Array mit
%                .bezeichnung und .name (z. B. 'Stackmessung' / 'Stack_Zelle_1_..._S')
%   Abgeleitete Dateien ohne eigene Zellangaben (z. B. *_ohneKontakt.txt, *_Parallel.txt) verweisen
%   im Kopf auf ihre Quelldateien ("# Stackmessung: <Name>", "# Zelle 1: <Name>"); liegen diese im
%   selben Ordner, werden Zellen und Solltemperaturen von dort uebernommen.

    [~, d.name, ext] = fileparts(datei);
    d.zellen = struct('bm', {}, 'name', {}, 'tSoll', {});
    d.messobjekt = '';
    d.tTab = [];
    d.tPt1000 = [];
    d.stackZellen = [];
    d.kontaktTemp = [];
    d.verweise = struct('bezeichnung', {}, 'name', {});
    switch lower(ext)
        case {'.csv', '.xlsx', '.xls'}
            [d.f, d.re, d.im] = leseTabelle(datei);
        otherwise
            [d.f, d.re, d.im, d.zellen, d.messobjekt, kopf] = leseMmText(datei, true);
            d.tTab        = kopf.tTab;
            d.tPt1000     = kopf.tPt1000;
            d.stackZellen = kopf.stackZellen;
            d.kontaktTemp = kopf.kontaktTemp;
            d.verweise    = kopf.verweise;
    end
    if isempty(d.f)
        error('EIS_Datei_lesen:keineDaten', 'Keine Messwerte gefunden in %s', datei);
    end
end

% ---- Messdatei der MM-GUI --------------------------------------------------------
function [f, re, im, zellen, messobjekt, kopf] = leseMmText(datei, quellenLesen)
    SPALTEN = 3;                                        % freq, Re, Im
    ZAHL = '([-\d.,]+|unbekannt)';                      % Zahl (auch Dezimalkomma) oder 'unbekannt'
    zeilen = splitlines(fileread(datei));
    quellen = {};                                       % Kopfzeilen "# <Text>: <Dateiname>" (Verweise)
    kopf = struct('tTab', [], 'tPt1000', [], 'stackZellen', [], 'kontaktTemp', [], ...
                  'verweise', struct('bezeichnung', {}, 'name', {}));
    werte = zeros(0, SPALTEN);
    zellen = struct('bm', {}, 'name', {}, 'tSoll', {});
    messobjekt = '';
    tSollPm = [];                                       % T Soll je PM (Index = Zellnummer)
    for k = 1:numel(zeilen)
        z = strtrim(zeilen{k});
        if ~isempty(z) && z(1) == '#'                   % Kopf: Zellen, Sollwerte, Messobjekt
            tok = regexp(z, '^#\s*BM\s+(\d+)\s+(\S*)\s+Zell-Spg', 'tokens', 'once');
            if ~isempty(tok)
                zellen(end + 1) = struct('bm', str2double(tok{1}), 'name', tok{2}, 'tSoll', NaN); %#ok<AGROW>
            end
            tok = regexp(z, '^#\s*PM\s+(\d+)\s+T_Soll:\s*([-\d.,]+)', 'tokens', 'once');
            if ~isempty(tok) && isempty(regexp(z, 'Regelung:\s*aus', 'once'))
                i = str2double(tok{1});
                tSollPm(end + 1:i) = NaN; %#ok<AGROW>
                tSollPm(i) = str2double(strrep(tok{2}, ',', '.'));   % auch *_Komma.txt
            end
            tok = regexp(z, '^#\s*BM\s+(\d+)\s.*T_Tab:\s*([-\d.,]+)', 'tokens', 'once');
            if ~isempty(tok)                            % Tab-Temperatur je BM
                i = str2double(tok{1});
                kopf.tTab(end + 1:i) = NaN;
                kopf.tTab(i) = zahl(tok{2});
            end
            tok = regexp(z, '^#\s*PM\s+(\d+)\s.*T_PT1000:\s*([-\d.,]+)', 'tokens', 'once');
            if ~isempty(tok)                            % PT1000-Temperatur je PM
                i = str2double(tok{1});
                kopf.tPt1000(end + 1:i) = NaN;
                kopf.tPt1000(i) = zahl(tok{2});
            end
            tok = regexp(z, '^#\s*Stack:\s*an der Rail verbunden[^:]*:\s*Zelle\s+([\d,\s]+)', 'tokens', 'once');
            if ~isempty(tok)                            % an der Rail verbundene Zellen
                kopf.stackZellen = str2double(regexp(tok{1}, '\d+', 'match'));
            end
            tok = regexp(z, ['^#\s*Kontakt-Temperatur:\s*BM\s+(\d+|unbekannt),\s*T_PT1000\s*=\s*' ZAHL ...
                             '.*T_Tab\s*=\s*' ZAHL], 'tokens', 'once');
            if ~isempty(tok)                            % Temperatur der Kontaktierungsbestimmung
                kopf.kontaktTemp = struct('bm', zahl(tok{1}), 'pt1000', zahl(tok{2}), 'tab', zahl(tok{3}));
            end
            tok = regexp(z, '^#\s*Messobjekt:\s*(.*)$', 'tokens', 'once');
            if ~isempty(tok)
                messobjekt = strtrim(tok{1});
            end
            tok = regexp(z, '^#\s*([^:]+):\s*(\S+)\s*$', 'tokens', 'once');
            if ~isempty(tok)
                quellen{end + 1} = tok{2}; %#ok<AGROW>
                kopf.verweise(end + 1) = struct('bezeichnung', strtrim(tok{1}), 'name', tok{2});
            end
            continue;
        end
        if isempty(z) || ~isempty(regexp(z, '[A-DF-Za-df-z]', 'once'))
            continue;                                   % Kopf, Leerzeile, Spaltenueberschrift (e/E: Exponent)
        end
        z = strrep(z, ',', '.');                        % Variante mit Dezimalkomma
        v = sscanf(z, '%f').';
        if numel(v) == SPALTEN
            werte(end + 1, :) = v; %#ok<AGROW>
        end
    end
    f  = werte(:, 1);
    re = werte(:, 2);
    im = werte(:, 3);
    for k = 1:numel(zellen)                             % Sollwert des PM derselben Zelle
        b = zellen(k).bm;
        if b <= numel(tSollPm)
            zellen(k).tSoll = tSollPm(b);
        end
    end
    if isempty(zellen) && quellenLesen                  % abgeleitete Datei: Angaben der Quelldateien
        ordner = fileparts(datei);
        for k = 1:numel(quellen)
            q = fullfile(ordner, [quellen{k} '.txt']);
            if exist(q, 'file') == 2 && ~strcmpi(q, datei)
                [~, ~, ~, zq] = leseMmText(q, false);   % nur eine Ebene tief (keine Schleifen)
                for z = 1:numel(zq)
                    if ~any([zellen.bm] == zq(z).bm)
                        zellen(end + 1) = zq(z); %#ok<AGROW>
                    end
                end
            end
        end
    end
end

function x = zahl(text)
% Zahl aus dem Dateikopf (auch mit Dezimalkomma); 'unbekannt' -> NaN
    x = str2double(strrep(text, ',', '.'));
end

% ---- Tabelle (Potentiostat o. ae.) -------------------------------------------------
function [f, re, im] = leseTabelle(datei)
    t = readtable(datei, 'VariableNamingRule', 'preserve');
    namen = t.Properties.VariableNames;
    iF  = findeSpalte(namen, '^freq');
    iRe = findeSpalte(namen, '^re');
    iIm = findeSpalte(namen, '(^|minus|-)im');
    if isempty(iF) || isempty(iRe) || isempty(iIm)
        error('EIS_Datei_lesen:spalten', ...
              'Spalten fuer Frequenz, Re(Z) und Im(Z) nicht gefunden in %s', datei);
    end
    f  = t{:, iF};
    re = t{:, iRe};
    im = t{:, iIm};
    imName = lower(namen{iIm});
    if contains(imName, 'minus') || startsWith(imName, '-')
        im = -im;                                       % Spalte enthaelt -Im(Z)
    end
end

function i = findeSpalte(namen, muster)
    i = find(~cellfun(@isempty, regexpi(namen, muster, 'once')), 1);
end
