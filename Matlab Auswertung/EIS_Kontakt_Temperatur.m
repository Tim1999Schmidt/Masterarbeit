function kt = EIS_Kontakt_Temperatur(datei)
% EIS_Kontakt_Temperatur  Temperatur der Zelle waehrend einer Kontaktierungsbestimmung
%
%   kt = EIS_Kontakt_Temperatur(datei)
%     datei  Kontaktierungsdatei (Ausgabe von EIS_Kontaktierung, ..._Kontaktierung.txt)
%
%   Rueckgabe (Struktur):
%     kt.bm       Nummer der Zelle (BM), NaN wenn unbekannt
%     kt.pt1000   PT1000 des PM derselben Zelle [degC], NaN wenn unbekannt
%     kt.tab      Tab-Sensor des BM [degC], NaN wenn unbekannt
%     kt.herkunft woher die Werte stammen (Text)
%
%   Neue Kontaktierungsdateien enthalten die Zeile "# Kontakt-Temperatur: ...". Fehlt sie
%   (Dateien von aelteren Versionen), werden die im Kopf genannten Quelldateien
%   ("# Stackmessung: <Name>", "# Einzelzellmessung: <Name>") gesucht: im Ordner der
%   Kontaktierungsdatei, im uebergeordneten Ordner und in dessen Unterordnern (ohne
%   *_Vorlauf). Die Temperatur ist der Mittelwert aus Einzel- und Stackmessung.

    VERWEIS_STACK  = 'Stackmessung';
    VERWEIS_EINZEL = 'Einzelzellmessung';

    kt = struct('bm', NaN, 'pt1000', NaN, 'tab', NaN, 'herkunft', 'unbekannt');
    kd = EIS_Datei_lesen(datei);
    if ~isempty(kd.kontaktTemp)
        kt.bm       = kd.kontaktTemp.bm;
        kt.pt1000   = kd.kontaktTemp.pt1000;
        kt.tab      = kd.kontaktTemp.tab;
        kt.herkunft = 'Dateikopf';
        return;
    end

    % ---- aeltere Datei: Quelldateien suchen ----
    ordner = fileparts(datei);
    quellen = {};
    namen = {};
    for b = {VERWEIS_EINZEL, VERWEIS_STACK}
        i = find(strcmp({kd.verweise.bezeichnung}, b{1}), 1);
        if isempty(i)
            continue;
        end
        q = suchen(kd.verweise(i).name, ordner);
        if ~isempty(q)
            quellen{end + 1} = EIS_Datei_lesen(q); %#ok<AGROW>
            namen{end + 1} = kd.verweise(i).name; %#ok<AGROW>
        end
    end
    if isempty(quellen)
        return;
    end
    for k = 1:numel(quellen)                            % Zelle: zuerst aus der Einzelzellmessung
        if ~isempty(quellen{k}.zellen)
            kt.bm = quellen{k}.zellen(1).bm;
            break;
        end
    end
    t = EIS_Zell_Temperatur(kt.bm, quellen{:});
    kt.pt1000 = t.pt1000;
    kt.tab = t.tab;
    kt.herkunft = ['Quelldateien: ' strjoin(namen, ', ')];
end

function pfad = suchen(name, ordner)
% Quelldatei im Ordner, im uebergeordneten Ordner oder in dessen Unterordnern
    VORLAUF = '_Vorlauf';
    pfad = '';
    datei = [name '.txt'];
    eltern = fileparts(ordner);
    kandidaten = {fullfile(ordner, datei), fullfile(eltern, datei)};
    unter = dir(eltern);
    unter = unter([unter.isdir] & ~ismember({unter.name}, {'.', '..'}));
    for k = 1:numel(unter)
        if isempty(strfind(unter(k).name, VORLAUF)) %#ok<STREMP>
            kandidaten{end + 1} = fullfile(eltern, unter(k).name, datei); %#ok<AGROW>
        end
    end
    for k = 1:numel(kandidaten)
        if exist(kandidaten{k}, 'file') == 2
            pfad = kandidaten{k};
            return;
        end
    end
end
