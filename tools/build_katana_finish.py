"""Cook a two-sided, rigid overlay for the standard katana. No weapon mesh replacement."""
import argparse
from copy import deepcopy
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

from build_mantis_hybrid_assets import (GlbWriter, cname, read_json, respath, run,
                                        set_material_value, write_json)


# Cross-section measurements in millimetres on the P1 / 04 reference.
# Longitudinal station, lower and upper bounds, crown, half thickness.
PROFILE = np.array([
    (58,-19.4,18.9,4.84,4.87), (193,-17.7,19.3,5.71,4.87),
    (323,-13.1,21.5,8.87,4.87), (456,-6.2,25.7,14.14,4.87),
    (580,3.3,32.2,22.27,4.87), (719,16.5,42.2,34.1,4.87),
    (806,26.2,50.4,43.21,4.87), (823,28.1,52.3,45.05,4.87),
    (844,30.7,54.7,50.99,3.43), (855,34.7,55.6,54.05,2),
    (863,40.8,56.2,54.96,1.31), (870,48.1,56.7,55.75,.71),
    (875,53.3,57,56.32,.28), (877,55.4,56.8,56.55,.11)
]) / 1000.

HEAT_NAMES = [f"pco_heat_default_{v}" for v in (6, 9, 13, 16, 19, 23, 26, 30)]
# Native Cyberpunk 2077 transparent blackbody decal shader (base\fx\_shaders\mesh_decal__blackbody.mt, enableMask=0).
# Verified live in REDengine via OpenXR Simulator: zero white-edge artifact, zero grey shell, continuous dark-cherry -> crimson -> orange -> gold -> white-hot tip.
HEAT_TEMPS = (12.0, 16.0, 21.0, 26.0, 32.0, 38.0, 44.0, 50.0)
HEAT_EVS = (1.6, 1.9, 2.2, 2.5, 2.8, 3.0, 3.2, 3.4)
BLOOD_NAMES = ("pco_blood_light", "pco_blood_medium", "pco_blood_on")
BLOOD_ALPHAS = (0.86, 0.94, 1.00)


