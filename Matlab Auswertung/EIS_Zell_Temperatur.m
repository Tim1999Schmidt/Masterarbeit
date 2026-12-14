function t = EIS_Zell_Temperatur(bm, varargin)
% EIS_Zell_Temperatur  Temperatur einer Zelle aus dem Kopf einer oder mehrerer Messdateien
%
%   t = EIS_Zell_Temperatur(bm, d1, d2, ...)
%     bm   Nummer der Zelle (BM-Nummer = PM-Nummer derselben Zelle)
%     d1.. Strukturen von EIS_Datei_lesen (z. B. Einzelzell- und Stackmessung)
%
%   Rueckgabe (Struktur):
%     t.pt1000  PT1000 des PM derselben Zelle [degC], Mittelwert ueber alle Dateien, die ihn
%               enthalten (NaN wenn in keiner Datei vorhanden)
%     t.tab     Tab-Sensor des BM [degC], ebenso gemittelt
%
%   Hintergrund: Die Kontaktierung ist temperaturabhaengig (Schweisskontakte, Force-Leitung).
%   Fuer die Interpolation zwischen Kontaktierungsdateien muessen Stuetzstellen und Messung
%   vom selben Sensor stammen (siehe EIS_Kontakt_Impedanz).

    werte = nan(numel(varargin), 2);                    % Spalten: PT1000, Tab
    for k = 1:numel(varargin)
        d = varargin{k};
        werte(k, 1) = lesen(d, 'tPt1000', bm);
        werte(k, 2) = lesen(d, 'tTab', bm);
    end
    t = struct('pt1000', mittel(werte(:, 1)), 'tab', mittel(werte(:, 2)));
end

function x = lesen(d, feld, bm)
    x = NaN;
    if isfinite(bm) && isfield(d, feld) && numel(d.(feld)) >= bm
        x = d.(feld)(bm);
    end
end

function m = mittel(v)
    v = v(isfinite(v));
    if isempty(v)
        m = NaN;
    else
        m = mean(v);
    end
end
