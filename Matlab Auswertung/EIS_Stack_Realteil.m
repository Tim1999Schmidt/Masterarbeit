function erg = EIS_Stack_Realteil(ordner, frequenz, varargin)
% EIS_Stack_Realteil  Realteil bei einer oder mehreren Frequenzen ueber alle korrigierten
%                     Stackmessungen eines Ordners
%
%   Sucht im Ordner (z. B. ..._Automatik_...) alle Stackmessungen *_S.txt
%   (EIS_Stackmessungen_suchen) und dazu die korrigierten Dateien *_S_ohneKontakt.txt
%   (EIS_Stack_Korrektur). Bei den gewaehlten Frequenzen wird Re(Z) jeder Messung gelesen und
%   ueber der Messung, der Zeit oder der Temperatur einer Zelle aufgetragen.
%
%   erg = EIS_Stack_Realteil
%       Dialoge: Ordner, Frequenz(en) (Mehrfachauswahl mit Strg/Shift aus der ersten
%       korrigierten Datei), x-Achse, bei mehreren Frequenzen die Darstellung
%   erg = EIS_Stack_Realteil(ordner, frequenzen)
%       frequenzen in Hz (Skalar oder Vektor, z. B. [10 100 1000]); verwendet wird jeweils die
%       naechstliegende Frequenz jeder Datei
%   erg = EIS_Stack_Realteil(..., 'Darstellung', 'Relativ')
%       bei mehreren Frequenzen:
%       'Teilplots' (Standard) ein Diagramm je Frequenz, jede y-Achse auf den Wertebereich
%                   dieser Frequenz begrenzt
%       'Relativ'   alle Frequenzen in einem Diagramm als Aenderung von Re(Z) in % bezogen
%                   auf die Messung mit dem kleinsten x-Wert (z. B. tiefste Temperatur)
%       'Absolut'   alle Frequenzen in einem Diagramm in mOhm
%   erg = EIS_Stack_Realteil(..., 'XAchse', 'Temperatur')
%       'Messung'        (Standard) Nummer der Messung (M001, M002, ...)
%       'Zeit'           Startzeit der Messung in h seit der ersten Messung
%       'Temperatur'     Temperatur einer Zelle (siehe 'Zelle')
%       'Mitteltemperatur' Mittelwert der Temperaturen aller verbundenen Zellen
%   erg = EIS_Stack_Realteil(..., 'Zelle', 2)
%       Zelle (BM) fuer 'Temperatur'; Standard: die Zelle mit der groessten
%       Temperaturspanne im Ordner (bei einer Rampe die geregelte Zelle)
%   erg = EIS_Stack_Realteil(..., 'TemperaturQuelle', 'Auto')
%       'Auto' (Standard: PT1000, sonst Tab-Sensor), 'PT1000' oder 'Tab'
%   erg = EIS_Stack_Realteil(..., 'Gemessen', true)
%       gemessenen Stack (ohne Korrektur) zusaetzlich gestrichelt einzeichnen (Standard: false).
%       'Teilplots'/'Absolut': auf einer eigenen rechten y-Achse; die linke Achse zeigt immer nur
%       den Wertebereich des korrigierten Stacks. 'Relativ': in derselben Achse (ebenfalls in %).
%   erg = EIS_Stack_Realteil(..., 'Ausgabe', 'pfad\Realteil.txt')
%       Tabelle speichern (Standard: '' = nicht speichern)
%
%   Rueckgabe (Struktur):
%     erg.fSoll      gewuenschte Frequenzen [Hz] (Zeilenvektor, Spalte k gehoert zu fSoll(k))
%     erg.f          verwendete Frequenz je Messung und Frequenz [Hz] (Zeile = Messung)
%     erg.reKorr     Re(Z) des korrigierten Stacks [Ohm] (Zeile = Messung, Spalte = Frequenz)
%     erg.reStack    Re(Z) des gemessenen Stacks [Ohm]
%     erg.x, erg.xText  Werte und Beschriftung der x-Achse
%     erg.temp       Temperatur je Messung und Zelle [degC] (Zeile = Messung, Spalte = BM)
%     erg.zeit_h     Startzeit in h seit der ersten Messung
%     erg.namen      Namen der korrigierten Dateien

    X_ACHSEN = {'Messung', 'Zeit', 'Temperatur', 'Mitteltemperatur'};
    DARSTELLUNGEN = {'Teilplots', 'Relativ', 'Absolut'};
    PROZENT = 100;
    QUELLEN  = {'Auto', 'PT1000', 'Tab'};
    KORR_ENDE = '_ohneKontakt';
    FREQ_TOLERANZ = 0.02;                    % rel. Abweichung zur gewuenschten Frequenz -> Warnung
    MILLI = 1e3;
    STUNDE_PRO_TAG = 24;
    MARKER = 5;
    RAND = 0.1;                              % Rand der y-Achse, Anteil des Wertebereichs

    interaktiv = nargin < 1 || isempty(ordner);
    if interaktiv
        ordner = uigetdir('', 'Messordner mit korrigierten Stackmessungen (z. B. ..._Automatik_...)');
        if isequal(ordner, 0), erg = []; return; end
    end
    if nargin < 2
        frequenz = [];
    end

    p = inputParser;
    addParameter(p, 'XAchse', '', @(s) any(strcmpi(s, [X_ACHSEN {''}])));
    addParameter(p, 'Zelle', [], @(z) isempty(z) || (isscalar(z) && z >= 1));
    addParameter(p, 'TemperaturQuelle', 'Auto', @(s) any(strcmpi(s, QUELLEN)));
    addParameter(p, 'Gemessen', false, @(b) islogical(b) || isnumeric(b));
    addParameter(p, 'Darstellung', '', @(s) any(strcmpi(s, [DARSTELLUNGEN {''}])));
    addParameter(p, 'Ausgabe', '', @(s) ischar(s) || isstring(s));
    parse(p, varargin{:});
    xAchse = p.Results.XAchse;
    zelle  = p.Results.Zelle;
    quelle = p.Results.TemperaturQuelle;
    gemessen = logical(p.Results.Gemessen);
    darstellung = p.Results.Darstellung;

    % ---- Messungen und korrigierte Dateien ----
    messungen = EIS_Stackmessungen_suchen(ordner);
    korr = {};  stack = {};
    for m = 1:numel(messungen)
        [o, name] = fileparts(messungen(m).stack);
        k = fullfile(o, [name KORR_ENDE '.txt']);
        if exist(k, 'file') == 2
            korr{end + 1} = k;                   %#ok<AGROW>
            stack{end + 1} = messungen(m).stack; %#ok<AGROW>
        end
    end
    fehlend = numel(messungen) - numel(korr);
    if isempty(korr)
        meldung = sprintf(['Keine korrigierten Stackmessungen (*_S%s.txt) gefunden in\n%s\n\n' ...
                           '%d Stackmessung(en) ohne Korrektur - zuerst EIS_Stack_Korrektur ausfuehren.'], ...
                          KORR_ENDE, ordner, numel(messungen));
        if interaktiv, errordlg(meldung, 'EIS_Stack_Realteil'); end
        error('EIS_Stack_Realteil:keineDaten', '%s', meldung);
    end
    if fehlend > 0
        warning('EIS_Stack_Realteil:fehlend', '%d Stackmessung(en) ohne *%s.txt werden uebersprungen', ...
                fehlend, KORR_ENDE);
    end

    % ---- Frequenz ----
    d1 = EIS_Datei_lesen(korr{1});
    if isempty(frequenz)
        fListe = sort(unique(d1.f), 'descend');
        texte = arrayfun(@(f) sprintf('%g Hz', f), fListe, 'UniformOutput', false);
        [wahl, ok] = listdlg('ListString', texte, 'SelectionMode', 'multiple', 'Name', 'Frequenz', ...
                             'PromptString', {'Frequenz(en) fuer Re(Z):', '(Mehrfachauswahl mit Strg/Shift)'}, ...
                             'ListSize', [220 300]);
        if ~ok || isempty(wahl), erg = []; return; end
        frequenz = fListe(wahl);
    end
    frequenz = reshape(sort(unique(frequenz), 'descend'), 1, []);
    nf = numel(frequenz);

    % ---- Werte je Messung ----
    n = numel(korr);
    nBm = max(cellfun(@max, {messungen.zellen}));
    erg = struct('fSoll', frequenz, 'f', nan(n, nf), 'reKorr', nan(n, nf), 'reStack', nan(n, nf), 'x', [], 'xText', '', ...
                 'temp', nan(n, nBm), 'zeit_h', nan(n, 1), 'namen', {cell(n, 1)}, 'zellen', {cell(n, 1)});
    startTag = nan(n, 1);
    nummer = nan(n, 1);
    for m = 1:n
        dk = EIS_Datei_lesen(korr{m});
        ds = EIS_Datei_lesen(stack{m});
        for k = 1:nf
            [~, i] = min(abs(dk.f - frequenz(k)));
            erg.f(m, k) = dk.f(i);
            erg.reKorr(m, k) = dk.re(i);
            [~, j] = min(abs(ds.f - frequenz(k)));
            erg.reStack(m, k) = ds.re(j);
        end
        [~, erg.namen{m}] = fileparts(korr{m});
        z = ds.stackZellen;
        if isempty(z), z = [ds.zellen.bm]; end
        erg.zellen{m} = z;
        for b = 1:nBm
            t = EIS_Zell_Temperatur(b, ds);
            erg.temp(m, b) = temperaturWaehlen(t, quelle);
        end
        startTag(m) = startZeit(stack{m});
        tok = regexp(erg.namen{m}, '_M(\d+)_', 'tokens', 'once');
        if ~isempty(tok)
            nummer(m) = str2double(tok{1});
        else
            nummer(m) = m;
        end
    end
    for k = 1:nf
        abweichend = abs(erg.f(:, k) - frequenz(k)) > FREQ_TOLERANZ * frequenz(k);
        if any(abweichend)
            warning('EIS_Stack_Realteil:frequenz', '%d Messung(en): %g Hz nicht gemessen, verwendet: %s Hz', ...
                    nnz(abweichend), frequenz(k), strjoin(arrayfun(@(f) sprintf('%g', f), ...
                    unique(erg.f(abweichend, k)), 'UniformOutput', false), ', '));
        end
    end
    erg.zeit_h = (startTag - min(startTag)) * STUNDE_PRO_TAG;
    [~, reihenfolge] = sort(nummer);                % nach Messnummer sortieren
    if all(isfinite(startTag))
        [~, reihenfolge] = sort(startTag);
    end
    felder = {'f', 'reKorr', 'reStack', 'temp', 'zeit_h', 'namen', 'zellen'};
    for k = 1:numel(felder)
        erg.(felder{k}) = erg.(felder{k})(reihenfolge, :);
    end
    nummer = nummer(reihenfolge);

    % ---- x-Achse ----
    if isempty(xAchse)
        if interaktiv
            [wahl, ok] = listdlg('ListString', X_ACHSEN, 'SelectionMode', 'single', 'Name', 'x-Achse', ...
                                 'PromptString', 'Re(Z) auftragen ueber:', 'ListSize', [200 80]);
            if ~ok, return; end
            xAchse = X_ACHSEN{wahl};
        else
            xAchse = X_ACHSEN{1};
        end
    end
    if isempty(darstellung)
        darstellung = DARSTELLUNGEN{1};
        if interaktiv && nf > 1
            [wahl, ok] = listdlg('ListString', {'Teilplots (ein Diagramm je Frequenz)', ...
                                 'Relativ (Aenderung in % in einem Diagramm)', 'Absolut (mOhm in einem Diagramm)'}, ...
                                 'SelectionMode', 'single', 'Name', 'Darstellung', ...
                                 'PromptString', sprintf('%d Frequenzen darstellen als:', nf), 'ListSize', [280 80]);
            if ~ok, return; end
            darstellung = DARSTELLUNGEN{wahl};
        end
    end
    if interaktiv && ~any(strcmpi(varargin(1:2:end), 'Gemessen'))
        OPT_NEIN = 'Nein';  OPT_JA = 'Ja (rechte Achse)';
        gemessen = strcmp(questdlg('Gemessenen Stack (ohne Korrektur) zusaetzlich einzeichnen?', ...
                                   'EIS_Stack_Realteil', OPT_NEIN, OPT_JA, OPT_NEIN), OPT_JA);
    end
    spanne = max(erg.temp, [], 1) - min(erg.temp, [], 1);
    switch lower(xAchse)
        case 'messung'
            erg.x = nummer;
            erg.xText = 'Messung';
        case 'zeit'
            erg.x = erg.zeit_h;
            erg.xText = 'Zeit seit erster Messung [h]';
        case 'temperatur'
            if isempty(zelle)
                [~, zelle] = max(spanne);           % NaN-Spalten (Zelle ohne Sensor) zaehlen nicht
                if interaktiv && nBm > 1
                    texte = arrayfun(@(b) sprintf('Zelle %d (%.1f ... %.1f degC)', b, min(erg.temp(:, b)), ...
                                     max(erg.temp(:, b))), 1:nBm, 'UniformOutput', false);
                    [wahl, ok] = listdlg('ListString', texte, 'SelectionMode', 'single', 'Name', 'Zelle', ...
                                         'InitialValue', zelle, 'PromptString', 'Temperatur welcher Zelle?', ...
                                         'ListSize', [260 80]);
                    if ~ok, return; end
                    zelle = wahl;
                end
            end
            if zelle > nBm
                error('EIS_Stack_Realteil:zelle', 'Keine Temperatur fuer Zelle %d', zelle);
            end
            erg.x = erg.temp(:, zelle);
            erg.xText = sprintf('Temperatur Zelle %d [\\circC] (%s)', zelle, quelle);
        case 'mitteltemperatur'
            erg.x = nan(n, 1);
            for m = 1:n
                erg.x(m) = mean(erg.temp(m, erg.zellen{m}), 'omitnan');
            end
            erg.xText = sprintf('Mittlere Temperatur der verbundenen Zellen [\\circC] (%s)', quelle);
    end

    % ---- Ausgabe ----
    fVerw = median(erg.f, 1);                       % verwendete Frequenz je Spalte
    fText = arrayfun(@(f) sprintf('%g Hz', f), fVerw, 'UniformOutput', false);
    fprintf('\nEIS_Stack_Realteil: %d Messung(en), %s, %s\n', n, strjoin(fText, ', '), ordner);
    fprintf('  %-60s %10s', 'Datei', 'x');
    fprintf(' %14s', fText{:});
    fprintf('   (Re korrigiert / mOhm)\n');
    for m = 1:n
        fprintf('  %-60s %10.3f', erg.namen{m}, erg.x(m));
        fprintf(' %14.4f', erg.reKorr(m, :) * MILLI);
        fprintf('\n');
    end
    if ~isempty(char(p.Results.Ausgabe))
        tabelleSchreiben(char(p.Results.Ausgabe), erg, fVerw, xAchse);
    end

    [~, ordnerName] = fileparts(ordner);
    titelText = strrep(ordnerName, '_', '\_');
    fig = figure('Color', 'w', 'Name', sprintf('Re(Z) bei %s', strjoin(fText, ', ')), 'NumberTitle', 'off');
    if nf == 1 || strcmpi(darstellung, 'Teilplots')
        nSpalten = ceil(sqrt(nf));
        nZeilen = ceil(nf / nSpalten);
        for k = 1:nf
            if nf == 1
                ax = axes(fig);
            else
                ax = subplot(nZeilen, nSpalten, k, 'Parent', fig);
            end
            einzelPlot(ax, erg.x, erg.reKorr(:, k) * MILLI, erg.reStack(:, k) * MILLI, gemessen, MARKER, RAND);
            ylabel(ax, 'Re(Z) [m\Omega]');
            xlabel(ax, erg.xText);
            if nf == 1
                title(ax, {titelText, sprintf('Re(Z) bei %s ohne Kontaktierung', fText{k})});
            else
                title(ax, fText{k});
            end
        end
        if nf > 1 && exist('sgtitle', 'file') == 2
            sgtitle(fig, {titelText, 'Re(Z) ohne Kontaktierung'});
        end
        return;
    end

    ax = axes(fig);
    farben = lines(nf);
    if strcmpi(darstellung, 'Relativ')
        [~, iRef] = min(erg.x);                     % Bezug: kleinster x-Wert
        hold(ax, 'on');
        for k = 1:nf
            y = (erg.reKorr(:, k) / erg.reKorr(iRef, k) - 1) * PROZENT;
            plot(ax, erg.x, y, '-o', 'Color', farben(k, :), 'MarkerSize', MARKER, 'DisplayName', fText{k});
            if gemessen
                y = (erg.reStack(:, k) / erg.reStack(iRef, k) - 1) * PROZENT;
                plot(ax, erg.x, y, '--s', 'Color', farben(k, :), 'MarkerSize', MARKER, ...
                     'DisplayName', [fText{k} ' gemessen']);
            end
        end
        ylabel(ax, sprintf('\\DeltaRe(Z) / Re(Z) bei x = %.4g [%%]', erg.x(iRef)));
    else                                            % 'Absolut'
        if gemessen, yyaxis(ax, 'left'); end
        hold(ax, 'on');
        for k = 1:nf
            plot(ax, erg.x, erg.reKorr(:, k) * MILLI, '-o', 'Color', farben(k, :), 'MarkerSize', MARKER, ...
                 'DisplayName', fText{k});
        end
        ylabel(ax, 'Re(Z) ohne Kontaktierung [m\Omega]');
        achseEng(ax, erg.reKorr * MILLI, RAND);
        if gemessen
            yyaxis(ax, 'right');
            hold(ax, 'on');
            for k = 1:nf
                plot(ax, erg.x, erg.reStack(:, k) * MILLI, '--s', 'Color', farben(k, :), 'MarkerSize', MARKER, ...
                     'DisplayName', [fText{k} ' gemessen']);
            end
            ylabel(ax, 'Re(Z) gemessen [m\Omega]');
            achseEng(ax, erg.reStack * MILLI, RAND);
        end
    end
    grid(ax, 'on'); box(ax, 'on');
    xlabel(ax, erg.xText);
    title(ax, {titelText, 'Re(Z) ohne Kontaktierung'});
    legend(ax, 'Location', 'eastoutside');
