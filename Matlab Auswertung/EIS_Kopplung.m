function erg = EIS_Kopplung(quelle, kontaktDateien, varargin)
% EIS_Kopplung  Bestimmt die Kopplungsimpedanz Z_s der parallelen Zweige im Stack
%
%   Bei der Kontaktierungsbestimmung (EIS_Kontaktierung) haengt nur EINE Zelle an der Rail.
%   Sind mehrere Zellen verbunden, koppeln ihre Zweige magnetisch (Gegeninduktivitaet der
%   Stromschleifen zwischen positiver und negativer Rail). Im Ersatzschaltbild ist das ein
%   gemeinsames Laengselement Z_s (T-Ersatzschaltbild der Kopplung):
%       Z_Stack = Z_s + ( Summe_k 1/(Z_k + Z_K,k - Z_s) )^-1
%   Z_k: Einzelzellmessung, Z_K,k: Kontaktierung von Zelle k (aus der Bestimmung mit nur
%   einer Zelle, enthaelt Z_s voll). Mit einer Zelle hebt sich Z_s heraus; mit N Zellen
%   ergibt sich ohne Kompensation auf dem korrigierten Stack ein Fehler von ca. (N-1)/N * Z_s.
%   Annahme: alle Zweigpaare koppeln gleich stark (fuer zwei Zellen immer erfuellt).
%
%   Aus Stackmessung und Einzelzellmessungen DERSELBEN Messung wird Z_s je Frequenz exakt
%   bestimmt (Newton-Verfahren; fuer zwei Zellen identisch mit der geschlossenen Loesung
%   Z_s = Z_S - sqrt((A - Z_S)(B - Z_S)), A = Z_1 + Z_K1, B = Z_2 + Z_K2). Ueber mehrere
%   Messungen wird frequenzweise gemittelt. Die Kontaktierung wird dabei auf die Temperatur
%   der jeweiligen Messung interpoliert (EIS_Kontakt_Impedanz).
%
%   erg = EIS_Kopplung
%       Dialoge: Automatikordner oder einzelne Messung, je Zelle Kontaktierungsdatei(en)
%   erg = EIS_Kopplung(ordner, kontaktDateien)
%       alle Messungen eines Ordners (z. B. Messung_Automatik_...): je Unterordner eine
%       Stackmessung *_S.txt und die Einzelzellmessungen *_C1.txt, *_C2.txt, ...;
%       Messungen mit nur einer verbundenen Zelle werden uebersprungen
%   erg = EIS_Kopplung({stackDatei, {einzel1, einzel2}}, kontaktDateien)
%       eine Messung (Einzelzellmessungen in der Reihenfolge der Zellen)
%   kontaktDateien: je Zelle eine Kontaktierungsdatei oder ein Zellarray mehrerer Dateien
%       derselben Zelle bei verschiedenen Temperaturen, z. B.
%       {{'K1_5C.txt','K1_25C.txt','K1_45C.txt'}, {'K2_5C.txt','K2_25C.txt','K2_45C.txt'}}
%   erg = EIS_Kopplung(..., 'Modell', 'Messdaten')
%       Kontaktierung: 'Messdaten' (Standard) oder Ersatzschaltbild wie EIS_Kontakt_Modell
%   erg = EIS_Kopplung(..., 'TemperaturQuelle', 'Auto')
%       'Auto' (Standard: PT1000 des PM, sonst Tab-Sensor), 'PT1000' oder 'Tab'
%   erg = EIS_Kopplung(..., 'MaxTemperaturDifferenz', 1)
%       nur Messungen verwenden, bei denen sich die Zelltemperaturen (Sensor wie bei
%       'TemperaturQuelle') um hoechstens diesen Wert in K unterscheiden. Standard: Inf (alle).
%       Hinweis: Z_s wird mit den gemessenen Einzelimpedanzen bestimmt, unterschiedliche
%       Zellimpedanzen sind dabei kein Problem (Lauf 2026-12-10: Mittel aus gleich und
%       ungleich temperierten Messungen weicht um ca. 10 uOhm ab, im Bereich der Streuung).
%       Die Gleichzellen-Annahme gilt erst in EIS_Stack_Korrektur.
%   erg = EIS_Kopplung(..., 'Ausgabe', 'pfad\Stack_Kopplung.txt')
%       Standard: Stack_Kopplung.txt im Ordner bzw. neben der Stackmessung
%
%   Ausgabe: <Name>.txt und <Name>_Komma.txt (Format der MM-Messdateien, mittleres Z_s),
%   Diagramme (Re(Z_s) und L_s = Im(Z_s)/(2 pi f) je Messung) und die Struktur erg
%   (.f, .Zs Mittelwert, .ZsJe je Messung, .streuung, .Ls, .messungen).
%   Verwendung: EIS_Stack_Korrektur(..., 'Kopplung', 'Stack_Kopplung.txt').

    MODELLE  = {'RL_Skin', 'RL_parallel_C', 'RLC_seriell', 'Messdaten'};
    QUELLEN  = {'Auto', 'PT1000', 'Tab'};
    AUSGABE_NAME   = 'Stack_Kopplung';
    MIN_ZELLEN     = 2;          % Kopplung gibt es erst ab zwei verbundenen Zellen
    F_L_MIN        = 300;        % Hz: unterhalb ist w*L_s klein gegen das Rauschen, L_s nicht bestimmbar
    NANO  = 1e9;                 % H -> nH
    MIKRO = 1e6;                 % Ohm -> uOhm
    MARKER = 4;
    LINIE_EINZELN = 0.5;
    LINIE_MITTEL  = 2;
    GRAU = [0.6 0.6 0.6];

    % ---- Argumente / Dialoge ----
    p = inputParser;
    addParameter(p, 'Modell', 'Messdaten', @(s) any(strcmp(s, MODELLE)));
    addParameter(p, 'TemperaturQuelle', 'Auto', @(s) any(strcmpi(s, QUELLEN)));
    addParameter(p, 'Ausgabe', '', @(s) ischar(s) || isstring(s));
    addParameter(p, 'MaxTemperaturDifferenz', Inf, @(x) isnumeric(x) && isscalar(x) && x >= 0);
    parse(p, varargin{:});
    modell = p.Results.Modell;
    tQuelle = p.Results.TemperaturQuelle;
    maxDeltaT = p.Results.MaxTemperaturDifferenz;
    interaktiv = nargin < 2;
    if interaktiv
        [quelle, kontaktDateien, maxDeltaT] = dialoge(maxDeltaT);
        if isempty(quelle)
            fprintf('EIS_Kopplung: abgebrochen (keine vollstaendige Auswahl)\n');
            erg = [];
            return;
        end
    end

    % ---- Messungen zusammenstellen ----
    if ischar(quelle) || isstring(quelle)
        ordner = char(quelle);
        messungen = messungenSuchen(ordner, MIN_ZELLEN);
        standardOrdner = ordner;
    else
        stackDatei = char(quelle{1});
        einzel = cellstr(quelle{2});
        messungen = struct('stack', stackDatei, 'einzel', {einzel}, 'zellen', 1:numel(einzel));
        standardOrdner = fileparts(stackDatei);
    end
    if isempty(messungen)
        error('EIS_Kopplung:keineMessung', 'Keine Stackmessung mit mindestens %d Zellen und zugehoerigen Einzelzellmessungen gefunden', MIN_ZELLEN);
    end
    kontaktDateien = normieren(kontaktDateien);
    ausgabe = char(p.Results.Ausgabe);
    if isempty(ausgabe)
        ausgabe = fullfile(standardOrdner, [AUSGABE_NAME '.txt']);
    end

    % ---- Z_s je Messung ----
    nM = numel(messungen);
    f = [];
    zsJe = [];
    namen = cell(1, nM);
    kontaktText = cell(1, nM);
    verwendet = false(1, nM);
    fprintf('\nEIS_Kopplung: %d Messung(en) gefunden\n', nM);
    for m = 1:nM
        me = messungen(m);
        stack = EIS_Datei_lesen(me.stack);
        fprintf('  %d/%d %s\n', m, nM, stack.name);
        fm = stack.f(:);
        zS = stack.re(:) + 1i * stack.im(:);
        zellen = me.zellen;
        if numel(zellen) < MIN_ZELLEN
            error('EIS_Kopplung:zellen', '%s: nur %d Zelle(n) verbunden', stack.name, numel(zellen));
        end
        if max(zellen) > numel(kontaktDateien)
            error('EIS_Kopplung:kontakt', '%s: keine Kontaktierungsdatei fuer Zelle %d', stack.name, max(zellen));
        end
        tZellen = zellTemperaturen(stack, zellen, tQuelle);
        namen{m} = stack.name;
        if isfinite(maxDeltaT)
            if any(~isfinite(tZellen)) || max(tZellen) - min(tZellen) > maxDeltaT
                fprintf('  uebersprungen (Temperaturen %s degC): %s\n', mat2str(tZellen, 4), stack.name);
                continue;
            end
        end
        A = zeros(numel(fm), numel(zellen));            % Zweigimpedanz Z_k + Z_K,k
        texte = cell(1, numel(zellen));
        for k = 1:numel(zellen)
            ez = EIS_Datei_lesen(me.einzel{k});
            [fe, idx] = unique(ez.f);
            ze = ez.re(idx) + 1i * ez.im(idx);
            zEinzel = interp1(log10(fe), real(ze), log10(fm), 'linear') + ...
                      1i * interp1(log10(fe), imag(ze), log10(fm), 'linear');
            [zK, info] = EIS_Kontakt_Impedanz(kontaktDateien{zellen(k)}, fm, modell, stack, zellen(k), tQuelle);
            A(:, k) = zEinzel + zK;
            texte{k} = info.text;
        end
        zs = kopplungLoesen(A, zS);
        if isempty(f)
            f = fm;
            zsJe = nan(numel(f), nM);
        end
        zsJe(:, m) = interp1(log10(fm), real(zs), log10(f), 'linear') + ...
                     1i * interp1(log10(fm), imag(zs), log10(f), 'linear');
        kontaktText{m} = strjoin(texte, '; ');
        verwendet(m) = true;
    end
    if ~any(verwendet)
        error('EIS_Kopplung:keineMessung', 'Keine Messung erfuellt die Temperaturbedingung (max. %g K Unterschied)', maxDeltaT);
    end
    zsJe = zsJe(:, verwendet);
    namen = namen(verwendet);
    kontaktText = kontaktText(verwendet);
    nM = nnz(verwendet);

    % ---- Mittelwert ueber die Messungen ----
    gueltig = all(isfinite(zsJe), 2);
    if any(~gueltig)
        warning('EIS_Kopplung:bereich', '%d Frequenzen ohne vollstaendige Daten werden weggelassen', nnz(~gueltig));
    end
    f = f(gueltig);
    zsJe = zsJe(gueltig, :);
    zs = mean(zsJe, 2);
    streuung = sqrt(mean(abs(zsJe - zs) .^ 2, 2));      % RMS-Abweichung der Messungen vom Mittel
    w = 2 * pi * f;
    ls = imag(zs) ./ w;                                 % L_s = Im(Z_s) / w
    bandL = f >= F_L_MIN;
    lsMittel = mean(ls(bandL));
    lsJe = mean(imag(zsJe(bandL, :)) ./ w(bandL), 1);

    erg = struct('f', f, 'Zs', zs, 'ZsJe', zsJe, 'streuung', streuung, 'Ls', lsMittel, 'LsJe', lsJe, ...
                 'messungen', {namen});

    fprintf('\nKopplung Z_s aus %d Messung(en), Kontaktierung: %s, Temperatur: %s\n', nM, modell, tQuelle);
    for m = 1:nM
        fprintf('  %-40s L_s = %6.1f nH\n', namen{m}, lsJe(m) * NANO);
    end
    fprintf('  Mittel: L_s = %.1f nH (f >= %g Hz), Re(Z_s) bei %.4g Hz = %.0f uOhm, max. Streuung = %.1f uOhm\n', ...
            lsMittel * NANO, F_L_MIN, max(f), real(zs(f == max(f))) * MIKRO, max(streuung) * MIKRO);

    % ---- Dateien ----
    kopf = {'Kopplungsimpedanz Z_s der parallelen Zweige (T-Ersatzschaltbild der Gegeninduktivitaet)', ...
            'Modell: Z_Stack = Z_s + (Summe_k 1/(Z_k + Z_K,k - Z_s))^-1', ...
            sprintf('Mittelwert aus %d Messung(en), Kontaktierung: %s, Temperatur: %s, max. Temperaturunterschied der Zellen: %g K', ...
                    nM, modell, tQuelle, maxDeltaT), ...
            sprintf('L_s = %.4g H (Mittel ueber f >= %g Hz)', lsMittel, F_L_MIN), ...
            sprintf('max. Streuung zwischen den Messungen = %.3g Ohm', max(streuung))};
    for m = 1:nM
        kopf{end + 1} = sprintf('Messung %d: %s (L_s = %.4g H)', m, namen{m}, lsJe(m)); %#ok<AGROW>
    end
    kopf{end + 1} = ['Kontaktierung Messung 1: ' kontaktText{1}];
    [ordnerA, name] = fileparts(ausgabe);
    EIS_Datei_schreiben(fullfile(ordnerA, [name '.txt']), name, kopf, f, zs, false);
    EIS_Datei_schreiben(fullfile(ordnerA, [name '_Komma.txt']), name, kopf, f, zs, true);
    fprintf('Gespeichert: %s (+ _Komma)\n', fullfile(ordnerA, [name '.txt']));
    if interaktiv
        msgbox(sprintf('L_s = %.1f nH aus %d Messung(en).\n\nGespeichert:\n%s', lsMittel * NANO, nM, ...
                       fullfile(ordnerA, [name '.txt'])), 'EIS_Kopplung');
    end

    % ---- Diagramme ----
    fig = figure('Color', 'w', 'Name', 'Kopplung Z_s', 'NumberTitle', 'off');
    axR = subplot(1, 2, 1, 'Parent', fig);
    semilogx(axR, f, real(zsJe) * MIKRO, '-', 'Color', GRAU, 'LineWidth', LINIE_EINZELN);
    hold(axR, 'on');
    semilogx(axR, f, real(zs) * MIKRO, '-o', 'LineWidth', LINIE_MITTEL, 'MarkerSize', MARKER);
    grid(axR, 'on');
    xlabel(axR, 'f [Hz]'); ylabel(axR, 'Re(Z_s) [\mu\Omega]');
    title(axR, sprintf('Re(Z_s), %d Messung(en) (grau) und Mittel', nM));

    axL = subplot(1, 2, 2, 'Parent', fig);
    semilogx(axL, f, imag(zsJe) ./ w * NANO, '-', 'Color', GRAU, 'LineWidth', LINIE_EINZELN);
    hold(axL, 'on');
    semilogx(axL, f, ls * NANO, '-o', 'LineWidth', LINIE_MITTEL, 'MarkerSize', MARKER);
    grid(axL, 'on');
    xlim(axL, [F_L_MIN, max(f)]);
    xlabel(axL, 'f [Hz]'); ylabel(axL, 'L_s = Im(Z_s)/(2\pi f) [nH]');
    title(axL, sprintf('L_s (Mittel %.1f nH)', lsMittel * NANO));
