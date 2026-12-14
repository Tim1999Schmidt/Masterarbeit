function erg = EIS_Stack_Korrektur(stackDatei, kontaktDateien, varargin)
% EIS_Stack_Korrektur  Rechnet die Kontaktierung der Zellen aus einer Stackmessung heraus
%
%   Bei der Stackmessung liegt jede Zelle mit ihrer Kontaktierung (Kabel, Anschraub-
%   punkte, T1, Rail) in Reihe; die Zweige sind parallel an der Rail:
%       1/Z_Stack = Summe_k 1/(Z_Zelle + Z_Kontakt,k)
%   Unter der Annahme, dass alle angeschlossenen Zellen dieselbe Impedanz Z_Zelle haben,
%   wird Z_Zelle bei jeder Frequenz aus dieser Gleichung bestimmt (Newton-Verfahren) und
%   der Stack ohne Kontaktierung berechnet:
%       Z_Stack,korrigiert = Z_Zelle / N
%   Bei gleichen Kontaktierungen ist das genau Z_Stack - Z_Kontakt/N.
%
%   Erweiterungen (Erkenntnisse 2026-12):
%   - Temperatur: Die Kontaktierung ist temperaturabhaengig (ca. 29 uOhm/K je Zelle, rein
%     ohmsch). Je Zelle koennen mehrere Kontaktierungsdateien (z. B. 5/25/45 degC) angegeben
%     werden; sie werden linear auf die Temperatur der Zelle bei der Stackmessung interpoliert
%     (EIS_Kontakt_Impedanz, Sensor: PT1000 des PM, sonst Tab-Sensor).
%   - Kopplung: Sind mehrere Zellen verbunden, koppeln die Zweige magnetisch. Im
%     Ersatzschaltbild ist das ein gemeinsames Element Z_s (EIS_Kopplung):
%         Z_Stack = Z_s + ( Summe_k 1/(Z_Zelle + Z_Kontakt,k - Z_s) )^-1
%     Kompensation: Newton-Verfahren mit Z_Stack - Z_s und Z_Kontakt,k - Z_s.
%   Verbleibende Annahme: alle Zellen haben dieselbe Impedanz. Bei unterschiedlich
%   temperierten Zellen entsteht dadurch ein Fehler, vor allem bei tiefen Frequenzen.
%
%   erg = EIS_Stack_Korrektur
%       Dialoge: einzelne Stackmessung oder ganzer Messordner, je Zelle Kontaktierungs-
%       datei(en) und Modell, optional Kopplung
%   erg = EIS_Stack_Korrektur(ordner, {kontakt1, kontakt2, ...}, ...)
%       alle Stackmessungen *_S.txt eines Ordners und seiner Unterordner (z. B.
%       Messung_Automatik_...) auf einmal. kontaktDateien{k} gehoert zu Zelle (BM) k; je
%       Messung werden die Kontaktierungen der dort verbundenen Zellen verwendet (Kopfzeile
%       "# Stack: an der Rail verbunden ..."). Ausgabe je Messung wie unten, dazu ein
%       gemeinsames Nyquist-Diagramm; erg ist dann ein Struktur-Array (eine je Messung).
%   erg = EIS_Stack_Korrektur(stackDatei, {kontakt1, kontakt2, ...})
%       eine Kontaktierungsdatei je angeschlossener Zelle (Ausgabe von EIS_Kontaktierung,
%       ..._Kontaktierung.txt); dieselbe Datei darf mehrfach vorkommen
%   erg = EIS_Stack_Korrektur(stackDatei, {{k1_5C, k1_25C, k1_45C}, {k2_5C, k2_25C, k2_45C}})
%       mehrere Kontaktierungsdateien je Zelle: Interpolation ueber die Temperatur
%   erg = EIS_Stack_Korrektur(..., 'Modelle', {'RL_Skin', 'Messdaten'})
%       Modell je Zelle (oder ein Text fuer alle):
%         'RL_Skin'       R0 + jwL0 + (R1 || L1)
%         'RL_parallel_C' (R + jwL) || C
%         'RLC_seriell'   R + jwL + 1/(jwC)
%         'Messdaten'     (Standard) gemessene Kontaktimpedanz direkt (interpoliert, ohne Modell)
%       Das Modell wird an die Kontaktierungsdatei angepasst (EIS_Kontakt_Modell).
%   erg = EIS_Stack_Korrektur(..., 'Kopplung', 'pfad\Stack_Kopplung.txt')
%       Kopplungsimpedanz Z_s (Ausgabe von EIS_Kopplung); Standard: '' = ohne Kopplung
%   erg = EIS_Stack_Korrektur(..., 'TemperaturQuelle', 'Auto')
%       'Auto' (Standard: PT1000, sonst Tab-Sensor), 'PT1000' oder 'Tab'
%   erg = EIS_Stack_Korrektur(..., 'Ausgabe', 'pfad\Stack_korrigiert.txt')
%       Standard: <Stackdatei>_ohneKontakt.txt im selben Ordner (bei einem Ordner ignoriert)
%   erg = EIS_Stack_Korrektur(..., 'Diagramm', false)
%       kein Diagramm (Standard: true)
%
%   Ausgabe: <Name>.txt und <Name>_Komma.txt im Format der MM-Messdateien, ein
%   Nyquist-Diagramm (Stack gemessen / ohne Kontaktierung) und die Struktur erg.

    MODELLE = {'RL_Skin', 'RL_parallel_C', 'RLC_seriell', 'Messdaten'};
    QUELLEN = {'Auto', 'PT1000', 'Tab'};
    MODELL_STANDARD = 'Messdaten';   % Kontaktierung: gemessene Impedanz direkt (ohne Ersatzschaltbild)
    MILLI   = 1e3;
    MARKER  = 4;
    NEWTON_SCHRITTE = 50;
    NEWTON_TOLERANZ = 1e-12;     % relative Aenderung von Z_Zelle

    % ---- Argumente / Dialoge ----
    p = inputParser;
    addParameter(p, 'Modelle', MODELL_STANDARD);
    addParameter(p, 'Ausgabe', '', @(s) ischar(s) || isstring(s));
    addParameter(p, 'Kopplung', '', @(s) ischar(s) || isstring(s));
    addParameter(p, 'TemperaturQuelle', 'Auto', @(s) any(strcmpi(s, QUELLEN)));
    addParameter(p, 'Diagramm', true, @(x) islogical(x) || isnumeric(x));
    parse(p, varargin{:});
    kopplung = char(p.Results.Kopplung);
    tQuelle = p.Results.TemperaturQuelle;
    interaktiv = nargin < 2;
    if interaktiv
        [stackDatei, kontaktDateien, modelle, kopplung] = dialoge(MODELLE, MODELL_STANDARD);
        if isempty(stackDatei)
            fprintf('EIS_Stack_Korrektur: abgebrochen\n');
            erg = [];
            return;
        end
    else
        kontaktDateien = normieren(kontaktDateien);
        modelle = cellstr(p.Results.Modelle);
        if isscalar(modelle)
            modelle = repmat(modelle, 1, numel(kontaktDateien));
        end
    end
    n = numel(kontaktDateien);
    if numel(modelle) ~= n
        error('EIS_Stack_Korrektur:modelle', 'Anzahl der Modelle (%d) passt nicht zur Anzahl der Zellen (%d)', numel(modelle), n);
    end
    if ~all(ismember(modelle, MODELLE))
        error('EIS_Stack_Korrektur:modell', 'Unbekanntes Modell (erlaubt: %s)', strjoin(MODELLE, ', '));
    end
    if exist(stackDatei, 'dir') == 7                    % ganzer Messordner
        erg = ordnerKorrigieren(stackDatei, kontaktDateien, modelle, kopplung, tQuelle, interaktiv);
        return;
    end
    ausgabe = char(p.Results.Ausgabe);
    if isempty(ausgabe)
        [ordner, name] = fileparts(stackDatei);
        ausgabe = fullfile(ordner, [name '_ohneKontakt.txt']);
    end

    % ---- Stackmessung ----
    stack = EIS_Datei_lesen(stackDatei);
    f  = stack.f(:);
    zS = stack.re(:) + 1i * stack.im(:);

    % ---- Kontaktierung je Zelle bei den Frequenzen und Temperaturen der Stackmessung ----
    zellenNr = 1:n;                                     % BM-Nummer je Zelle
    if numel(stack.stackZellen) == n
        zellenNr = stack.stackZellen;
    end
    zK = zeros(numel(f), n);
    beschreibung = cell(1, n);
    for k = 1:n
        [zK(:, k), info] = EIS_Kontakt_Impedanz(kontaktDateien{k}, f, modelle{k}, stack, zellenNr(k), tQuelle);
        beschreibung{k} = info.text;
    end

    % ---- Kopplung der Zweige ----
    [zs, kopplungText] = EIS_Kopplung_laden(kopplung, f);

    gueltig = all(~isnan(zK), 2) & ~isnan(zs);
    if any(~gueltig)
        warning('EIS_Stack_Korrektur:bereich', '%d Frequenzen ohne Kontakt- oder Kopplungsdaten (ausserhalb des Bereichs) werden weggelassen', ...
                nnz(~gueltig));
    end
    f  = f(gueltig);
    zSgemessen = zS(gueltig);
    zK = zK(gueltig, :);
    zs = zs(gueltig);

    % Kopplung kompensieren: Z_s aus dem Stack und aus jeder Kontaktierung herausnehmen
    zS = zSgemessen - zs;
    zKomp = zK - zs;

    % ---- Z_Zelle je Frequenz: Summe 1/(Z_Zelle + Z_Kontakt,k) = 1/Z_Stack ----
    zZelle = zeros(size(f));
    for i = 1:numel(f)
        zc = n * zS(i) - mean(zKomp(i, :));             % exakt bei gleichen Kontaktierungen
        for s = 1:NEWTON_SCHRITTE
            summand = 1 ./ (zc + zKomp(i, :));
            g  = sum(summand) - 1 / zS(i);
            dg = -sum(summand .^ 2);
            schritt = g / dg;
            zc = zc - schritt;
            if abs(schritt) <= NEWTON_TOLERANZ * abs(zc)
                break;
            end
        end
        zZelle(i) = zc;
    end
    zKorr = zZelle / n;

    erg = struct('f', f, 'Zstack', zSgemessen, 'Zkorrigiert', zKorr, 'Zzelle', zZelle, ...
                 'Zkontakt', zK, 'Zkopplung', zs, 'anzahlZellen', n, 'modelle', {modelle});

    % ---- Ausgabe ----
    fprintf('\nStack ohne Kontaktierung: %s, %d Zellen\n', stack.name, n);
    for k = 1:n
        fprintf('  %s\n', beschreibung{k});
    end
    fprintf('  %s\n', kopplungText);
    [~, iMitte] = min(abs(log10(f) - log10(sqrt(min(f) * max(f)))));
    fprintf('  Beispiel bei %.3g Hz: Re %.4f -> %.4f mOhm, Im %.4f -> %.4f mOhm\n', f(iMitte), ...
            real(zSgemessen(iMitte)) * MILLI, real(zKorr(iMitte)) * MILLI, imag(zSgemessen(iMitte)) * MILLI, imag(zKorr(iMitte)) * MILLI);

    kopf = [{'Stackmessung ohne Kontaktierung der Zellen', ...
             sprintf('Stackmessung: %s', stack.name), ...
             sprintf('Angeschlossene Zellen: %d (Annahme: alle Zellen mit gleicher Impedanz)', n)}, ...
            beschreibung, {kopplungText}];
    [ordner, name] = fileparts(ausgabe);
    EIS_Datei_schreiben(fullfile(ordner, [name '.txt']), name, kopf, f, zKorr, false);
    EIS_Datei_schreiben(fullfile(ordner, [name '_Komma.txt']), name, kopf, f, zKorr, true);
    fprintf('Gespeichert: %s (+ _Komma)\n', fullfile(ordner, [name '.txt']));

    if ~p.Results.Diagramm
        return;
    end
    fig = figure('Color', 'w', 'Name', 'Stack ohne Kontaktierung', 'NumberTitle', 'off');
    ax = axes(fig);
    plot(ax, real(zSgemessen) * MILLI, -imag(zSgemessen) * MILLI, '-o', 'MarkerSize', MARKER, 'DisplayName', 'Stack gemessen');
    hold(ax, 'on');
    plot(ax, real(zKorr) * MILLI, -imag(zKorr) * MILLI, '-o', 'MarkerSize', MARKER, 'DisplayName', 'Stack ohne Kontaktierung');
    grid(ax, 'on'); box(ax, 'on'); axis(ax, 'equal');
    xlabel(ax, 'Re(Z) [m\Omega]'); ylabel(ax, '-Im(Z) [m\Omega]');
    title(ax, sprintf('Stackmessung, %d Zellen: Kontaktierung herausgerechnet', n));
    legend(ax, 'Location', 'best');
