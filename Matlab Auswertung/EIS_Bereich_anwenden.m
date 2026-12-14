function d = EIS_Bereich_anwenden(d, bereich)
% EIS_Bereich_anwenden  Behaelt von einer Messung (EIS_Datei_lesen) nur die Frequenzen im Bereich
%
%   d = EIS_Bereich_anwenden(d, [fMin fMax])   Grenzen in Hz, eingeschlossen (relative
%                                               Toleranz TOLERANZ gegen Rundung der Frequenzen)
    TOLERANZ = 1e-6;
    if isempty(bereich)
        return;
    end
    drin = d.f >= bereich(1) * (1 - TOLERANZ) & d.f <= bereich(2) * (1 + TOLERANZ);
    d.f = d.f(drin);  d.re = d.re(drin);  d.im = d.im(drin);
end
