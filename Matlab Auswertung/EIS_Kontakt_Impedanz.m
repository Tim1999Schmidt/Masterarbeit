function [zK, info] = EIS_Kontakt_Impedanz(dateien, f, modell, messung, zelle, quelle)
% EIS_Kontakt_Impedanz  Kontaktierung einer Zelle bei der Temperatur einer Messung
%
%   [zK, info] = EIS_Kontakt_Impedanz(dateien, f, modell, messung, zelle, quelle)
%     dateien  eine oder mehrere Kontaktierungsdateien DERSELBEN Zelle (Zeichenkette oder
%              Zellarray), z. B. bestimmt bei 5, 25 und 45 degC
%     f        Frequenzen [Hz], bei denen die Kontaktierung gebraucht wird
%     modell   'Messdaten' (gemessene Kontaktimpedanz, ueber log(f) interpoliert) oder ein
%              Ersatzschaltbild von EIS_Kontakt_Modell ('RL_Skin', 'RL_parallel_C', 'RLC_seriell')
%     messung  Messung, fuer die die Kontaktierung gebraucht wird (Struktur von
%              EIS_Datei_lesen, ihr Kopf liefert die Temperatur der Zelle)
%     zelle    Nummer der Zelle (BM), falls sie nicht aus den Kontaktierungsdateien hervorgeht
%     quelle   Temperatursensor: 'Auto' (PT1000 des PM, sonst Tab-Sensor des BM),
%              'PT1000' oder 'Tab'
%
%   Bei einer Datei wird sie unveraendert verwendet (keine Temperaturkorrektur). Bei mehreren
%   Dateien wird je Frequenz linear ueber der Temperatur interpoliert (ausserhalb des
%   Bereichs der Stuetzstellen linear extrapoliert, mit Warnung):
%       Z_K(f, T) = Z_K(f, T_a) + (T - T_a) / (T_b - T_a) * (Z_K(f, T_b) - Z_K(f, T_a))
%   Stuetzstellen und Messung muessen vom selben Sensor stammen: Der Tab-Sensor zeigt im
%   eingeschwungenen Zustand einen festen Versatz zum PT1000, der sich bei gleichem Sensor
%   heraushebt, bei gemischten Sensoren aber als Temperaturfehler eingeht.
%
%   Rueckgabe:
%     zK    Kontaktimpedanz bei f [Ohm] (NaN ausserhalb des Frequenzbereichs bei 'Messdaten')
%     info  Struktur: .text (Beschreibung fuer Dateikopf/Konsole), .bm, .sensor,
%           .tMessung, .tKontakt (Stuetzstellen), .dateien

    QUELLEN = {'Auto', 'PT1000', 'Tab'};
    SENSOR_FELD = struct('PT1000', 'pt1000', 'Tab', 'tab');
    EXTRAPOLATION_TOLERANZ = 1.0;                      % K ausserhalb der Stuetzstellen ohne Warnung

    dateien = cellstr(dateien);
    m = numel(dateien);
    if ~any(strcmpi(quelle, QUELLEN))
        error('EIS_Kontakt_Impedanz:quelle', 'Unbekannte Temperaturquelle %s (erlaubt: %s)', quelle, strjoin(QUELLEN, ', '));
    end
    f = f(:);

    % ---- jede Kontaktierungsdatei bei f ----
    zJe = zeros(numel(f), m);
    namen = cell(1, m);
    modellText = cell(1, m);
    for j = 1:m
        kd = EIS_Datei_lesen(dateien{j});
        namen{j} = kd.name;
        [fK, idx] = unique(kd.f);
        zKd = kd.re(idx) + 1i * kd.im(idx);
        if strcmp(modell, 'Messdaten')
            zJe(:, j) = interp1(log10(fK), real(zKd), log10(f), 'linear') + ...
                        1i * interp1(log10(fK), imag(zKd), log10(f), 'linear');   % ausserhalb: NaN
            modellText{j} = 'Messdaten';
        else
            km = EIS_Kontakt_Modell(fK, zKd, modell);
            zJe(:, j) = km.Z(f);
            if any(f < min(fK) | f > max(fK))
                warning('EIS_Kontakt_Impedanz:extrapolation', ...
                        '%s: Modell wird ausserhalb des Frequenzbereichs der Kontaktmessung verwendet', kd.name);
            end
            modellText{j} = sprintf('Modell %s: %s', modell, km.text);
        end
    end

    info = struct('text', '', 'bm', zelle, 'sensor', '', 'tMessung', NaN, 'tKontakt', [], 'dateien', {dateien});
    if m == 1
        zK = zJe(:, 1);
        info.text = sprintf('Zelle %d: %s, %s (ohne Temperaturkorrektur)', zelle, namen{1}, modellText{1});
        return;
    end

    % ---- Temperaturen der Stuetzstellen und der Messung ----
    kt = EIS_Kontakt_Temperatur(dateien{1});
    for j = 2:m
        kt(j) = EIS_Kontakt_Temperatur(dateien{j});
    end
    bm = [kt.bm];
    if any(isfinite(bm))
        if numel(unique(bm(isfinite(bm)))) > 1
            error('EIS_Kontakt_Impedanz:zelle', 'Die Kontaktierungsdateien gehoeren zu verschiedenen Zellen (BM %s)', ...
                  mat2str(unique(bm(isfinite(bm)))));
        end
        info.bm = bm(find(isfinite(bm), 1));
    end
    tm = EIS_Zell_Temperatur(info.bm, messung);

    if strcmpi(quelle, 'Auto')
        kandidaten = {'PT1000', 'Tab'};
    else
        kandidaten = QUELLEN(strcmpi(quelle, QUELLEN));
    end
    for s = kandidaten
        feld = SENSOR_FELD.(s{1});
        tK = [kt.(feld)];
        if all(isfinite(tK)) && isfinite(tm.(feld))
            info.sensor = s{1};
            info.tKontakt = tK;
            info.tMessung = tm.(feld);
            break;
        end
    end
    if isempty(info.sensor)
        error('EIS_Kontakt_Impedanz:temperatur', ...
              ['Zelle %d: Temperatur fehlt (Sensor %s) - Kontaktierung: PT1000 %s / Tab %s degC, Messung %s: ' ...
               'PT1000 %.2f / Tab %.2f degC. Kontaktierungsdateien mit EIS_Kontaktierung neu erzeugen ' ...
               'oder nur eine Kontaktierungsdatei verwenden.'], info.bm, quelle, mat2str([kt.pt1000], 4), ...
              mat2str([kt.tab], 4), messung.name, tm.pt1000, tm.tab);
    end
    [tSort, reihenfolge] = sort(info.tKontakt);
    if any(diff(tSort) == 0)
        error('EIS_Kontakt_Impedanz:doppelt', 'Zelle %d: mehrere Kontaktierungsdateien mit gleicher Temperatur (%s)', ...
              info.bm, mat2str(tSort, 4));
    end

    % ---- lineare Interpolation ueber T, je Frequenz ----
    zSort = zJe(:, reihenfolge).';                     % Zeilen: Temperaturen
    zK = (interp1(tSort, real(zSort), info.tMessung, 'linear', 'extrap') + ...
          1i * interp1(tSort, imag(zSort), info.tMessung, 'linear', 'extrap')).';
    if info.tMessung < tSort(1) - EXTRAPOLATION_TOLERANZ || info.tMessung > tSort(end) + EXTRAPOLATION_TOLERANZ
        warning('EIS_Kontakt_Impedanz:extrapolation', ...
                'Zelle %d: Temperatur %.2f degC (%s) liegt ausserhalb der Kontaktierungen (%.2f ... %.2f degC) - lineare Extrapolation', ...
                info.bm, info.tMessung, info.sensor, tSort(1), tSort(end));
    end
    stuetz = strjoin(arrayfun(@(j) sprintf('%s (%.2f degC)', namen{reihenfolge(j)}, tSort(j)), 1:m, ...
                              'UniformOutput', false), ', ');
    info.text = sprintf('Zelle %d: %s, interpoliert auf %.2f degC (%s) aus %s', info.bm, modellText{1}, ...
                        info.tMessung, info.sensor, stuetz);
    if ~strcmp(modell, 'Messdaten')
        info.text = sprintf('Zelle %d: Modell %s, interpoliert auf %.2f degC (%s) aus %s', info.bm, modell, ...
                            info.tMessung, info.sensor, stuetz);
    end
end
