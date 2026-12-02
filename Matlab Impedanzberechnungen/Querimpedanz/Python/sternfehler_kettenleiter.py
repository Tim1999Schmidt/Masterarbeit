"""Error of the star model compared with the ladder network (rail cross impedance).

The ladder network with the true cell impedance gives the stack impedance Z_S. The star model
is then solved for Z_Z with the full path of every cell lumped into one branch. The difference
is the error of the star model. A second table shows how much the result depends on the
assumed split of Delta Z_K into screw blocks (Z_B) and rail (Z_Rail).

Ladder: Z_K,1 = Z_K,BM, Z_K,n = Z_K,BM + Z_B (n >= 2), Z_R,1 = Z_B + Z_Rail, Z_R,k = Z_Rail (k >= 2)
Star:   Z_K,n^Stern = Z_K,BM + 2 Z_B + (n - 1) Z_Rail (n >= 2), Z_Rail = Delta Z_K - 2 Z_B
Z_B = R_B,+ + R_B,- (both blocks of one BM - rail interface)
"""
import numpy as np
from scipy.optimize import fsolve

# ------------------------------------------------------------------ values at 100 Hz (measured / estimated)
Z_Z = 7.34e-3 - 0.39e-3j        # cell impedance YF285 [Ohm]
Z_K_BM = 12.34e-3 + 0.15e-3j    # contact on one BM [Ohm]
DZ_K = 258e-6 + 253e-6j         # Delta Z_K = Z_K,2 - Z_K,1 [Ohm]
Z_B = 24e-6                     # both blocks of one interface, estimate from DC [Ohm]
N_LIST = (2, 3, 4, 5, 8)
Z_B_SPLIT = (0.0, 24e-6, 48e-6) # assumed Z_B for the sensitivity table [Ohm]


def ladder(zz, n_cells, z_b):
    """stack impedance seen at cell 1 (recursion from the far end)"""
    z_rail = DZ_K - 2 * z_b
    z_k = [Z_K_BM] + [Z_K_BM + z_b] * (n_cells - 1)
    z_r = [z_b + z_rail] + [z_rail] * (n_cells - 2)
    b = zz + z_k[-1]
    for k in range(n_cells - 2, -1, -1):
        a = zz + z_k[k]
        x = z_r[k] + b
        b = a * x / (a + x)
    return b


def solve(func, z_s):
    g = lambda v: [(func(v[0] + 1j * v[1]) - z_s).real * 1e3, (func(v[0] + 1j * v[1]) - z_s).imag * 1e3]
    v = fsolve(g, [Z_Z.real, Z_Z.imag], xtol=1e-12)
    return v[0] + 1j * v[1]


def star(zz, n_cells, z_b):
    z_rail = DZ_K - 2 * z_b
    z_path = [Z_K_BM] + [Z_K_BM + 2 * z_b + (n - 1) * z_rail for n in range(2, n_cells + 1)]
    return 1 / sum(1 / (zz + z) for z in z_path)


print('Fehler des Sternmodells bei 100 Hz (Kettenleiter als Referenz)')
print('  N   Fehler Z_Z / uOhm        Fehler Re(Z_Z)')
for n in N_LIST:
    z_s = ladder(Z_Z, n, Z_B)
    err = solve(lambda zz: star(zz, n, Z_B), z_s) - Z_Z
    print(f'{n:3d}   {err.real * 1e6:7.0f} {err.imag * 1e6:+7.0f}j      {err.real / Z_Z.real * 100:+6.1f} %')

print(f'\nEinfluss der Aufteilung (wahr: Z_B = {Z_B * 1e6:.0f} uOhm), Kettenleiter mit angenommenem Z_B ausgewertet')
print('  N ' + ''.join(f'   Z_B = {zb * 1e6:4.0f} uOhm' for zb in Z_B_SPLIT))
for n in N_LIST[1:]:
    z_s = ladder(Z_Z, n, Z_B)
    row = [(solve(lambda zz: ladder(zz, n, zb), z_s) - Z_Z).real / Z_Z.real * 100 for zb in Z_B_SPLIT]
    print(f'{n:3d} ' + ''.join(f'   {r:+13.2f} %' for r in row))
