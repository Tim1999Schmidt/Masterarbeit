function t = EIS_Titel(daten, standard)
% EIS_Titel  Ueberschrift aus den Kopfdaten der Messdateien: Zellnamen und Solltemperaturen
%
%   t = EIS_Titel(daten)              daten: Zellarray oder Struktur-Array von EIS_Datei_lesen
%   t = EIS_Titel(daten, 'Nyquist')   Text, wenn die Dateien keine Angaben enthalten
%
%   Je Zelle (in allen Dateien zusammen, doppelte nur einmal): "Zelle_A (25 °C)". Ohne
%   Solltemperatur (Regelung aus / unbekannt) nur der Name; Dateien ohne Zellangaben (z. B.
%   Potentiostat) liefern ihr "Messobjekt". Bei mehr als MAX_EINTRAEGE Eintraegen wird gekuerzt.

    if nargin < 2
        standard = '';
    end
    MAX_EINTRAEGE = 6;
    if isstruct(daten)
        daten = num2cell(daten);
    end
    eintraege = {};
    for k = 1:numel(daten)
        d = daten{k};
        if isfield(d, 'zellen') && ~isempty(d.zellen)
            for z = 1:numel(d.zellen)
                c = d.zellen(z);
                name = c.name;
                if isempty(name)
                    name = sprintf('Zelle %d', c.bm);
                end
                if ~isnan(c.tSoll)
                    name = sprintf('%s (%g °C)', name, c.tSoll);
                end
                eintraege{end + 1} = name; %#ok<AGROW>
            end
        elseif isfield(d, 'messobjekt') && ~isempty(d.messobjekt)
            eintraege{end + 1} = d.messobjekt; %#ok<AGROW>
        end
    end
    eintraege = unique(eintraege, 'stable');
    if isempty(eintraege)
        t = standard;
    elseif numel(eintraege) > MAX_EINTRAEGE
        t = [strjoin(eintraege(1:MAX_EINTRAEGE), ', ') sprintf(', ... (%d weitere)', numel(eintraege) - MAX_EINTRAEGE)];
    else
        t = strjoin(eintraege, ', ');
    end
end
