function erg = EIS_Querimpedanz(kontakt1Datei, kontakt2Datei, varargin)
% EIS_Querimpedanz  Rail-Querimpedanz aus zwei Kontaktierungsmessungen und Leiterformeln
%
%   Grundlage: Kontaktierung von Zelle 1 (Stack-EIS auf BM1, Zelle an BM1) und von
%   Zelle 2 (Zelle an BM2), jeweils mit EIS_Kontaktierung bestimmt. Fuer N = 2 gilt
%   das Sternmodell exakt, die Differenz enthaelt die 4 Anschraubbloecke und einen
%   Rail-Abschnitt (Plus- + Minus-Rail):
%       dZ_K(f) = Z_K,2(f) - Z_K,1(f) = 4 R_B + Z_Rail(f)
%   (Annahme: Kontaktierung auf BM1 und BM2 gleich, Z_K,1,BM = Z_K,2,BM)
%
%   erg = EIS_Querimpedanz
%       Dateiauswahl: zuerst Kontaktierung Zelle 1 (BM1), dann Zelle 2 (BM2)
%   erg = EIS_Querimpedanz(kontakt1Datei, kontakt2Datei)
%   erg = EIS_Querimpedanz(..., Name, Wert)
%       'Fitbereich'  [fMin fMax] in Hz fuer die Anpassung (Standard [10 500])
%       'Laenge'      Laenge eines Rail-Abschnitts [m]       (Standard 0.250)
%       'Breite'      Breite der Schiene [m]                 (Standard 0.010)
%       'Dicke'       Dicke der Schiene [m]                  (Standard 0.005)
%       'Abstand'     Abstand Plus-/Minus-Rail [m]           (Standard 0.140)
%       'Rho'         spez. Widerstand [Ohm m]               (Standard 1.75e-8, Kupfer)
%       'DcGrenze'    Frequenzen bis hierhin [Hz] gelten als Gleichstromwert fuer die
%                     Schaetzung von R_B (Standard 5)
%
%   Berechnung:
%     - Messung:  dZ_K, Re(dZ_K) und wirksame Induktivitaet Im(dZ_K)/omega
%     - Fit im Fitbereich:  R + jwL  und  RL_Skin  R0 + jwL0 + (R1 || jwL1)
%                           (RL_Skin ueber EIS_Kontakt_Modell)
%     - Leiterformeln:  R_DC = rho l/(w t),  Eigeninduktivitaet L_s (Flachleiter),
%                       Gegeninduktivitaet M im Abstand d,  L_Rail = 2 (L_s - M),
%                       Skineffekt R_AC/R_DC (Naeherung Platte der Dicke t)
%                       Z_Rail,ber(f) = 2 R_AC(f) + jw L_Rail
%     - Schaetzung Anschraubblock:  R_B = (mittleres Re(dZ_K) bis DcGrenze - 2 R_DC) / 4
%       (nur eine Schaetzung: haengt von rho, der wirksamen Laenge und der Rauschgrenze ab)
%
%   Rueckgabe (Struktur):
%     erg.f, erg.dZ          Frequenzen [Hz], gemessene Differenz [Ohm]
%     erg.fitRL              Struktur mit R, L, zFit, fehlerRms (Fit R + jwL)
%     erg.fitSkin            Ergebnis von EIS_Kontakt_Modell (RL_Skin) im Fitbereich
%     erg.leiter             Leiterformeln: Rdc, Ls, M, Lrail, fg, Z (Funktion von f)
%     erg.RB                 geschaetzter Widerstand eines Anschraubblocks [Ohm]
%
%   Benoetigt EIS_Datei_lesen und EIS_Kontakt_Modell (gleicher Ordner).

    MIKRO  = 1e6;
    NANO   = 1e9;
    MARKER = 4;
    MU0    = 4e-7 * pi;                     % magnetische Feldkonstante [H/m]
    ANZAHL_BLOECKE = 4;                     % je Rail-Abschnitt: BM1 +/- und BM2 +/-
    ANZAHL_RAILS   = 2;                     % Plus- und Minus-Rail je Abschnitt
    PLATTE_KONST   = 0.2235;                % Flachleiter-Naeherung fuer L_s
    N_KURVE        = 300;                   % Stuetzstellen der Modellkurven

    % ---- Argumente ----
    p = inputParser;
    addParameter(p, 'Fitbereich', [10 500], @(v) isnumeric(v) && numel(v) == 2 && v(1) < v(2));
    addParameter(p, 'Laenge',  0.250,   @(v) isnumeric(v) && v > 0);
    addParameter(p, 'Breite',  0.010,   @(v) isnumeric(v) && v > 0);
    addParameter(p, 'Dicke',   0.005,   @(v) isnumeric(v) && v > 0);
    addParameter(p, 'Abstand', 0.140,   @(v) isnumeric(v) && v > 0);
    addParameter(p, 'Rho',     1.75e-8, @(v) isnumeric(v) && v > 0);
    addParameter(p, 'DcGrenze', 5,      @(v) isnumeric(v) && v > 0);
    if nargin < 2
        [kontakt1Datei, kontakt2Datei] = dateienWaehlen();
        if isempty(kontakt1Datei)
            erg = [];
            return;
        end
    end
    parse(p, varargin{:});
    fitBereich = p.Results.Fitbereich;
    l   = p.Results.Laenge;
    b   = p.Results.Breite;
    t   = p.Results.Dicke;
    d   = p.Results.Abstand;
    rho = p.Results.Rho;
    fDc = p.Results.DcGrenze;

    % ---- Messdaten, Differenz ----
    k1 = EIS_Datei_lesen(kontakt1Datei);
    k2 = EIS_Datei_lesen(kontakt2Datei);
    [f1, idx] = unique(k1.f);
    z1 = k1.re(idx) + 1i * k1.im(idx);
    imBereich = k2.f >= min(f1) & k2.f <= max(f1);
    if ~any(imBereich)
        error('EIS_Querimpedanz:bereich', 'Die Frequenzbereiche der beiden Dateien ueberlappen nicht');
    end
    [f, idx] = sort(k2.f(imBereich));
    z2 = k2.re(imBereich) + 1i * k2.im(imBereich);
    z2 = z2(idx);
    z1i = interp1(log10(f1), real(z1), log10(f), 'linear') + ...
          1i * interp1(log10(f1), imag(z1), log10(f), 'linear');
    dZ = z2 - z1i;                                      % 4 R_B + Z_Rail
    w  = 2 * pi * f;

    imFit = f >= fitBereich(1) & f <= fitBereich(2);
    if nnz(imFit) < 4
        error('EIS_Querimpedanz:fit', 'Zu wenige Frequenzen im Fitbereich %g ... %g Hz', fitBereich);
    end
    fF = f(imFit);  wF = w(imFit);  zF = dZ(imFit);

    % ---- Fit R + jwL (lineare Ausgleichsrechnung, Re und Im getrennt) ----
    fitRL.R = mean(real(zF));
    fitRL.L = sum(wF .* imag(zF)) / sum(wF .^ 2);
    fitRL.Z = @(ff) fitRL.R + 1i * 2 * pi * ff(:) * fitRL.L;
    fitRL.zFit = fitRL.Z(fF);
    fitRL.fehlerRms = sqrt(mean(abs(fitRL.zFit - zF) .^ 2));

    % ---- Fit RL_Skin ----
    fitSkin = EIS_Kontakt_Modell(fF, zF, 'RL_Skin');
    q = fitSkin.werte;                                  % R0, L0, R1, L1
    fEcke = q(3) / (2 * pi * q(4));
    kQuadrat = q(4) / (q(2) + q(4));                    % Kopplungsfaktor k^2 = L1/(L0+L1)

    % ---- Leiterformeln ----
    Rdc   = rho * l / (b * t);
    Ls    = MU0 * l / (2 * pi) * (log(2 * l / (b + t)) + 0.5 + PLATTE_KONST * (b + t) / l);
    M     = MU0 * l / (2 * pi) * (asinh(l / d) - sqrt(1 + (d / l) ^ 2) + d / l);
    Lrail = ANZAHL_RAILS * (Ls - M);
    fg    = 4 * rho / (pi * MU0 * t ^ 2);               % Eindringtiefe = t/2
    rAcRdc = @(ff) skinFaktor(ff, rho, MU0, t);
    leiter = struct('Rdc', Rdc, 'Ls', Ls, 'M', M, 'Lrail', Lrail, 'fg', fg, ...
                    'Z', @(ff) ANZAHL_RAILS * Rdc * rAcRdc(ff(:)) + 1i * 2 * pi * ff(:) * Lrail);

    imDc = f <= fDc;
    if ~any(imDc)
        imDc = (f == min(f));                           % keine Frequenz bis DcGrenze: tiefste nehmen
    end
    reDc = mean(real(dZ(imDc)));
    RB = (reDc - ANZAHL_RAILS * Rdc) / ANZAHL_BLOECKE;

    erg = struct('f', f, 'dZ', dZ, 'fitRL', fitRL, 'fitSkin', fitSkin, 'leiter', leiter, 'RB', RB);

    % ---- Ausgabe ----
    fprintf('\nRail-Querimpedanz: %s  minus  %s\n', k2.name, k1.name);
    fprintf('Fitbereich %.3g ... %.3g Hz (%d Frequenzen)\n', fitBereich, nnz(imFit));
    fprintf('  R + jwL:   R = %.1f uOhm, L = %.1f nH, RMS = %.1f uOhm\n', ...
            fitRL.R * MIKRO, fitRL.L * NANO, fitRL.fehlerRms * MIKRO);
    fprintf('  RL_Skin:   R0 = %.1f uOhm, L0 = %.1f nH, R1 = %.1f uOhm, L1 = %.1f nH, RMS = %.1f uOhm\n', ...
            q(1) * MIKRO, q(2) * NANO, q(3) * MIKRO, q(4) * NANO, fitSkin.fehlerRms * MIKRO);
    fprintf('             Eckfrequenz %.0f Hz, k^2 = L1/(L0+L1) = %.3f\n', fEcke, kQuadrat);
    if ~isempty(fitSkin.hinweis)
        fprintf('             Hinweis: %s\n', fitSkin.hinweis);
    end
    fprintf('  Leiterformeln:  R_DC = %.1f uOhm je Rail, L_s = %.1f nH, M = %.1f nH, L_Rail = %.1f nH, f_g = %.0f Hz\n', ...
            Rdc * MIKRO, Ls * NANO, M * NANO, Lrail * NANO, fg);
    fprintf('  Re(dZ_K) bis %.3g Hz (%d Werte) = %.1f uOhm  ->  R_B = %.1f uOhm je Block (Schaetzung)\n', ...
            max(f(imDc)), nnz(imDc), reDc * MIKRO, RB * MIKRO);

    % ---- Diagramme ----
    fK = logspace(log10(min(f)), log10(max(f)), N_KURVE).';
    wK = 2 * pi * fK;
    zRL = fitRL.Z(fK);
    zSk = fitSkin.Z(fK);
    zLt = leiter.Z(fK);
    wirkL = @(z, ww) imag(z) ./ ww;                     % wirksame Induktivitaet

    fig = figure('Color', 'w', 'Name', 'Rail-Querimpedanz', 'NumberTitle', 'off');
    legende = {'Messung \DeltaZ_K', 'Fit R + j\omegaL', 'Fit R_0 + j\omegaL_0 + (R_1 || j\omegaL_1)', ...
               'Leiterformeln (nur Rail)'};

    axR = subplot(2, 1, 1, 'Parent', fig);
    semilogx(axR, f, real(dZ) * MIKRO, 'o', 'MarkerSize', MARKER, 'Color', 'k');
    hold(axR, 'on');
    semilogx(axR, fK, real(zRL) * MIKRO, '--', 'LineWidth', 1.2);
    semilogx(axR, fK, real(zSk) * MIKRO, '-',  'LineWidth', 1.2);
    semilogx(axR, fK, real(zLt) * MIKRO, ':',  'LineWidth', 1.2);
    xline(axR, fitBereich(1), '-', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    xline(axR, fitBereich(2), '-', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    grid(axR, 'on');
    ylabel(axR, 'Re(\DeltaZ_K) [\mu\Omega]');
    title(axR, sprintf('Rail-Querimpedanz (Fitbereich %g ... %g Hz)', fitBereich));
    legend(axR, legende, 'Location', 'northwest');

    axL = subplot(2, 1, 2, 'Parent', fig);
    semilogx(axL, f, wirkL(dZ, w) * NANO, 'o', 'MarkerSize', MARKER, 'Color', 'k');
    hold(axL, 'on');
    semilogx(axL, fK, wirkL(zRL, wK) * NANO, '--', 'LineWidth', 1.2);
    semilogx(axL, fK, wirkL(zSk, wK) * NANO, '-',  'LineWidth', 1.2);
    semilogx(axL, fK, wirkL(zLt, wK) * NANO, ':',  'LineWidth', 1.2);
    xline(axL, fitBereich(1), '-', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    xline(axL, fitBereich(2), '-', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    grid(axL, 'on');
    xlabel(axL, 'f [Hz]');
    ylabel(axL, 'Im(\DeltaZ_K)/\omega [nH]');
    linkaxes([axR axL], 'x');
end

function r = skinFaktor(f, rho, mu0, t)
% Widerstandserhoehung R_AC/R_DC einer Platte der Dicke t (beidseitige Stromverdraengung)
    delta = sqrt(rho ./ (pi * f * mu0));                % Eindringtiefe
    x = t ./ delta;
    r = x / 2 .* (sinh(x) + sin(x)) ./ (cosh(x) - cos(x));
end

function [k1, k2] = dateienWaehlen()
    FILTER = {'*.txt;*.csv;*.xlsx;*.xls', 'Kontaktierung (*.txt, *.csv, *.xlsx)'};
    k1 = '';
    k2 = '';
    [n, o] = uigetfile(FILTER, '1/2: Kontaktierung Zelle 1 (BM1) auswaehlen');
    if isequal(n, 0)
        return;
    end
    k1 = fullfile(o, n);
    [n, o] = uigetfile(FILTER, '2/2: Kontaktierung Zelle 2 (BM2) auswaehlen', o);
    if isequal(n, 0)
        k1 = '';
        return;
    end
    k2 = fullfile(o, n);
end