end

function zs = kopplungLoesen(A, zS)
% Z_s je Frequenz aus Z_S = Z_s + (Summe_k 1/(A_k - Z_s))^-1 (Newton, alle Frequenzen zugleich)
    NEWTON_SCHRITTE = 50;
    NEWTON_TOLERANZ = 1e-12;                            % relative Aenderung bezogen auf |Z_S|
    n = size(A, 2);
    zP = 1 ./ sum(1 ./ A, 2);                           % Parallelschaltung ohne Kopplung
    zs = (zS - zP) * n / (n - 1);                       % Startwert: exakt bei gleichen Zweigen
    for s = 1:NEWTON_SCHRITTE
        y  = 1 ./ (A - zs);
        s1 = sum(y, 2);
        g  = zs + 1 ./ s1 - zS;
        dg = 1 - sum(y .^ 2, 2) ./ s1 .^ 2;
        schritt = g ./ dg;
        zs = zs - schritt;
        if all(abs(schritt) <= NEWTON_TOLERANZ * abs(zS))
            break;
        end
    end
end

function t = zellTemperaturen(stack, zellen, tQuelle)
% Temperatur jeder verbundenen Zelle aus dem Kopf der Stackmessung (PT1000, sonst Tab)
    t = nan(1, numel(zellen));
    for k = 1:numel(zellen)
        z = EIS_Zell_Temperatur(zellen(k), stack);
        if ~strcmpi(tQuelle, 'Tab') && isfinite(z.pt1000)
            t(k) = z.pt1000;
        elseif ~strcmpi(tQuelle, 'PT1000')
            t(k) = z.tab;
        end
    end
