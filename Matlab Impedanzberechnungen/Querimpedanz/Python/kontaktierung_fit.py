"""Fit of the measured contact impedances with and without parallel R||L elements.

Z_K,BM = contact on one BM (file of BM1), Delta Z_K = Z_K,2 - Z_K,1 = 4 R_B + Z_Rail.
Model: Z = R0 + j w L0 + sum_i (R_i || j w L_i), i = 0 ... N_BRANCH.
Fits are least squares on real and imaginary part, done once on 10-500 Hz and once on the
full measured range. Prints parameters, RMS error, corner frequency and coupling factor and
saves the comparison plot of Delta Z_K.
"""
import os
import re
import numpy as np
import matplotlib.pyplot as plt
from scipy.optimize import least_squares

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'Daten')
FILE_BM1 = '22_5C-Charakterisierung-Y285-BM1_S_Kontaktierung.txt'
FILE_BM2 = '22_5C-Charakterisierung-Y286-BM2-Stack_S_Kontaktierung.txt'
F_FIT_MIN, F_FIT_MAX = 10.0, 500.0        # evaluated frequency range [Hz]
F_L_PLOT_MIN = 20.0                       # Im/omega is too noisy below this frequency [Hz]
UOHM, NH = 1e-6, 1e-9                     # parameter scaling (fit in uOhm / nH)


def load(name):
    """columns: f [Hz], Re(Z) [Ohm], Im(Z) [Ohm]; comment lines start with #"""
    rows = []
    with open(os.path.join(DATA, name), encoding='utf-8') as fh:
        for line in fh:
            parts = line.split()
            if len(parts) == 3 and re.match(r'^[\d.]+$', parts[0]):
                rows.append([float(p) for p in parts])
    d = np.array(rows)
    return d[:, 0], d[:, 1] + 1j * d[:, 2]


def model(p, n_branch, w):
    z = p[0] * UOHM + 1j * w * p[1] * NH
    for i in range(n_branch):
        r, l = p[2 + 2 * i] * UOHM, p[3 + 2 * i] * NH
        z = z + r * 1j * w * l / (r + 1j * w * l)
    return z


def fit(f, z, n_branch, mask, x0):
    w = 2 * np.pi * f
    res = lambda p: np.concatenate([(model(p, n_branch, w) - z)[mask].real,
                                    (model(p, n_branch, w) - z)[mask].imag]) / UOHM
    r = least_squares(res, x0[:2 + 2 * n_branch], bounds=(0, np.inf))
    err = model(r.x, n_branch, w) - z
    rms_fit = np.sqrt(np.mean(np.abs(err[mask]) ** 2)) / UOHM
    rms_all = np.sqrt(np.mean(np.abs(err) ** 2)) / UOHM
    return r.x, rms_fit, rms_all


f, z_bm1 = load(FILE_BM1)
f2, z_bm2 = load(FILE_BM2)
assert np.allclose(f, f2), 'frequency points of the two files differ'
cases = {'Z_K,BM': (z_bm1, [12300, 200, 30, 40, 3000, 50]),
         'Delta Z_K': (z_bm2 - z_bm1, [240, 350, 290, 70, 9000, 90])}
ranges = {'10-500 Hz': (f >= F_FIT_MIN) & (f <= F_FIT_MAX), 'gesamt': np.ones_like(f, bool)}

results = {}
for name, (z, x0) in cases.items():
    print(f'\n===== {name}')
    for rng, mask in ranges.items():
        for nb in (0, 1, 2):
            p, rms_fit, rms_all = fit(f, z, nb, mask, x0)
            results[(name, rng, nb)] = p
            txt = f'R0 = {p[0]:9.1f} uOhm, L0 = {p[1]:6.1f} nH'
            for i in range(nb):
                r1, l1 = p[2 + 2 * i], p[3 + 2 * i]
                txt += f', R{i + 1} = {r1:8.1f} uOhm, L{i + 1} = {l1:6.1f} nH (f_c = {r1 * UOHM / (2 * np.pi * l1 * NH):7.0f} Hz)'
            if nb == 1:
                txt += f', k^2 = {p[3] / (p[1] + p[3]):.3f}'
            print(f'  Fit {rng:9s} {nb} Zweig(e): RMS Fitbereich {rms_fit:6.1f} uOhm, gesamt {rms_all:6.1f} uOhm')
            print(f'      {txt}')

# ------------------------------------------------------------------ plot Delta Z_K, fit 10-500 Hz
z = cases['Delta Z_K'][0]
w = 2 * np.pi * f
mask = ranges['10-500 Hz']
mask_l = mask & (f >= F_L_PLOT_MIN)
ff = np.logspace(np.log10(F_FIT_MIN), np.log10(F_FIT_MAX), 200)
ww = 2 * np.pi * ff
fig, ax = plt.subplots(2, 1, figsize=(5, 5), sharex=True)
ax[0].plot(f[mask], z[mask].real / UOHM, 'o', color='k', ms=4, label='Messung')
ax[1].plot(f[mask_l], z[mask_l].imag / w[mask_l] / NH, 'o', color='k', ms=4)
for nb, style, col, lab in ((0, '--', '#C00000', 'R + jwL'), (1, '-', '#0050A0', 'mit Parallelglied')):
    zm = model(results[('Delta Z_K', '10-500 Hz', nb)], nb, ww)
    ax[0].plot(ff, zm.real / UOHM, style, color=col, label=lab)
    ax[1].plot(ff, zm.imag / ww / NH, style, color=col)
ax[0].set_ylabel('Re(dZ_K) / uOhm')
ax[1].set_ylabel('Im(dZ_K)/omega / nH')
ax[1].set_xlabel('f / Hz')
ax[1].set_xscale('log')
ax[0].legend()
for a in ax:
    a.grid(alpha=0.3)
fig.tight_layout()
fig.savefig(os.path.join(HERE, 'fit_dZK.png'), dpi=200)
print('\nPlot gespeichert: fit_dZK.png')