end

function einzelPlot(ax, x, yKorr, yStack, gemessen, marker, randAnteil)
% eine Frequenz: korrigierter Stack, optional gemessener Stack auf rechter Achse
    if gemessen
        yyaxis(ax, 'left');
    end
    plot(ax, x, yKorr, '-o', 'MarkerSize', marker, 'DisplayName', 'Stack ohne Kontaktierung');
    achseEng(ax, yKorr, randAnteil);
    grid(ax, 'on'); box(ax, 'on');
    if gemessen                                     % eigene Achse: Bereich des korrigierten Stacks bleibt
        yyaxis(ax, 'right');
        plot(ax, x, yStack, '--s', 'MarkerSize', marker, 'DisplayName', 'Stack gemessen');
        ylabel(ax, 'Re(Z) gemessen [m\Omega]');
        achseEng(ax, yStack, randAnteil);
        yyaxis(ax, 'left');
        legend(ax, 'Location', 'best');
    end
end

function achseEng(ax, y, randAnteil)
% y-Achse auf den Wertebereich der Daten (plus Rand) begrenzen
    y = y(isfinite(y(:)));
    if isempty(y), return; end
    spanne = max(y) - min(y);
    if spanne <= 0
        spanne = abs(max(y));                       % alle Werte gleich: Rand relativ zum Wert
    end
    if spanne > 0
        ylim(ax, [min(y) - randAnteil * spanne, max(y) + randAnteil * spanne]);
    end