end

function erg = ordnerKorrigieren(ordner, kontaktDateien, modelle, kopplung, tQuelle, interaktiv)
% alle Stackmessungen eines Ordners; kontaktDateien{k} / modelle{k} gehoeren zu Zelle (BM) k
    MILLI  = 1e3;
    MARKER = 3;
    messungen = EIS_Stackmessungen_suchen(ordner);
    if isempty(messungen)
        error('EIS_Stack_Korrektur:keineMessung', 'Keine Stackmessung (*_S.txt) gefunden in %s', ordner);
    end
    if isscalar(modelle) && numel(kontaktDateien) > 1
        modelle = repmat(modelle, 1, numel(kontaktDateien));
    end
    fprintf('\nEIS_Stack_Korrektur: %d Stackmessung(en) in %s\n', numel(messungen), ordner);
    erg = struct([]);
    namen = {};
    uebersprungen = 0;
    for m = 1:numel(messungen)
        z = messungen(m).zellen;
        [~, name] = fileparts(messungen(m).stack);
        if max(z) > numel(kontaktDateien) || any(cellfun(@isempty, kontaktDateien(z)))
            warning('EIS_Stack_Korrektur:kontakt', '%s: keine Kontaktierung fuer Zelle %s - uebersprungen', ...
                    name, mat2str(z));
            uebersprungen = uebersprungen + 1;
            continue;
        end
        fprintf('--- %d/%d %s\n', m, numel(messungen), name);
        e = EIS_Stack_Korrektur(messungen(m).stack, kontaktDateien(z), 'Modelle', modelle(z), ...
                                'Kopplung', kopplung, 'TemperaturQuelle', tQuelle, 'Diagramm', false);
        e.name = name;
        if isempty(erg)
            erg = e;
        else
            erg(end + 1) = e; %#ok<AGROW>
        end
        namen{end + 1} = name; %#ok<AGROW>
    end
    fprintf('\n%d Messung(en) korrigiert, %d uebersprungen. Ausgabe je Messung: <Stackmessung>_ohneKontakt.txt\n', ...
            numel(erg), uebersprungen);

    fig = figure('Color', 'w', 'Name', 'Stack ohne Kontaktierung (Ordner)', 'NumberTitle', 'off');
    ax = axes(fig);
    hold(ax, 'on');
    for m = 1:numel(erg)
        plot(ax, real(erg(m).Zkorrigiert) * MILLI, -imag(erg(m).Zkorrigiert) * MILLI, '-o', 'MarkerSize', MARKER, ...
             'DisplayName', strrep(namen{m}, '_', '\_'));
    end
    grid(ax, 'on'); box(ax, 'on'); axis(ax, 'equal');
    xlabel(ax, 'Re(Z) [m\Omega]'); ylabel(ax, '-Im(Z) [m\Omega]');
    title(ax, sprintf('%d Stackmessungen ohne Kontaktierung', numel(erg)));
    legend(ax, 'Location', 'eastoutside');
    if interaktiv
        msgbox(sprintf('%d Stackmessung(en) korrigiert, %d uebersprungen.\n\nAusgabe je Messung im jeweiligen Messordner:\n<Stackmessung>_ohneKontakt.txt', ...
                       numel(erg), uebersprungen), 'EIS_Stack_Korrektur');
    end
