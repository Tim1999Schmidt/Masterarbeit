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
            stackDatei = fullfile(o{1}, stacks(s).name);
            d = EIS_Datei_lesen(stackDatei);
            zellen = d.stackZellen;
            if isempty(zellen)                          % aeltere Dateien: vorhandene Einzelmessungen
                c = dir(fullfile(o{1}, [praefix 'C*.txt']));
                tok = regexp({c.name}, ['^' regexptranslate('escape', praefix) 'C(\d+)\.txt$'], 'tokens', 'once');
                zellen = sort(cellfun(@(t) str2double(t{1}), tok(~cellfun(@isempty, tok))));
            end
            if numel(zellen) < minZellen
                continue;
            end
            einzel = arrayfun(@(z) fullfile(o{1}, sprintf('%sC%d.txt', praefix, z)), zellen, 'UniformOutput', false);
            einzel(~cellfun(@(e) exist(e, 'file') == 2, einzel)) = {''};
            messungen(end + 1) = struct('stack', stackDatei, 'einzel', {einzel}, 'zellen', zellen); %#ok<AGROW>
        end
    end
end
