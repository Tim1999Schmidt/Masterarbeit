function [dateien, ordner] = EIS_Kontakt_Dateien_waehlen(zelle, anzahl, ordner)
% EIS_Kontakt_Dateien_waehlen  Dialog: eine oder mehrere Kontaktierungsdateien einer Zelle
%
%   [dateien, ordner] = EIS_Kontakt_Dateien_waehlen(zelle, anzahl, ordner)
%     zelle, anzahl  Nummer der Zelle und Anzahl der Zellen (nur fuer den Dialogtitel)
%     ordner         Startordner des Dialogs ('' = aktueller Ordner)
%     dateien        Zellarray der gewaehlten Dateien, {} bei Abbruch
%
%   Die Kontaktierungen bei verschiedenen Temperaturen liegen meist in verschiedenen Ordnern
%   (z. B. 5 degC\..., 25 degC\..., 45 degC\...). Ein Dateidialog kann nur in einem Ordner
%   mehrere Dateien waehlen, daher wird nach jeder Auswahl gefragt, ob weitere Dateien
%   (aus einem anderen Ordner) hinzukommen.

    FILTER = {'*.txt;*.csv;*.xlsx;*.xls', 'EIS-Messdaten (*.txt, *.csv, *.xlsx)'};
    OPT_WEITER = 'Weitere Datei(en) hinzufuegen';
    OPT_FERTIG = 'Fertig';
    if nargin < 3
        ordner = '';
    end
    dateien = {};
    while true
        titel = sprintf('Zelle %d von %d: Kontaktierungsdatei(en) (..._Kontaktierung.txt), bisher %d gewaehlt', ...
                        zelle, anzahl, numel(dateien));
        [nm, o] = uigetfile(FILTER, titel, ordner, 'MultiSelect', 'on');
        if isequal(nm, 0)
            if isempty(dateien)
                fprintf('Zelle %d: keine Kontaktierungsdatei gewaehlt - abgebrochen\n', zelle);
            end
            return;                                     % Abbruch: bisherige Auswahl bleibt
        end
        neu = fullfile(o, cellstr(nm));
        dateien = [dateien, neu(:).']; %#ok<AGROW>
        ordner = o;
        fprintf('Zelle %d: %s\n', zelle, strjoin(cellstr(nm), ', '));
        frage = sprintf(['Zelle %d: %d Kontaktierungsdatei(en) gewaehlt.\n\nWeitere Dateien derselben Zelle ' ...
                         '(andere Temperatur, anderer Ordner) hinzufuegen?'], zelle, numel(dateien));
        if ~strcmp(questdlg(frage, 'Kontaktierung', OPT_WEITER, OPT_FERTIG, OPT_FERTIG), OPT_WEITER)
            return;
        end
        ordner = fileparts(fileparts(o(1:end - 1)));    % naechster Dialog zwei Ebenen hoeher (z. B. Ordner mit 5/25/45 degC)
    end
end