end

function k = normieren(k)
% je Zelle ein Zellarray von Kontaktierungsdateien
    if ischar(k) || isstring(k)
        k = cellstr(k);
    end
    for i = 1:numel(k)
        k{i} = cellstr(k{i});
    end
end

function [stackDatei, kontaktDateien, modelle, kopplung] = dialoge(MODELLE, MODELL_STANDARD)
    FILTER = {'*.txt;*.csv;*.xlsx;*.xls', 'EIS-Messdaten (*.txt, *.csv, *.xlsx)'};
    OPT_EINZEL = 'Einzelne Stackmessung';
    OPT_ORDNER = 'Ganzer Messordner';
    stackDatei = '';  kontaktDateien = {};  modelle = {};  kopplung = '';

    wahl = questdlg('Was soll korrigiert werden?', 'Stack-Korrektur', OPT_EINZEL, OPT_ORDNER, OPT_EINZEL);
    switch wahl
        case OPT_EINZEL
            [nm, o] = uigetfile(FILTER, 'Stackmessung auswaehlen');
            if isequal(nm, 0), return; end
            stack = fullfile(o, nm);
            d = EIS_Datei_lesen(stack);
            standard = '2';
            if ~isempty(d.stackZellen)
                standard = sprintf('%d', numel(d.stackZellen));
            end
            antwort = inputdlg('Wie viele Zellen waren bei der Stackmessung an der Rail angeschlossen?', ...
                               'Anzahl der Zellen', 1, {standard});
            if isempty(antwort), return; end
            n = round(str2double(antwort{1}));
            if ~isfinite(n) || n < 1
                error('EIS_Stack_Korrektur:anzahl', 'Ungueltige Anzahl der Zellen: %s', antwort{1});
            end
        case OPT_ORDNER
            o = uigetdir('', 'Messordner mit Stackmessungen (z. B. Messung_Automatik_...)');
            if isequal(o, 0), return; end
            m = EIS_Stackmessungen_suchen(o);
            if isempty(m)
                errordlg('Keine Stackmessung (*_S.txt) im Ordner gefunden', 'Stack-Korrektur');
                return;
            end
            n = max(cellfun(@max, {m.zellen}));         % Kontaktierung fuer Zelle 1 ... n
            fprintf('%d Stackmessung(en) gefunden, Zellen 1 ... %d\n', numel(m), n);
            stack = o;
        otherwise
            return;
    end

    kontaktDateien = cell(1, n);
    modelle = cell(1, n);
    kOrdner = o;
    for k = 1:n
        [kontaktDateien{k}, kOrdner] = EIS_Kontakt_Dateien_waehlen(k, n, kOrdner);
        if isempty(kontaktDateien{k}), kontaktDateien = {}; return; end
        [wahl, ok] = listdlg('ListString', MODELLE, 'SelectionMode', 'single', 'InitialValue', find(strcmp(MODELLE, MODELL_STANDARD)), ...
                             'Name', sprintf('Zelle %d', k), 'PromptString', sprintf('Modell fuer die Kontaktierung von Zelle %d:', k), ...
                             'ListSize', [260 90]);
        if ~ok, kontaktDateien = {}; return; end
        modelle{k} = MODELLE{wahl};
    end
    [nm, ok] = uigetfile(FILTER, 'Optional: Kopplung (Stack_Kopplung.txt, EIS_Kopplung) - Abbrechen = ohne Kopplung', o);
    if ~isequal(nm, 0)
        kopplung = fullfile(ok, nm);
    end
    stackDatei = stack;
end
