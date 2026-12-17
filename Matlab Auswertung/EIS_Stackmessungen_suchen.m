function messungen = EIS_Stackmessungen_suchen(ordner, minZellen)
% EIS_Stackmessungen_suchen  Stackmessungen eines Messordners (z. B. Messung_Automatik_...)
%
%   messungen = EIS_Stackmessungen_suchen(ordner)
%   messungen = EIS_Stackmessungen_suchen(ordner, minZellen)
%
%   Sucht im Ordner und in seinen direkten Unterordnern (ohne *_Vorlauf) nach
%   Stackmessungen *_S.txt (nicht *_Komma, nicht abgeleitete Dateien wie *_ohneKontakt).
%   Die verbundenen Zellen stammen aus der Kopfzeile "# Stack: an der Rail verbunden ...";
%   fehlt sie (aeltere Dateien), aus den vorhandenen Einzelzellmessungen *_C<k>.txt.
%   Solltemperaturen im Dateinamen stehen vor dem Ziel (EIS_Textdatei_schreiben) und duerfen
%   sich zwischen Stack und Einzelzellen unterscheiden, z. B.
%     Rampe_M002_S04_Z1-35C_Z2-35_5C_S.txt  ->  Rampe_M002_S04_35C_C1.txt, Rampe_M002_S04_35_5C_C2.txt
%   (Einzelzellmessung ohne Temperatur im Namen wird ebenfalls gefunden).
%   Messungen mit weniger als minZellen verbundenen Zellen werden uebersprungen
%   (Standard: 1, also alle).
%
%   Rueckgabe: Struktur-Array mit
%     .stack   Pfad der Stackmessung
%     .einzel  Pfade der Einzelzellmessungen *_C<k>.txt je verbundener Zelle
%              ('' wenn die Datei fehlt)
%     .zellen  Nummern der verbundenen Zellen (BM)

    VORLAUF = '_Vorlauf';
    STACK_ENDE = 'S.txt';
    % Solltemperatur(en) im Dateinamen: _25C, _-5C, _35_5C bzw. _Z1-25C_Z2-35_5C
    SOLL_MUSTER = '(?:_-?\d+(?:_\d+)?C|(?:_Z\d+--?\d+(?:_\d+)?C)+)';
    if nargin < 2
        minZellen = 1;
    end
    messungen = struct('stack', {}, 'einzel', {}, 'zellen', {});
    liste = dir(ordner);
    ordnerListe = {ordner};
    for k = 1:numel(liste)
        if liste(k).isdir && ~any(strcmp(liste(k).name, {'.', '..'})) && isempty(strfind(liste(k).name, VORLAUF)) %#ok<STREMP>
            ordnerListe{end + 1} = fullfile(ordner, liste(k).name); %#ok<AGROW>
        end
    end
    for o = ordnerListe
        stacks = dir(fullfile(o{1}, ['*_' STACK_ENDE]));
        for s = 1:numel(stacks)
            praefix = stacks(s).name(1:end - numel(STACK_ENDE));      % '..._'
            % Dateiname ohne Solltemperatur (ohne abschliessendes '_'): gemeinsamer Teil aller Ziele
            auftrag = regexprep(praefix(1:end - 1), [SOLL_MUSTER '$'], '');
            c = dir(fullfile(o{1}, [auftrag '*_C*.txt']));
            tok = regexp({c.name}, ['^' regexptranslate('escape', auftrag) SOLL_MUSTER '?_C(\d+)\.txt$'], 'tokens', 'once');
            treffer = ~cellfun(@isempty, tok);
            cNr = cellfun(@(x) str2double(x{1}), tok(treffer));
            cName = {c(treffer).name};
            stackDatei = fullfile(o{1}, stacks(s).name);
            d = EIS_Datei_lesen(stackDatei);
            zellen = d.stackZellen;
            if isempty(zellen)                          % aeltere Dateien: vorhandene Einzelmessungen
                zellen = unique(cNr);
            end
            if numel(zellen) < minZellen
                continue;
            end
            einzel = repmat({''}, 1, numel(zellen));
            for z = 1:numel(zellen)
                idx = find(cNr == zellen(z));
                if numel(idx) > 1
                    warning('EIS_Stackmessungen_suchen:mehrdeutig', ...
                            'Mehrere Einzelmessungen fuer Zelle %d zu %s, verwendet: %s', ...
                            zellen(z), stacks(s).name, cName{idx(1)});
                end
                if ~isempty(idx)
                    einzel{z} = fullfile(o{1}, cName{idx(1)});
                end
            end
            messungen(end + 1) = struct('stack', stackDatei, 'einzel', {einzel}, 'zellen', zellen); %#ok<AGROW>
        end
    end
end
