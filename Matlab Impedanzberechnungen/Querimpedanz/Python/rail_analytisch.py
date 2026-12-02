"""Analytical rail cross impedance (one rail section, plus and minus rail).

DC resistance, self inductance of a flat bar, mutual inductance of two parallel bars,
loop inductance, skin-effect check (plate approximation) and the frequency above which
the inductive part dominates. Results are printed; nothing is fitted here.
"""
import numpy as np

# ------------------------------------------------------------------ parameters
RHO_CU = 1.75e-8        # resistivity of copper [Ohm m]
MU0 = 4e-7 * np.pi      # magnetic constant [H/m]
L_BAR = 0.250           # length of one rail section [m]
W_BAR = 0.010           # width [m]
T_BAR = 0.005           # thickness [m]
D_RAILS = 0.140         # distance plus rail - minus rail [m]
F_TABLE = [10, 100, 500, 1000, 7812.5]   # frequencies for the skin-effect table [Hz]

# ------------------------------------------------------------------ resistance
r_dc = RHO_CU * L_BAR / (W_BAR * T_BAR)                      # one bar
print(f'R_DC je Rail          = {r_dc * 1e6:7.1f} uOhm')
print(f'2 R_DC (Plus + Minus) = {2 * r_dc * 1e6:7.1f} uOhm')

# ------------------------------------------------------------------ self inductance of a flat bar (l >> w + t)
l_s = MU0 * L_BAR / (2 * np.pi) * (np.log(2 * L_BAR / (W_BAR + T_BAR)) + 0.5 + 0.2235 * (W_BAR + T_BAR) / L_BAR)
print(f'L_s                   = {l_s * 1e9:7.1f} nH')

# ------------------------------------------------------------------ mutual inductance of two parallel bars at distance d
m = MU0 * L_BAR / (2 * np.pi) * (np.arcsinh(L_BAR / D_RAILS) - np.sqrt(1 + (D_RAILS / L_BAR) ** 2)
                                 + D_RAILS / L_BAR)
l_loop = 2 * (l_s - m)                                       # opposite currents in plus and minus rail
print(f'M                     = {m * 1e9:7.1f} nH')
print(f'L_Rail = 2 (L_s - M)  = {l_loop * 1e9:7.1f} nH')

# ------------------------------------------------------------------ frequency where omega L = 2 R_DC
f_x = 2 * r_dc / (2 * np.pi * l_loop)
print(f'omega L = 2 R_DC bei  = {f_x:7.1f} Hz')

# ------------------------------------------------------------------ skin effect (plate of thickness t)
f_g = 4 * RHO_CU / (np.pi * MU0 * T_BAR ** 2)                # skin depth = t/2
print(f'Grenzfrequenz f_g     = {f_g:7.1f} Hz (delta = t/2)')
print('\n     f/Hz   delta/mm      x   R_AC/R_DC')
for f in F_TABLE:
    delta = np.sqrt(RHO_CU / (np.pi * f * MU0))
    x = T_BAR / delta
    ratio = x / 2 * (np.sinh(x) + np.sin(x)) / (np.cosh(x) - np.cos(x))
    print(f'{f:9.1f}   {delta * 1e3:8.2f}   {x:5.2f}   {ratio:8.3f}')