end

function messungen = messungenSuchen(ordner, minZellen)
% Stackmessungen mit mindestens minZellen Zellen und allen Einzelzellmessungen
    alle = EIS_Stackmessungen_suchen(ordner, minZellen);
    vollstaendig = true(1, numel(alle));
    for k = 1:numel(alle)
        fehlt = cellfun(@isempty, alle(k).einzel);
        if any(fehlt)
            [~, name] = fileparts(alle(k).stack);
            warning('EIS_Kopplung:einzel', '%s: Einzelzellmessung von Zelle %s fehlt - uebersprungen', ...
                    name, mat2str(alle(k).zellen(fehlt)));
            vollstaendig(k) = false;
        end
    end
    messungen = alle(vollstaendig);
end

function k = normieren(k)
% je Zelle ein Zellarray von Dateinamen
    if ischar(k) || isstring(k)
        k = cellstr(k);
    end
    for i = 1:numel(k)
        k{i} = cellstr(k{i});
    end
end

function [quelle, kontaktDateien, maxDeltaT] = dialoge(maxDeltaT)
    FILTER = {'*.txt;*.csv;*.xlsx;*.xls', 'EIS-Messdaten (*.txt, *.csv, *.xlsx)'};
    OPT_ORDNER = 'Automatikordner';
    OPT_EINZEL = 'Einzelne Messung';
    OPT_ABBRUCH = 'Abbrechen';
    MIN_ZELLEN = 2;
    DELTA_T_GLEICH = 1;          % K: Zellen gelten als gleich temperiert
    OPT_ALLE = 'Alle Messungen';
    OPT_GLEICH = sprintf('Nur gleich temperierte (max. %g K)', DELTA_T_GLEICH);
    quelle = '';  kontaktDateien = {};

    wahl = questdlg('Woraus soll die Kopplung Z_s bestimmt werden?', 'Kopplung', ...
                    OPT_ORDNER, OPT_EINZEL, OPT_ABBRUCH, OPT_ORDNER);
    switch wahl
        case OPT_ORDNER
            o = uigetdir('', 'Ordner mit Stack- und Einzelzellmessungen (z. B. Messung_Automatik_...)');
            if isequal(o, 0), return; end
            m = messungenSuchen(o, MIN_ZELLEN);
            if isempty(m)
                errordlg('Keine Stackmessung mit mindestens zwei Zellen und Einzelzellmessungen gefunden', 'Kopplung');
                return;
            end
            n = max(cellfun(@max, {m.zellen}));
            q = o;
            auswahl = questdlg(['Welche Messungen sollen verwendet werden? (Z_s wird mit den gemessenen ' ...
                                'Einzelimpedanzen bestimmt, ungleiche Temperaturen sind dafuer zulaessig)'], ...
                               'Kopplung', OPT_ALLE, OPT_GLEICH, OPT_ALLE);
            if isempty(auswahl), return; end
            if strcmp(auswahl, OPT_GLEICH)
                maxDeltaT = DELTA_T_GLEICH;
            end
        case OPT_EINZEL
            [nm, o] = uigetfile(FILTER, 'Stackmessung (alle Zellen an der Rail) auswaehlen');
            if isequal(nm, 0), return; end
            stack = fullfile(o, nm);
            [nm, o] = uigetfile(FILTER, 'Einzelzellmessungen derselben Messung (C1, C2, ...; Mehrfachauswahl)', o, ...
                                'MultiSelect', 'on');
            if isequal(nm, 0), return; end
            einzel = sort(fullfile(o, cellstr(nm)));
            if numel(einzel) < MIN_ZELLEN
                errordlg('Mindestens zwei Einzelzellmessungen auswaehlen', 'Kopplung');
                return;
            end
            n = numel(einzel);
            q = {stack, einzel};
        otherwise
            return;
    end

    kd = cell(1, n);
    startOrdner = '';
    for k = 1:n
        [kd{k}, startOrdner] = EIS_Kontakt_Dateien_waehlen(k, n, startOrdner);
        if isempty(kd{k}), return; end
    end
    quelle = q;
    kontaktDateien = kd;
end