end

function t = temperaturWaehlen(t, quelle)
% PT1000 oder Tab-Sensor; 'Auto': PT1000, sonst Tab
    switch lower(quelle)
        case 'pt1000'
            t = t.pt1000;
        case 'tab'
            t = t.tab;
        otherwise
            if isfinite(t.pt1000)
                t = t.pt1000;
            else
                t = t.tab;
            end
    end
end

function tag = startZeit(datei)
% Startzeit aus der Kopfzeile "# Start: yyyy-MM-dd HH:mm:ss" als datenum (NaN wenn nicht vorhanden)
    tag = NaN;
    tok = regexp(fileread(datei), '#\s*Start:\s*(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)', 'tokens', 'once');
    if ~isempty(tok)
        v = str2double(tok);                          % [Jahr Monat Tag Stunde Minute Sekunde]
        tag = datenum(v(1), v(2), v(3), v(4), v(5), v(6));
    end
end

function tabelleSchreiben(datei, erg, f, xAchse)
% Tabelle: Datei, x, Zeit, Re korrigiert und gemessen je Frequenz, Temperaturen je Zelle
    fid = fopen(datei, 'w');
    assert(fid > 0, 'Konnte Datei nicht schreiben: %s', datei);
    fprintf(fid, '# Re(Z) bei %s Hz, x-Achse: %s\n', strjoin(arrayfun(@(v) sprintf('%g', v), f, ...
            'UniformOutput', false), ', '), xAchse);
    fprintf(fid, 'Datei\tx\tZeit/h');
    fprintf(fid, '\tRe_korr_%gHz/Ohm', f);
    fprintf(fid, '\tRe_gemessen_%gHz/Ohm', f);
    fprintf(fid, '\tT_Zelle%d/degC', 1:size(erg.temp, 2));
    fprintf(fid, '\n');
    for m = 1:numel(erg.namen)
        fprintf(fid, '%s\t%.4f\t%.4f', erg.namen{m}, erg.x(m), erg.zeit_h(m));
        fprintf(fid, '\t%.8f', erg.reKorr(m, :), erg.reStack(m, :));
        fprintf(fid, '\t%.2f', erg.temp(m, :));
        fprintf(fid, '\n');
    end
    fclose(fid);
    fprintf('Gespeichert: %s\n', datei);
end
