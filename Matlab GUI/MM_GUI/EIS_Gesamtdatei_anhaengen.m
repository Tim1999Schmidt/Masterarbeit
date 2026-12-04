function fullFilePath = EIS_Gesamtdatei_anhaengen(m, seriesInfo, targetLabel, nr)
% EIS_Gesamtdatei_anhaengen  Haengt eine EIS-Messung einer Intervall-/Dauermessung an die
% Gesamtdatei der Messreihe an (eine Datei je Ziel fuer alle Messungen der Reihe)
%
%   m           : Messung (Felder wie bei EIS_Textdatei_schreiben: target, cells [BM U_mV T_degC],
%                 data [Index f_Hz Re_uOhm Im_uOhm], pm (letzte PM-Werte), start, onRail)
%   seriesInfo  : Einstellungen der Reihe (folder = Ordner der Reihe, baseName, comment, cellNames,
%                 settings, seriesText, seriesStart (datetime), suffix ('' oder '_Vorlauf'),
%                 precondText (Vorlauf-Einstellung der Reihe)); m.precondDone = Vorlauf davor
%   targetLabel : Bezeichnung des Messobjekts, z. B. 'Zelle 1 (Zelle_A)' oder 'Stack'
%   nr          : laufende Nummer der Messung in der Reihe (1, 2, ...)
%
% Datei : <Ordner der Reihe>/<Dateiname>_<Ziel>[_Rail][_Vorlauf]_Gesamt.txt und
%         ..._Gesamt_Komma.txt (Dezimalkomma). Kopfzeilen mit '#' nur beim ersten Aufruf,
%         danach je Frequenz eine Zeile (Langformat, tabulatorgetrennt):
%         Nr, V (1 = Vorlauf direkt davor), Startzeit der Messung, t seit Start der Reihe,
%         freq, Re, Im, U und T_Tab der
%         beteiligten Zellen, T_Ist der zugehoerigen PMs (fehlende Werte: NaN).
% Spalten der Zellen / PMs: Zelle k -> BM k und PM k; Stack und Zellen an der Rail -> alle.

    UOHM_PER_OHM = 1e6;
    CELL_COLUMN_BM = 1;  CELL_COLUMN_U = 2;  CELL_COLUMN_T = 3;
    DATA_COLUMN_F = 2;   DATA_COLUMN_RE = 3; DATA_COLUMN_IM = 4;
    RAIL_SUFFIX  = '_Rail';
    TOTAL_SUFFIX = '_Gesamt';
    COMMA_SUFFIX = '_Komma';
    TIME_FORMAT  = 'yyyy-MM-dd''T''HH:mm:ss';      % ohne Leerzeichen (eine Spalte)
    CELL_PREFIX  = 'C';                            % Ziel C<k> = Zelle k

    onRail = isfield(m, 'onRail') && m.onRail;

    % beteiligte BMs / PMs (feste Spaltenzahl je Datei)
    nBm = numel(seriesInfo.cellNames);
    nPm = numel(m.pm);
    if startsWith(m.target, CELL_PREFIX) && ~onRail
        k = str2double(m.target(numel(CELL_PREFIX) + 1:end));
        bmList = k;
        pmList = k(k <= nPm);
    else
        bmList = 1:nBm;
        pmList = 1:nPm;
    end

    baseName = sprintf('%s_%s', seriesInfo.baseName, m.target);
    if onRail
        baseName = [baseName RAIL_SUFFIX];
    end
    baseName = [baseName seriesInfo.suffix TOTAL_SUFFIX];
    fullFilePath  = fullfile(seriesInfo.folder, [baseName '.txt']);
    commaFilePath = fullfile(seriesInfo.folder, [baseName COMMA_SUFFIX '.txt']);

    txt = '';
    if ~exist(fullFilePath, 'file')
        txt = header();
    end
    tRel = seconds(m.start - seriesInfo.seriesStart);
    tStr = char(m.start, TIME_FORMAT);
    precondDone = isfield(m, 'precondDone') && m.precondDone;
    extra = '';
    for k = bmList
        row = find(m.cells(:, CELL_COLUMN_BM) == k, 1);
        if isempty(row)
            extra = [extra sprintf('\t%8s\t%8s', 'NaN', 'NaN')]; %#ok<AGROW>
        else
            extra = [extra sprintf('\t%8d\t%8.2f', m.cells(row, CELL_COLUMN_U), m.cells(row, CELL_COLUMN_T))]; %#ok<AGROW>
        end
    end
    for k = pmList
        if isempty(m.pm(k).tAct)
            extra = [extra sprintf('\t%8s', 'NaN')]; %#ok<AGROW>
        else
            extra = [extra sprintf('\t%8.2f', m.pm(k).tAct)]; %#ok<AGROW>
        end
    end
    for r = 1:size(m.data, 1)
        txt = [txt sprintf('%6d\t%d\t%s\t%10.1f\t%12.2f\t%12.6f\t%12.6f%s\n', nr, precondDone, tStr, tRel, ...
               m.data(r, DATA_COLUMN_F), m.data(r, DATA_COLUMN_RE) / UOHM_PER_OHM, ...
               m.data(r, DATA_COLUMN_IM) / UOHM_PER_OHM, extra)]; %#ok<AGROW>
    end

    appendText(fullFilePath, txt);
    appendText(commaFilePath, strrep(txt, '.', ','));   % Kopie mit Dezimalkomma (z. B. fuer Excel)

    % ---------------------------------------------------------------- Kopfzeilen
    function h = header()
        s = seriesInfo.settings;
        h = sprintf('# %s\n# \n', baseName);
        h = [h sprintf('# Kommentar: %s\n', seriesInfo.comment)];
        h = [h sprintf('# Messobjekt: %s\n', targetLabel)];
        h = [h sprintf('# Messreihe: %s\n', seriesInfo.seriesText)];
        h = [h sprintf('# Start der Reihe: %s\n', char(seriesInfo.seriesStart, 'yyyy-MM-dd HH:mm:ss'))];
        h = [h sprintf('# \n')];
        for kk = bmList
            name = '';
            if kk <= nBm
                name = char(seriesInfo.cellNames(kk));
            end
            h = [h sprintf('# BM %d %s\n', kk, name)]; %#ok<AGROW>
        end
        if strcmp(m.target, 'S') && isfield(s, 'stackCells')
            h = [h sprintf('# Stack: an der Rail verbunden (CONNECT_Z = 1): Zelle %s\n', s.stackCells)];
        end
        if isfield(s, 'precond') && s.precond
            preText = '';
            if isfield(seriesInfo, 'precondText')
                preText = seriesInfo.precondText;
            end
            h = [h sprintf('# Vorlaufmessung: %s (voller Sweep, alle Frequenzen, Mittelung 2, 50 ms), Daten in *_Vorlauf_Gesamt\n', ...
                           preText)];
        end
        if onRail
            h = [h sprintf('# Einzelzelle mit Stackkonfiguration gemessen, an der Rail verbunden (CONNECT_Z = 1): Zelle %s\n', ...
                           s.stackCells)];
        end
        h = [h sprintf('# \n')];
        h = [h sprintf('# %-15s %-15s %-12s %-12s %-12s %-12s\n', 'Start_Index:', 'Stopp_Index:', 'Amplitude:', ...
                       'Signalform:', 'Mittelung:', 'Messdauer:')];
        h = [h sprintf('# %-15d %-15d %-12s %-12s %-12d %-12s\n', s.fStart, s.fStop, s.amplitude, s.waveform, ...
                       s.averages, s.measTime)];
        h = [h sprintf(['# Spalten: Nr = Messung der Reihe, V = 1: Vorlauf direkt davor, Zeit = Start der Messung, ' ...
                        't = Sekunden seit Start der Reihe\n'])];
        h = [h sprintf('\n')];
        cols = sprintf('%6s\t%s\t%-19s\t%10s\t%12s\t%12s\t%12s', 'Nr', 'V', 'Zeit', 't/s', 'freq/Hz', 'Re(Z)/Ohm', 'Im(Z)/Ohm');
        for kk = bmList
            cols = [cols sprintf('\t%8s\t%8s', sprintf('U%d/mV', kk), sprintf('T%d/degC', kk))]; %#ok<AGROW>
        end
        for kk = pmList
            cols = [cols sprintf('\t%8s', sprintf('TPM%d/degC', kk))]; %#ok<AGROW>
        end
        h = [h cols sprintf('\n')];
    end
end

function appendText(path, txt)
    fid = fopen(path, 'a');
    assert(fid > 0, 'Konnte Datei nicht öffnen: %s', path);
    cleanup = onCleanup(@() fclose(fid));
    fprintf(fid, '%s', txt);
    clear cleanup;
end
