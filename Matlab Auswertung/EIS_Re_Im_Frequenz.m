function fig = EIS_Re_Im_Frequenz(varargin)
% EIS_Re_Im_Frequenz  Realteil und Imaginaerteil mehrerer EIS-Messungen ueber der Frequenz
%
%   EIS_Re_Im_Frequenz
%       Dateiauswahl (mehrere Dateien, auch aus verschiedenen Ordnern, siehe EIS_Dateien_waehlen)
%   EIS_Re_Im_Frequenz(datei1, datei2, ...)   oder   EIS_Re_Im_Frequenz({datei1, datei2, ...})
%   EIS_Re_Im_Frequenz(..., 'Legende', {'Messung A', 'Messung B'})
%       eigene Legendentexte (Standard: Dateinamen)
%   EIS_Re_Im_Frequenz(..., 'Bereich', [fMin fMax])
%       nur diese Frequenzen [Hz]; ohne Angabe fragt ein Dialog (Vorgabe: Bereich des TLE9010)
%   fig = EIS_Re_Im_Frequenz(...)
%       gibt die Figure zurueck (z. B. fuer exportgraphics)
%
%   Darstellung: oben Re(Z), unten -Im(Z) (Vorzeichen wie im Nyquist-Diagramm: kapazitiv
%   positiv) in mOhm ueber f mit logarithmischer Frequenzachse; beide Achsen sind in f
%   gekoppelt (Zoom/Verschieben gemeinsam). Ueberschrift: Zellnamen und Solltemperaturen
%   aus den Kopfzeilen der Dateien (EIS_Titel). Dateiformate: siehe EIS_Datei_lesen.

    MILLI_PER_UNIT = 1e3;
    MARKER_SIZE    = 4;

    [dateien, legende, bereich] = argumenteLesen(varargin);
    fig = [];
    if isempty(dateien)
        return;
    end
    if isempty(bereich)
        [bereich, ok] = EIS_Bereich_waehlen();
        if ~ok
            return;
        end
    end
    daten = cellfun(@(f) EIS_Bereich_anwenden(EIS_Datei_lesen(f), bereich), dateien, 'UniformOutput', false);

    fig = figure('Color', 'w', 'Name', 'Re/Im ueber f', 'NumberTitle', 'off');
    axRe = subplot(2, 1, 1, 'Parent', fig);
    axIm = subplot(2, 1, 2, 'Parent', fig);
    for a = [axRe, axIm]
        hold(a, 'on'); grid(a, 'on'); box(a, 'on');
        set(a, 'XScale', 'log');
    end
    for k = 1:numel(daten)
        d = daten{k};
        if isempty(d.f)
            warning('EIS_Re_Im_Frequenz:leer', '%s: keine Messpunkte im gewaehlten Frequenzbereich', d.name);
            continue;
        end
        if ~isempty(legende)
            name = legende{k};
        else
            name = d.name;
        end
        h = plot(axRe, d.f, d.re * MILLI_PER_UNIT, '-o', 'MarkerSize', MARKER_SIZE, 'DisplayName', name);
        plot(axIm, d.f, -d.im * MILLI_PER_UNIT, '-o', 'MarkerSize', MARKER_SIZE, 'Color', h.Color, 'DisplayName', name);
    end
    linkaxes([axRe, axIm], 'x');
    ylabel(axRe, 'Re(Z) [m\Omega]');
    ylabel(axIm, '-Im(Z) [m\Omega]');
    xlabel(axIm, 'f [Hz]');
    title(axRe, EIS_Titel(daten, 'Re(Z) und -Im(Z) ueber der Frequenz'), 'Interpreter', 'none');
    legend(axRe, 'show', 'Location', 'best', 'Interpreter', 'none');
end

function [dateien, legende, bereich] = argumenteLesen(args)
    legende = {};
    bereich = [];
    dateien = {};
    k = 1;
    while k <= numel(args)
        a = args{k};
        if (ischar(a) || isstring(a)) && any(strcmpi(a, {'Legende', 'Bereich'})) && k < numel(args)
            if strcmpi(a, 'Legende')
                legende = cellstr(args{k + 1});
            else
                bereich = args{k + 1};
            end
            k = k + 2;
            continue;
        end
        if iscell(a) || isstring(a)
            dateien = [dateien, cellstr(a)]; %#ok<AGROW>
        else
            dateien{end + 1} = a; %#ok<AGROW>
        end
        k = k + 1;
    end
    if isempty(dateien)
        dateien = EIS_Dateien_waehlen('EIS-Messungen auswaehlen');
        if isempty(dateien)
            return;                                     % abgebrochen
        end
    end
    if ~isempty(legende) && numel(legende) ~= numel(dateien)
        error('EIS_Re_Im_Frequenz:legende', 'Anzahl der Legendentexte (%d) passt nicht zur Anzahl der Dateien (%d)', ...
              numel(legende), numel(dateien));
    end
end
