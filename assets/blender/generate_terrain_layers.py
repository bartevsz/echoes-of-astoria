"""Tekstury PBR 1024x1024 dla czterech warstw terenu wyspy (trawa, ściółka leśna, skała klifowa, piasek).
Wykorzystuje generatory szumu z generate_ultra_pbr_textures.py. Bezszwowe (okresowe)."""

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_ultra_pbr_textures as g  # noqa: E402


def main() -> None:
    RES = g.RES
    u = np.linspace(0.0, 1.0, RES, endpoint=False, dtype=np.float32)
    uu, vv = np.meshgrid(u, u)

    # 1. Trawa i łąka
    macro = g.fbm_periodic(RES, 4, 6, 2101)
    blades = g.fbm_periodic(RES, 96, 3, 2113)
    clumps = g.fbm_periodic(RES, 18, 4, 2129)
    dry = np.clip((g.fbm_periodic(RES, 6, 4, 2141) - 0.5) * 2.4, 0.0, 1.0)
    h_grass = 0.4 + clumps * 0.35 + blades * 0.25
    grass = np.stack([
        0.17 + dry * 0.12 + (clumps - 0.5) * 0.08 + (blades - 0.5) * 0.06,
        0.26 + dry * 0.06 + (clumps - 0.5) * 0.12 + (blades - 0.5) * 0.08 + macro * 0.03,
        0.08 + dry * 0.02 + (clumps - 0.5) * 0.03,
    ], axis=-1)
    g.save_pbr_maps("terrain_grass", np.clip(grass, 0, 1), h_grass, 0.84 - blades * 0.12, 0.0, 2.2)

    # 2. Ściółka leśna (liście, igliwie, mech)
    w1 = (g.fbm_periodic(RES, 5, 4, 2203) - 0.5) * 0.04
    w2 = (g.fbm_periodic(RES, 5, 4, 2213) - 0.5) * 0.04
    _, edge, cid = g.voronoi_periodic(RES, 40, 40, 2221, jitter=0.95, warp_u=w1, warp_v=w2)
    litter = g.fbm_periodic(RES, 14, 5, 2237)
    moss = np.clip((g.fbm_periodic(RES, 8, 4, 2243) - 0.52) * 3.0, 0.0, 1.0)
    h_forest = 0.35 + np.clip(edge * 2.4, 0, 1) * 0.3 + litter * 0.3
    forest = np.stack([
        0.14 + (cid - 0.5) * 0.07 + litter * 0.05 - moss * 0.05,
        0.10 + (cid - 0.5) * 0.04 + litter * 0.04 + moss * 0.10,
        0.05 + (cid - 0.5) * 0.02 - moss * 0.01,
    ], axis=-1)
    g.save_pbr_maps("terrain_forest_floor", np.clip(forest, 0, 1), h_forest, 0.90 - moss * 0.1, 0.0, 3.0)

    # 3. Skała klifowa (warstwy, spękania)
    warp = g.fbm_periodic(RES, 3, 5, 2301)
    strata = 0.5 + 0.5 * np.sin((vv * 22.0 + warp * 4.5) * 2.0 * np.pi)
    cracks = g.fbm_periodic(RES, 10, 6, 2311, ridged=True)
    grain = g.fbm_periodic(RES, 80, 3, 2323)
    crack_dark = np.clip((0.35 - cracks) * 3.0, 0.0, 1.0)
    h_rock = 0.45 + strata * 0.18 + cracks * 0.40 + (grain - 0.5) * 0.10 - crack_dark * 0.20
    tone = 0.34 + (strata - 0.5) * 0.06 + (grain - 0.5) * 0.08 - crack_dark * 0.14
    rock = np.stack([tone * 1.04, tone * 0.99, tone * 0.93], axis=-1)
    g.save_pbr_maps("terrain_cliff_rock", np.clip(rock, 0, 1), h_rock, 0.78 + crack_dark * 0.15 - (grain - 0.5) * 0.1, 0.0, 4.0)

    # 4. Piasek (rzeźba wiatrowa)
    ripples = 0.5 + 0.5 * np.sin((uu * 38.0 + g.fbm_periodic(RES, 4, 4, 2401) * 3.0) * 2.0 * np.pi)
    sgrain = g.fbm_periodic(RES, 128, 2, 2411)
    h_sand = 0.5 + ripples * 0.12 + (sgrain - 0.5) * 0.10
    tone_s = 0.58 + (ripples - 0.5) * 0.05 + (sgrain - 0.5) * 0.07
    sand = np.stack([tone_s * 1.05, tone_s * 0.93, tone_s * 0.70], axis=-1)
    g.save_pbr_maps("terrain_sand", np.clip(sand, 0, 1), h_sand, 0.92 - (sgrain - 0.5) * 0.1, 0.0, 1.6)
    print("TEKSTURY WARSTW TERENU GOTOWE")


if __name__ == "__main__":
    main()
