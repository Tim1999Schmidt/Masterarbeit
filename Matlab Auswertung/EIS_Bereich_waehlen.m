function [bereich, ok] = EIS_Bereich_waehlen(bereich)
% EIS_Bereich_waehlen  Dialog: Frequenzbereich fuer ein Diagramm
%
%   [bereich, ok] = EIS_Bereich_waehlen              Vorgabe: Bereich des TLE9010
%   [bereich, ok] = EIS_Bereich_waehlen([fMin fMax]) eigene Vorgabe
%
%   bereich = [fMin fMax] in Hz; ein leeres Feld im Dialog = keine Grenze (0 bzw. Inf).
%   ok = false bei Abbruch.

    TLE_F_MIN_HZ = 1.08;        % tiefste Frequenz des EIS-Chips (Index 51 = 1,09 Hz)
    TLE_F_MAX_HZ = 7812.5;      % hoechste Frequenz des EIS-Chips (Index 0)
    if nargin < 1 || isempty(bereich)
        bereich = [TLE_F_MIN_HZ TLE_F_MAX_HZ];
    end
    ok = false;
    antwort = inputdlg({'f min [Hz] (leer = keine Grenze)', 'f max [Hz] (leer = keine Grenze)'}, ...
                       'Frequenzbereich', [1 45], {num2str(bereich(1)), num2str(bereich(2))});
    if isempty(antwort)
        return;                                         % abgebrochen
    end
    w = str2double(strrep(antwort, ',', '.'));
    if isnan(w(1)), w(1) = 0;   end
    if isnan(w(2)), w(2) = Inf; end
    if w(1) > w(2)
        w = w([2 1]);
    end
    bereich = w(:).';
    ok = true;
end
