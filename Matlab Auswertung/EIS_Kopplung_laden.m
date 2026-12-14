function [zs, text] = EIS_Kopplung_laden(datei, f)
% EIS_Kopplung_laden  Kopplungsimpedanz Z_s (Ausgabe von EIS_Kopplung) bei den Frequenzen f
%
%   [zs, text] = EIS_Kopplung_laden(datei, f)
%     zs    Z_s bei f [Ohm], ueber log(f) interpoliert (NaN ausserhalb des Frequenzbereichs)
%     text  Beschreibung fuer Dateikopf/Konsole
%   Ohne Datei (datei leer) ist zs = 0, d. h. keine Kopplung.

    f = f(:);
    if isempty(datei)
        zs = zeros(size(f));
        text = 'Kopplung: keine (Z_s = 0)';
        return;
    end
    d = EIS_Datei_lesen(datei);
    [fs, idx] = unique(d.f);
    z = d.re(idx) + 1i * d.im(idx);
    zs = interp1(log10(fs), real(z), log10(f), 'linear') + ...
         1i * interp1(log10(fs), imag(z), log10(f), 'linear');
    text = sprintf('Kopplung: %s (Z_s, gemeinsamer Anteil aller Zweige)', d.name);
end