def _smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / np.maximum(1e-6, edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _fbm(h, w, seed, octaves=((16, 4, 0.50), (36, 9, 0.30), (80, 20, 0.20))):
    rng = np.random.default_rng(seed)
    acc = np.zeros((h, w), dtype=np.float32)
    total = 0.0
    for gw, gh, weight in octaves:
        grid = rng.random((gh, gw), dtype=np.float32)
        im = Image.fromarray(np.uint8(grid * 255)).resize((w, h), Image.Resampling.BICUBIC)
        acc += (np.asarray(im, dtype=np.float32) / 255.0) * weight
        total += weight
    return acc / max(total, 1e-6)


def _blackbody_rgb(temp):
    """Map normalized forged-steel heat temperature [0..1] to HDR-calibrated sRGB [0..1] (30:1 dynamic range under ACES)."""
    t = np.clip(temp, 0.0, 1.0)
    # Deep dark cherry -> rich glowing crimson -> blazing forge orange -> molten gold -> incandescent tip only at t >= 0.94.
    stops = np.array([0.00, 0.14, 0.34, 0.56, 0.74, 0.88, 0.96, 1.00], dtype=np.float32)
    r_vals = np.array([0.00, 0.28, 0.58, 0.82, 0.96, 1.00, 1.00, 1.00], dtype=np.float32)
    g_vals = np.array([0.00, 0.00, 0.01, 0.09, 0.30, 0.58, 0.80, 0.92], dtype=np.float32)
    b_vals = np.array([0.00, 0.00, 0.00, 0.00, 0.01, 0.07, 0.26, 0.52], dtype=np.float32)
    r = np.interp(t, stops, r_vals)
    g = np.interp(t, stops, g_vals)
    b = np.interp(t, stops, b_vals)
    return np.stack([r, g, b], axis=-1)


def make_heat_textures(stage_dir):
    """Generate 8 progressive MaskTexture + HeatDistribution grayscale RGBA PNGs (512x128) for mesh_decal__blackbody.mt."""
    w, h = 512, 128
    # u=0 near hilt, u=1 at tip. v=0 at sharp cutting edge, v=1 at spine.
    u = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    v = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    noise = _fbm(h, w, seed=1503, octaves=((12, 3, 0.55), (28, 7, 0.30), (64, 16, 0.15)))
    grain = (noise - 0.5) * 0.08

    paths = []
    # Stage 1 (soft dark-cherry tip ember) -> Stage 8 (long dark-cherry -> crimson -> blazing orange -> gold -> white-hot tip).
    starts = (0.64, 0.54, 0.44, 0.35, 0.27, 0.20, 0.14, 0.08)
    peaks = (0.58, 0.65, 0.72, 0.78, 0.84, 0.90, 0.95, 1.00)
    spine_reach = (0.48, 0.55, 0.62, 0.70, 0.77, 0.84, 0.90, 0.96)

    for idx in range(8):
        start_u = starts[idx]
        peak_t = peaks[idx]
        # True thermal conduction curve (along^1.68) gives a wide glowing dark-cherry/crimson band feeding into
        # blazing orange and molten gold, reserving incandescent white-gold strictly for the razor tip.
        edge_bias = (1.0 - v) ** 1.40 * 0.12
        eff_u = u + edge_bias + grain * (0.35 + 0.65 * _smoothstep(start_u - 0.04, 0.95, u))
        along = np.clip((eff_u - start_u) / max(1e-4, 1.00 - start_u), 0.0, 1.0)

        # Cross-blade gradient: hottest along razor cutting edge (v=0), cooling through crimson/cherry toward spine (v=1).
        tip_wrap = _smoothstep(0.84, 0.99, u)
        across_cool = 1.0 - _smoothstep(0.14, spine_reach[idx], v) * (0.58 - 0.26 * tip_wrap)
        base_guard = _smoothstep(0.025, max(0.08, start_u + 0.05), u)

        local_temp = np.clip((along ** 1.68) * across_cool * peak_t * base_guard, 0.0, 1.0)

        # Smooth mask reaches full presence inside the dark-cherry zone so the red tail glows clearly,
        # while feathering gently to 0.0 into bare cold steel (zero hard cutoff, zero dark shell).
        mask = _smoothstep(0.015, 0.24, local_temp) ** 1.15
        spine_feather = 1.0 - _smoothstep(0.76, 0.995, v) * (0.78 - 0.42 * tip_wrap)
        mask = np.clip(mask * spine_feather * base_guard, 0.0, 1.0)

        m_u8 = np.uint8(np.clip(mask * 255.0 + 0.5, 0, 255))
        d_u8 = np.uint8(np.clip(local_temp * 255.0 + 0.5, 0, 255))
        assert m_u8[:, 0].max() == 0 and d_u8[:, 0].max() == 0

        mask_rgba = np.stack([m_u8, m_u8, m_u8, m_u8], axis=-1)
        dist_rgba = np.stack([d_u8, d_u8, d_u8, np.full_like(d_u8, 255)], axis=-1)
        out_mask = stage_dir / f"heat_mask_{idx + 1}.png"
        out_dist = stage_dir / f"heat_dist_{idx + 1}.png"
        Image.fromarray(mask_rgba, "RGBA").save(out_mask)
        Image.fromarray(dist_rgba, "RGBA").save(out_dist)
        paths.extend((out_mask, out_dist))
    return paths


def make_blood_textures(stage_dir):
    """Generate 3 non-repeating, cinema-grade wet arterial blood RGBA PNGs (1024x256) spanning the full blade."""
    w, h = 1024, 256
    u = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    v = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]

    # Multi-scale domain-warped fluid turbulence (smooth broad wipes + wispy dry-brush edge detail).
    warp_u = (_fbm(h, w, seed=4101, octaves=((8, 3, 0.65), (20, 6, 0.35))) - 0.5) * 0.12
    warp_v = (_fbm(h, w, seed=4102, octaves=((10, 3, 0.60), (24, 7, 0.40))) - 0.5) * 0.28
    n_coarse = _fbm(h, w, seed=4201, octaves=((10, 3, 0.58), (24, 7, 0.28), (56, 14, 0.14)))
    n_med = _fbm(h, w, seed=4202, octaves=((28, 8, 0.50), (64, 18, 0.32), (128, 36, 0.18)))
    n_fine = _fbm(h, w, seed=4203, octaves=((96, 28, 0.55), (210, 60, 0.45)))

    # 1. Broad diagonal katana-wipe streaks (smears sweeping across the blade flat from edge v=0 toward spine v=1).
    # In real 22:1 blade proportions, a ~20 deg wipe across 34mm width shifts ~90mm (~0.11 in u) along the blade.
    wipe_base = _fbm(h, w, seed=4311, octaves=((18, 2, 0.50), (42, 3, 0.32), (96, 5, 0.18)))
    wipe_fine = _fbm(h, w, seed=4312, octaves=((52, 2, 0.55), (128, 4, 0.45)))
    wipe_slanted = np.zeros_like(wipe_base)
    wipe_brush = np.zeros_like(wipe_fine)
    for row in range(h):
        # Diagonal swipe angle matching natural katana draw/cut flow across the steel flat.
        shift = int(round((row / float(h)) * 125.0 + (warp_u[row, w // 2] * 28.0)))
        wipe_slanted[row] = np.roll(wipe_base[row], -shift)
        wipe_brush[row] = np.roll(wipe_fine[row], -int(shift * 1.15))
    slash_smears = _smoothstep(0.28, 0.68, wipe_slanted * 0.72 + wipe_brush * 0.28)
    # Long fine fluid streaks dragged inside & beyond the main smear (wet brush strokes on steel).
    fine_drag = _smoothstep(0.46, 0.78, wipe_brush * 0.75 + n_med * 0.25)

    # 2. Few subtle curved wet streaks / drips running down off the heavy edge coating (no clutter).
    def make_wipes(seed, count, u_min, u_max, v_reach, width_u):
        rng = np.random.default_rng(seed)
        out = np.zeros((h, w), dtype=np.float32)
        for _ in range(count):
            su = float(rng.uniform(u_min, u_max))
            reach = float(rng.uniform(0.32, v_reach))
            # Sweep diagonally back toward hilt as the blade slices through flesh.
            slant = float(rng.uniform(-0.14, -0.04))
            wu = float(rng.uniform(width_u * 0.6, width_u * 1.4))
            # Parameterize distance along diagonal wipe band.
            v_norm = v / max(reach, 1e-4)
            center_u = su + slant * v + (n_coarse - 0.5) * 0.035 * v_norm
            du = (u - center_u) / np.maximum(1e-4, wu * (1.15 - 0.45 * np.clip(v_norm, 0.0, 1.0)))
            band = np.clip(1.0 - du * du, 0.0, 1.0)
            fade_v = 1.0 - _smoothstep(0.60, 1.05, v_norm + (n_med - 0.5) * 0.35)
            # Carve internal wet-brush striations so it looks like wiped liquid, not a solid painted stripe.
            out = np.maximum(out, band * fade_v * (0.68 + 0.45 * wipe_brush))
        return out

    # 3. Delicate realistic arterial micro-spatter (tiny pinpoint droplets + rare small beads, ZERO polka-dot measles!).
    def make_fine_spatter(seed, count, u_min, u_max, v_max):
        rng = np.random.default_rng(seed)
        canvas = np.zeros((h, w), dtype=np.float32)
        for _ in range(count):
            pu = float(rng.uniform(u_min, u_max))
            pv = float((rng.random() ** 1.30) * v_max)
            # Tiny 0.5 - 1.9 mm realistic blood specks (never giant polka-dots!).
            mm = float(rng.uniform(0.55, 1.75)) * (1.0 if rng.random() > 0.12 else 1.55)
            rx = mm / 820.0
            ry = (mm / 34.0) * float(rng.uniform(0.80, 1.25))
            x0, x1 = max(0, int((pu - rx * 2.2) * w)), min(w, int((pu + rx * 2.2) * w) + 1)
            y0, y1 = max(0, int((pv - ry * 2.2) * h)), min(h, int((pv + ry * 2.2) * h) + 1)
            if x1 <= x0 or y1 <= y0:
                continue
            dx = (u[0, x0:x1][None, :] - pu) / max(rx, 1e-5)
            dy = (v[y0:y1, 0][:, None] - pv) / max(ry, 1e-5)
            wob = 0.78 + 0.44 * n_fine[y0:y1, x0:x1]
            blob = np.clip(1.0 - (dx * dx + dy * dy) / wob, 0.0, 1.0)
            canvas[y0:y1, x0:x1] = np.maximum(canvas[y0:y1, x0:x1], blob ** 0.55)
        return canvas

    wipes_1 = make_wipes(5201, 5, 0.42, 0.96, 0.72, 0.036)
    wipes_2 = np.maximum(wipes_1, make_wipes(5202, 9, 0.22, 0.97, 0.94, 0.048))
    wipes_3 = np.maximum(wipes_2, make_wipes(5203, 14, 0.08, 0.98, 1.04, 0.062))

    spr_1 = make_fine_spatter(6201, 28, 0.30, 0.98, 0.80)
    spr_2 = np.maximum(spr_1, make_fine_spatter(6202, 55, 0.14, 0.98, 0.92))
    spr_3 = np.maximum(spr_2, make_fine_spatter(6203, 85, 0.05, 0.99, 0.96))

    configs = (
        # Stage 1 (first slash): vivid fresh crimson along outer half + sweeping diagonal blood wipes across the flat + fine spray.
        dict(u0=0.40, edge_depth=0.38, tip_soak=0.58, streak_reach=0.78, streak_wt=0.68, wipes=wipes_1, spr=spr_1, thresh=0.34, fill=0.92),
        # Stage 2 (battle-blooded): heavy crimson soaking outer 75% with broad sweeping smears reaching near spine + crisp streaks.
        dict(u0=0.18, edge_depth=0.62, tip_soak=0.86, streak_reach=0.95, streak_wt=0.84, wipes=wipes_2, spr=spr_2, thresh=0.28, fill=0.97),
        # Stage 3 (drenched): drenched tip & outer blade edge-to-spine, dramatic sweeping blood slick down to guard with gleaming steel gaps.
        dict(u0=0.05, edge_depth=0.84, tip_soak=1.00, streak_reach=1.05, streak_wt=0.94, wipes=wipes_3, spr=spr_3, thresh=0.22, fill=1.00),
    )

    u_guard = _smoothstep(0.015, 0.055, u)
    v_guard = 1.0 - _smoothstep(0.965, 0.998, v) * 0.22

    paths = []
    for idx, cfg in enumerate(configs):
        along = _smoothstep(cfg["u0"], 0.82, u + (n_coarse - 0.5) * 0.20)
        # Tip-soak boost: the outer cutting belly & tip (u > 0.60) always plunge deepest into targets.
        tip_zone = _smoothstep(0.55 - 0.12 * idx, 0.94, u + (n_coarse - 0.5) * 0.16)
        reach = np.maximum(
            cfg["edge_depth"] * (0.55 + 0.70 * n_coarse) * (0.30 + 0.70 * along),
            cfg["tip_soak"] * tip_zone * (0.78 + 0.35 * n_med),
        )
        edge_coat = (1.0 - _smoothstep(0.04, np.clip(reach, 0.12, 1.05), v + warp_v * 0.42)) * (0.42 + 0.58 * along)
        # Broad diagonal swipe smears sweeping smoothly across the flat of the blade.
        streak_env = (1.0 - _smoothstep(0.08, cfg["streak_reach"], v + (n_coarse - 0.5) * 0.22)) * along
        smear_field = slash_smears * streak_env * cfg["streak_wt"]
        drag_field = fine_drag * streak_env * (0.48 + 0.14 * idx)
        # Fresh vivid wet coating along the razor cutting edge itself.
        razor_rim = (1.0 - _smoothstep(0.02, 0.16 + 0.06 * idx, v + (n_med - 0.5) * 0.10)) * _smoothstep(cfg["u0"] * 0.65, 0.72, u) * 0.96

        density = np.maximum.reduce([
            edge_coat,
            smear_field,
            drag_field,
            razor_rim,
            cfg["wipes"] * (0.88 + 0.20 * n_fine),
            cfg["spr"] * (0.90 + 0.16 * n_fine),
        ]) * u_guard * v_guard

        # Crisp glossy liquid meniscus edge + wispy semi-transparent smear trails (real blood on polished steel!).
        thick_alpha = _smoothstep(cfg["thresh"], cfg["thresh"] + 0.12, density)
        sheen_alpha = _smoothstep(cfg["thresh"] - 0.12, cfg["thresh"] + 0.06, density) * 0.48
        alpha = np.maximum(thick_alpha, sheen_alpha)
        alpha_img = Image.fromarray(np.uint8(np.clip(alpha * 255.0, 0, 255))).filter(ImageFilter.GaussianBlur(radius=0.50))
        alpha = (np.asarray(alpha_img, dtype=np.float32) / 255.0)
        alpha = np.clip(_smoothstep(0.04, 0.58, alpha) * cfg["fill"], 0.0, 1.0)

        # Calibrated PBR arterial blood matching Cyberpunk 2077 vanilla albedo (R=42..132, G>B so warm realistic blood, never neon pink/magenta).
        thickness = np.clip((density - cfg["thresh"]) / max(1e-4, 0.78 - cfg["thresh"]), 0.0, 1.0)
        thickness = np.clip(thickness * 0.76 + 0.28 * n_fine, 0.0, 1.0)
        r = (132.0 * (1.0 - thickness) + 42.0 * thickness) / 255.0
        g = (15.0 * (1.0 - thickness) + 4.0 * thickness) / 255.0
        b = (11.0 * (1.0 - thickness) + 3.0 * thickness) / 255.0
        # Subtle warm dark-red meniscus where thin blood film catches light on steel.
        rim_bright = _smoothstep(0.15, 0.48, alpha) * (1.0 - _smoothstep(0.60, 0.94, alpha)) * 0.04
        r = np.clip(r + rim_bright, 0.0, 1.0)

        rgba = np.zeros((h, w, 4), dtype=np.uint8)
        rgba[:, :, 0] = np.uint8(np.clip(r * 255.0 + 0.5, 0, 255))
        rgba[:, :, 1] = np.uint8(np.clip(g * 255.0 + 0.5, 0, 255))
        rgba[:, :, 2] = np.uint8(np.clip(b * 255.0 + 0.5, 0, 255))
        rgba[:, :, 3] = np.uint8(np.clip(alpha * 255.0 + 0.5, 0, 255))
        assert rgba[:, 0, 3].max() == 0
        out = stage_dir / f"blood_{idx + 1}.png"
        Image.fromarray(rgba, "RGBA").save(out)
        paths.append(out)
    return paths


def _run_import_batch(cli, count, *args):
    import re, subprocess
    cmd = [str(cli), *map(str, args)]
    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    ok_msg = f"Imported {count}/{count} file(s)" in res.stdout
    has_err = re.search(r"\[[^\]]*:\s*Error\s*\]", res.stdout)
    if (res.returncode and not ok_msg) or has_err:
        raise RuntimeError(f"WolvenKit batch import failed: {cmd}\n{res.stdout[-3000:]}\n{res.stderr[-3000:]}")
    return res.stdout


def import_all_srgb_bc7(cli, png_paths, stage_dir, dest_dir):
    """Batch-import RGBA PNGs into native BC7 sRGB XBMs (isGamma=1, TCM_QualityColor) in 4 fast CLI calls."""
    tex_in = stage_dir / "tex_png"
    tex_raw = stage_dir / "tex_raw"
    tex_json = stage_dir / "tex_json"
    for d in (tex_in, tex_raw, tex_json):
        d.mkdir(parents=True, exist_ok=True)
    for p in png_paths:
        (tex_in / p.name).write_bytes(p.read_bytes())
    _run_import_batch(cli, len(png_paths), "import", tex_in, "-o", tex_raw)
    run(cli, "convert", "serialize", tex_raw, "-o", tex_json)
    for p in png_paths:
        jpath = tex_json / f"{p.stem}.xbm.json"
        doc = read_json(jpath)
        setup = doc["Data"]["RootChunk"]["setup"]
        setup["isGamma"] = 1
        setup["compression"] = "TCM_QualityColor"
        setup["allowTextureDowngrade"] = 0
        write_json(jpath, doc)
    run(cli, "convert", "deserialize", tex_json, "-o", dest_dir)
    _run_import_batch(cli, len(png_paths), "import", tex_in, "-o", dest_dir, "-k")
    return [dest_dir / f"{p.stem}.xbm" for p in png_paths]


def make_blood_material(template, tex_depot, alpha):
    inst = deepcopy(template)
    inst["baseMaterial"] = {"DepotPath": respath(r"base\materials\mesh_decal.mt"), "Flags": "Default"}
    inst["enableMask"] = 1
    set_material_value(inst, "DiffuseTexture", "rRef:ITexture", {"DepotPath": respath(tex_depot), "Flags": "Default"})
    set_material_value(inst, "DiffuseColor", "Color", {"$type": "Color", "Alpha": 255, "Blue": 255, "Green": 255, "Red": 255})
    set_material_value(inst, "DiffuseAlpha", "Float", float(alpha))
    set_material_value(inst, "NormalTexture", "rRef:ITexture", {"DepotPath": respath(r"engine\textures\editor\normal.xbm"), "Flags": "Default"})
    set_material_value(inst, "NormalAlpha", "Float", 0.0)
    set_material_value(inst, "RoughnessTexture", "rRef:ITexture", {"DepotPath": respath(r"engine\textures\editor\white.xbm"), "Flags": "Default"})
    set_material_value(inst, "RoughnessScale", "Float", 0.24)
    set_material_value(inst, "RoughnessBias", "Float", 0.0)
    set_material_value(inst, "MetalnessTexture", "rRef:ITexture", {"DepotPath": respath(r"engine\textures\editor\black.xbm"), "Flags": "Default"})
    set_material_value(inst, "MetalnessScale", "Float", 0.0)
    set_material_value(inst, "MetalnessBias", "Float", 0.0)
    set_material_value(inst, "RoughnessMetalnessAlpha", "Float", 0.72)
    set_material_value(inst, "AlphaMaskContrast", "Float", 0.0)
    return inst


def make_heat_material(mask_depot, dist_depot, temp, emissive_ev):
    return {
        "$type": "CMaterialInstance",
        "audioTag": cname("None"),
        "baseMaterial": {"DepotPath": respath(r"base\fx\_shaders\mesh_decal__blackbody.mt"), "Flags": "Default"},
        "cookingPlatform": "PLATFORM_None",
        "enableMask": 0,
        "metadata": None,
        "resourceVersion": 4,
        "values": [
            {"$type": "Float", "VertexOffsetFactor": 0.0},
            {"$type": "Float", "VehicleDamageInfluence": 0.0},
            {"$type": "rRef:ITexture", "MaskTexture": {"DepotPath": respath(mask_depot), "Flags": "Default"}},
            {"$type": "rRef:ITexture", "HeatDistribution": {"DepotPath": respath(dist_depot), "Flags": "Default"}},
            {"$type": "Vector4", "HeatTiling": {"$type": "Vector4", "W": 0.0, "X": 1.0, "Y": 1.0, "Z": 0.0}},
            {"$type": "Float", "Temperature": float(temp)},
            {"$type": "Float", "EmissiveEV": float(emissive_ev)},
            {"$type": "Float", "MaskMinimum": 0.0},
            {"$type": "Vector4", "HSV_Mod": {"$type": "Vector4", "W": 0.0, "X": 1.0, "Y": 1.0, "Z": 0.0}},
            {"$type": "Float", "UseFloatParam": 0.0},
            {"$type": "Float", "EmissiveAlphaContrast": 1.0},
        ],
    }


def ribbon(writer, index, start, end, offset):
    positions, normals, tangents, uv, indices = [], [], [], [], []
    rows = sorted({*np.linspace(start, end, 48), *(a for a in PROFILE[:,0] if start < a < end)})
    for side in (-1, 1):
        for j, y in enumerate(rows):
            t = (y-start)/(end-start)
            low, high, ridge, thick = [np.interp(y, PROFILE[:,0], col) for col in PROFILE.T[1:]]
            # Span both slopes and round off the back. Taper extra spacing at the very tip.
            padding = offset * min(1., (high-low)/.009)
            section = [(low,0.), (low+.89*(ridge-low),thick*.98), (ridge,thick),
                       (ridge+.80*(high-ridge),thick*.68), (ridge+.955*(high-ridge),thick*.41),
                       (high,thick*.13)]
            for z, x in section:
                f = (z-low)/(high-low)
                positions.append([float(side*(x+padding)),float(y),float(z)])
                normals.append([side, 0., 0.])
                tangents.append([0., 1., 0., side])
                # Non-repeating [0, 1] UV along entire blade length (u=0 hilt -> u=1 tip, v=0 cutting edge -> v=1 spine).
                uv.append([float(.01 + .98 * t), float(.02 + .96 * f)])
            if j:
                w = len(section)
                for a in range(len(positions)-2*w, len(positions)-w-1):
                    for tri in ((a,a+w,a+1), (a+1,a+w,a+w+1)):
                        indices.extend(tri if side>0 else reversed(tri))
    attrs = {k: writer.accessor(v, kind, 5126, 34962, bounds=k=="POSITION")
             for k, v, kind in (("POSITION",positions,"VEC3"), ("NORMAL",normals,"VEC3"),
                                ("TANGENT",tangents,"VEC4"), ("TEXCOORD_0",uv,"VEC2"))}
    name = f"submesh_{index:02d}_LOD_1"
    primitive = {"attributes":attrs, "indices":writer.accessor(indices,"SCALAR",5123,34963), "material":0}
    writer.spec["meshes"].append({"name":name, "primitives":[primitive]})
    writer.node({"name":name, "mesh":index})


def build(cli, donor, work):
    # Local intermediate from build_mantis_hybrid_assets. Only its base blood
    # decal container and empty mesh metadata are retained after the GLB import.
    if sha256(cli.read_bytes()).hexdigest() != "d7ba3ce3fcd479dcc3e608627e549007879fae307587b973d7a0a2acd2c5267b":
        raise RuntimeError("Expected WolvenKit Console 10.0.0-beta.1")
    if sha256(donor.read_bytes()).hexdigest() not in (
        "efdb1fa125d96a4a474b0f6dc245ab6cc340c2016dfbabd0d3f17ead12114039",
        "64192c9605892523f1390321d3baf636c469d75a67ae642b88d8e888f06891ed"):
        raise RuntimeError("Unexpected Mantis hybrid material fixture")
    stage, edits, check = (work / folder for folder in ("stage","edits","check"))
    pack = work / "PhysicalCombatOverhaulVRMantisKatana"
    dest = pack / "pco_vr" / "katana"
    for folder in (stage, edits, check, dest):
        folder.mkdir(parents=True, exist_ok=True)

    writer = GlbWriter()
    del writer.spec["skins"]
    # 3 non-repeating blood densities at +1.25 mm and 8 full-blade transparent blackbody heat stages at +1.50 mm.
    for i in range(3):
        ribbon(writer, i, .058, .877, .00125)
    for i in range(8):
        ribbon(writer, 3 + i, .058, .877, .00150)

    blood_pngs = make_blood_textures(stage)
    heat_pngs = make_heat_textures(stage)
    xbms = import_all_srgb_bc7(cli, (*blood_pngs, *heat_pngs), stage, dest)

    writer.write(stage / "finish.glb")
    doc = read_json(donor)
    root = doc["Data"]["RootChunk"]
    mat = root["localMaterialBuffer"]
    names = {m["name"]["$value"]: m["index"] for m in root["materialEntries"]}
    blood_template = mat["materials"][names["pco_blood_on"]]

    slots = list(BLOOD_NAMES) + list(HEAT_NAMES)
    materials_list = [
        make_blood_material(blood_template, rf"pco_vr\katana\blood_{i + 1}.xbm", BLOOD_ALPHAS[i])
        for i in range(3)
    ] + [
        make_heat_material(rf"pco_vr\katana\heat_mask_{i + 1}.xbm", rf"pco_vr\katana\heat_dist_{i + 1}.xbm",
                           HEAT_TEMPS[i], HEAT_EVS[i])
        for i in range(8)
    ]

    mat["materials"] = materials_list
    mat["rawDataHeaders"] = [{"$type":"meshLocalMaterialHeader","offset":0,"size":0} for _ in slots]
    root["materialEntries"] = [{"$type":"CMeshMaterialEntry","index":i,"isLocalInstance":1,"name":cname(name)}
                               for i,name in enumerate(slots)]
    root["appearances"] = root["appearances"][:1]
    look = root["appearances"][0]["Data"]
    look["name"] = cname("default")
    look["chunkMaterials"] = [cname(slots[0])] * 3
    write_json(stage/"finish.mesh.json",doc)
    run(cli,"convert","deserialize",stage/"finish.mesh.json","-o",stage)
    run(cli,"import",stage/"finish.glb","-o",stage,"-k",import_one=True)
    run(cli,"convert","serialize",stage/"finish.mesh","-o",edits)
    cooked = read_json(edits/"finish.mesh.json")
    root = cooked["Data"]["RootChunk"]
    materials = [cname(n) for n in slots]
    root["appearances"][0]["Data"]["chunkMaterials"] = materials
    write_json(edits/"finish.mesh.json",cooked)
    run(cli,"convert","deserialize",edits/"finish.mesh.json","-o",dest)
    run(cli,"pack",pack,"-o",work)
    archive = work / (pack.name + ".archive")
    run(cli,"extract",archive,"-o",check)
    mesh = next(check.rglob("*.mesh"))
    assert mesh.relative_to(check).as_posix() == "pco_vr/katana/finish.mesh"
    run(cli,"convert","serialize",mesh,"-o",check)
    verified = read_json(check/"finish.mesh.json")["Data"]["RootChunk"]
    chunks = verified["renderResourceBlob"]["Data"]["header"]["renderChunkInfos"]
    assert len(chunks) == 11 and not verified["boneNames"]
    assert verified["appearances"][0]["Data"]["chunkMaterials"] == materials
    assert len(verified["localMaterialBuffer"]["materials"]) == 11

    for i, target in enumerate(BLOOD_ALPHAS):
        m = verified["localMaterialBuffer"]["materials"][i]
        assert m["baseMaterial"]["DepotPath"] == respath(r"base\materials\mesh_decal.mt")
        assert m["enableMask"] == 1
        tex, = [v["DiffuseTexture"] for v in m["values"] if "DiffuseTexture" in v]
        assert tex["DepotPath"] == respath(rf"pco_vr\katana\blood_{i + 1}.xbm")
        alpha, = [v["DiffuseAlpha"] for v in m["values"] if "DiffuseAlpha" in v]
        assert abs(alpha - target) < 1e-5
        rough, = [v["RoughnessScale"] for v in m["values"] if "RoughnessScale" in v]
        assert abs(rough - 0.24) < 1e-5

    for i, (target_temp, target_ev) in enumerate(zip(HEAT_TEMPS, HEAT_EVS)):
        m = verified["localMaterialBuffer"]["materials"][3 + i]
        assert m["baseMaterial"]["DepotPath"] == respath(r"base\fx\_shaders\mesh_decal__blackbody.mt")
        assert m["enableMask"] == 0
        mtex, = [v["MaskTexture"] for v in m["values"] if "MaskTexture" in v]
        assert mtex["DepotPath"] == respath(rf"pco_vr\katana\heat_mask_{i + 1}.xbm")
        dtex, = [v["HeatDistribution"] for v in m["values"] if "HeatDistribution" in v]
        assert dtex["DepotPath"] == respath(rf"pco_vr\katana\heat_dist_{i + 1}.xbm")
        temp, = [v["Temperature"] for v in m["values"] if "Temperature" in v]
        assert abs(temp - target_temp) < 1e-5
        ev, = [v["EmissiveEV"] for v in m["values"] if "EmissiveEV" in v]
        assert abs(ev - target_ev) < 1e-5

    for xbm in xbms:
        assert (mesh.parent / xbm.name).read_bytes() == xbm.read_bytes()

    for item in (mesh, *(mesh.parent / x.name for x in xbms), archive):
        print(item, sha256(item.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("cli","donor","work"):
        parser.add_argument(key, type=Path)
    opt = parser.parse_args()
    build(opt.cli.resolve(),opt.donor.resolve(),opt.work.resolve())
