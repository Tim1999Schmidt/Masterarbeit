function fullFilePath = EIS_Textdatei_schreiben(m, jobInfo, targetLabel)
% EIS_Textdatei_schreiben  Schreibt das Ergebnis einer EIS-Messung als Textdatei
%
%   m           : Messung (Felder target, cells [BM U_mV T_degC], data [Index f_Hz Re_uOhm Im_uOhm],
%                 pm (letzte PM-Werte), start, onRail = Einzelzelle mit Zellen an der Rail gemessen)
%   jobInfo     : Einstellungen des Auftrags (folder, baseName, timestamp, comment, cellNames, settings,
%                 optional setpoints = Solltemperaturen aller Zellen, nur wenn die Temperaturbedingung
%                 der Automatik erfuellt ist -> T Soll der gemessenen Zellen im Dateinamen)
%   targetLabel : Bezeichnung des Messobjekts, z. B. 'Zelle 1 (Zelle_A)' oder 'Stack'
%
% Ordner : <Zielordner>/<Dateiname>_<Zeitstempel>/  (ein Ordner je Messauftrag)
% Datei  : <Dateiname>[_<T Soll>]_<Ziel>[_Rail].txt  und  ..._Komma.txt (Dezimalkomma)
%          <T Soll> nur mit setpoints: _25C (alle gemessenen Zellen gleich) bzw. _Z1-25C_Z2-35C
%          (Stack, verschiedene Sollwerte). Die Temperatur steht vor dem Ziel, damit Stackmessungen
%          immer auf _S.txt enden (EIS_Stackmessungen_suchen).
%          Beispiel: Rampe_M002_S04_Z1-35C_Z2-35_5C_S.txt, Rampe_M002_S04_35C_C1.txt
% Aufbau wie bei der Zellhalter-GUI: Kopfzeilen mit '#', dann Spalten
% freq/Hz, Re(Z)/Ohm, Im(Z)/Ohm.

    UOHM_PER_OHM = 1e6;
    CELL_COLUMN_BM = 1;  CELL_COLUMN_U = 2;  CELL_COLUMN_T = 3;
    DATA_COLUMN_F = 2;   DATA_COLUMN_RE = 3; DATA_COLUMN_IM = 4;
    RAIL_SUFFIX = '_Rail';                           % Einzelzelle mit Stackkonfiguration gemessen

    onRail = isfield(m, 'onRail') && m.onRail;

    folder = fullfile(jobInfo.folder, sprintf('%s_%s', jobInfo.baseName, jobInfo.timestamp));
    if ~exist(folder, 'dir')
        mkdir(folder);
    end
    measured = measuredCells(m.target, onRail, jobInfo.settings);
    spText = '';
    spSuffix = '';                                   % Solltemperatur(en) im Dateinamen, vor dem Ziel
    if isfield(jobInfo, 'setpoints') && ~isempty(jobInfo.setpoints) && ~isempty(measured) && ...
            all(measured <= numel(jobInfo.setpoints)) && ~any(isnan(jobInfo.setpoints(measured)))
        sp = jobInfo.setpoints(measured);
        spSuffix = setpointSuffix(measured, sp);
        spText = strjoin(arrayfun(@(k, t) sprintf('Zelle %d = %g °C', k, t), measured, sp, 'UniformOutput', false), ', ');
    end
    baseName = sprintf('%s%s_%s', jobInfo.baseName, spSuffix, m.target);
    if onRail
        baseName = [baseName RAIL_SUFFIX];
    end
    fullFilePath = fullfile(folder, [baseName '.txt']);

    fid = fopen(fullFilePath, 'w');
    assert(fid > 0, 'Konnte Datei nicht öffnen: %s', fullFilePath);
    cleanup = onCleanup(@() fclose(fid));

    s = jobInfo.settings;
    fprintf(fid, '# %s\n', baseName);
    fprintf(fid, '# \n');
    fprintf(fid, '# Kommentar: %s\n', jobInfo.comment);
    fprintf(fid, '# Messobjekt: %s\n', targetLabel);
    fprintf(fid, '# Start: %s\n', char(m.start, 'yyyy-MM-dd HH:mm:ss'));
    fprintf(fid, '# \n');
    for k = 1:size(m.cells, 1)
        bm = m.cells(k, CELL_COLUMN_BM);
        name = '';
        if bm <= numel(jobInfo.cellNames)
            name = char(jobInfo.cellNames(bm));
        end
        fprintf(fid, '# BM %d %-20s Zell-Spg: %5d mV   T_Tab: %6.2f °C\n', bm, name, ...
                m.cells(k, CELL_COLUMN_U), m.cells(k, CELL_COLUMN_T));
    end
    for k = 1:numel(m.pm)
        if ~isempty(m.pm(k).tAct)
            reg = '';
            if isfield(m.pm(k), 'running') && ~isempty(m.pm(k).running)
                reg = '   Regelung: aus';
                if m.pm(k).running
                    reg = '   Regelung: ein';
                end
            end
            fprintf(fid, '# PM %d   T_Soll: %6.2f °C   T_Ist: %6.2f °C   T_PT1000: %6.2f °C%s\n', ...
                    k, m.pm(k).tSet, m.pm(k).tAct, m.pm(k).tPt, reg);
        end
    end
    if ~isempty(spText)
        fprintf(fid, '# Temperaturbedingung erfuellt (Automatik), T Soll: %s\n', spText);
    end
    if strcmp(m.target, 'S') && isfield(s, 'stackCells')
        fprintf(fid, '# Stack: an der Rail verbunden (CONNECT_Z = 1): Zelle %s\n', s.stackCells);
    end
    if isfield(s, 'precond') && s.precond
        fprintf(fid, '# Vorlaufmessung direkt davor: voller Sweep (alle Frequenzen, Mittelung 2, 50 ms), Unterordner *_Vorlauf\n');
    end
    if onRail
        fprintf(fid, '# Einzelzelle mit Stackkonfiguration gemessen (nicht vom Stack getrennt)\n');
        fprintf(fid, '# an der Rail verbunden (CONNECT_Z = 1): Zelle %s\n', s.stackCells);
    end
    fprintf(fid, '# \n');
    fprintf(fid, '# %-15s %-15s %-12s %-12s %-12s %-12s\n', 'Start_Index:', 'Stopp_Index:', 'Amplitude:', ...
            'Signalform:', 'Mittelung:', 'Messdauer:');
    fprintf(fid, '# %-15d %-15d %-12s %-12s %-12d %-12s\n', s.fStart, s.fStop, s.amplitude, s.waveform, ...
            s.averages, s.measTime);
    fprintf(fid, '\n');
    fprintf(fid, '  %10s\t%12s\t%12s\n', 'freq/Hz', 'Re(Z)/Ohm', 'Im(Z)/Ohm');
    for k = 1:size(m.data, 1)
        fprintf(fid, '%12.2f\t%12.6f\t%12.6f\n', m.data(k, DATA_COLUMN_F), ...
                m.data(k, DATA_COLUMN_RE) / UOHM_PER_OHM, m.data(k, DATA_COLUMN_IM) / UOHM_PER_OHM);
    end
    clear cleanup;                                   % schliesst die Datei

    % Kopie mit Dezimalkomma (z. B. fuer Excel)
    txt = fileread(fullFilePath);
    fid = fopen(fullfile(folder, [baseName '_Komma.txt']), 'w');
    assert(fid > 0, 'Konnte Komma-Datei nicht schreiben');
    fwrite(fid, strrep(txt, '.', ','));
    fclose(fid);
end

% gemessene Zellen: Zelle k bei C<k>; Stack und Einzelzelle an der Rail: alle Zellen an der Rail
function cells = measuredCells(target, onRail, s)
    cells = [];
    if target(1) == 'C' && ~onRail
        cells = str2double(target(2:end));
    elseif isfield(s, 'stackCells') && ~isempty(s.stackCells)
        cells = str2double(strsplit(s.stackCells, ','));
        cells = cells(~isnan(cells));
    end
    cells = reshape(cells, 1, []);
end

% _25C (alle gleich, Dezimaltrennzeichen als _) bzw. _Z1-25C_Z2-35C
function s = setpointSuffix(cells, sp)
    num = @(t) strrep(sprintf('%g', t), '.', '_');
    if all(sp == sp(1))
        s = ['_' num(sp(1)) 'C'];
    else
        s = [sprintf('_Z%d-', cells(1)) num(sp(1)) 'C'];
        for i = 2:numel(cells)
            s = [s sprintf('_Z%d-', cells(i)) num(sp(i)) 'C']; %#ok<AGROW>
        end
    end
end
