"""Atlas animé (style Arkham Shadow) des repères du coup de grâce Mantis.

Chaîne : texture XBM non compressée (2048 x 2048, grille 8 x 8 de cellules 256 x 256),
alpha prémultiplié, lignes de bas en haut, puis atlas Ink avec une pièce par vignette.
- 4 pièces d'état : ring, burst, cross, kill.
- 8 gestes dynamiques x 7 étapes d'animation (~11 Hz en jeu via SetTexturePart, sans
  recalcul de layout InkUI) + alias statiques vers la frame pic (frame 4).
- Décapitation (scissors) : Variante C validée (tête à visière Kiroshi + coupe cou +
  lames ciseaux qui se referment en X).
- Génère aussi un aperçu animé GIF et un storyboard complet dans
  build/pictos-proposition-v2/ pour validation visuelle.

Usage (racine du dépôt) : py -3.13 -I tools/finisher-cues-atlas/build_atlas.py
"""
import base64
import json
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

REPO = Path(__file__).resolve().parents[2]
BUILD = REPO / "build"
ROOT = BUILD / "finisher-cues-atlas"
PREVIEW_DIR = BUILD / "pictos-proposition-v2"

CELL, SS = 256, 4
S = CELL * SS
C = S // 2
U = S / 300.0  # Repère centré en 0, [-150..+150]
COLS, ROWS = 8, 8  # 64 cellules -> 2048 x 2048 (puissance de 2)
FRAMES = 7
HERO_FRAME = 4
DEPOT = r"pco_mantis_ui\finisher_cues"


def pt(x, y):
    return (C + x * U, C + y * U)


def canvas():
    img = Image.new("L", (S, S), 0)
    return img, ImageDraw.Draw(img)


def clamp(v, lo=0.0, hi=1.0):
    return max(lo, min(hi, v))


def ease_out(t):
    t = clamp(t)
    return 1.0 - (1.0 - t) ** 2.4


def ease_in_out(t):
    t = clamp(t)
    return t * t * (3.0 - 2.0 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def lerp2(p0, p1, t):
    return (lerp(p0[0], p1[0], t), lerp(p0[1], p1[1], t))


def bezier_quad(p0, p1, p2, steps=64):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1.0 - t
        pts.append((
            mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0],
            mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1],
        ))
    return pts


def draw_ribbon(d, pts, w_start, w_end, alpha=255, chamfer_start=False):
    if len(pts) < 2 or alpha <= 0:
        return
    left_edge, right_edge = [], []
    n = len(pts)
    for i, (x, y) in enumerate(pts):
        if i == 0:
            dx, dy = pts[1][0] - x, pts[1][1] - y
        elif i == n - 1:
            dx, dy = x - pts[i - 1][0], y - pts[i - 1][1]
        else:
            dx, dy = pts[i + 1][0] - pts[i - 1][0], pts[i + 1][1] - pts[i - 1][1]
        L = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / L, dx / L
        t = i / max(1, n - 1)
        w = (w_start + (w_end - w_start) * (t ** 0.75)) * 0.5
        left_edge.append(pt(x + nx * w, y + ny * w))
        right_edge.append(pt(x - nx * w, y - ny * w))
    poly = left_edge + list(reversed(right_edge))
    if chamfer_start:
        dx, dy = pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]
        L = math.hypot(dx, dy) or 1.0
        ux, uy = dx / L, dy / L
        notch = pt(pts[0][0] + ux * (w_start * 0.45), pts[0][1] + uy * (w_start * 0.45))
        poly = poly + [notch]
    d.polygon(poly, fill=int(clamp(alpha, 0, 255)))


def draw_arrowhead(d, tip_xy, dir_xy, length, half_width, notch=0.28, alpha=255):
    if alpha <= 0 or length <= 1:
        return
    dx, dy = dir_xy
    L = math.hypot(dx, dy) or 1.0
    ux, uy = dx / L, dy / L
    nx, ny = -uy, ux
    tx, ty = tip_xy
    bx, by = tx - ux * length, ty - uy * length
    mx, my = tx - ux * (length * (1.0 - notch)), ty - uy * (length * (1.0 - notch))
    poly = [
        pt(tx, ty),
        pt(bx + nx * half_width, by + ny * half_width),
        pt(mx, my),
        pt(bx - nx * half_width, by - ny * half_width),
    ]
    d.polygon(poly, fill=int(clamp(alpha, 0, 255)))


def draw_chevron(d, center_xy, dir_xy, size, thickness, alpha=255):
    """Chevron Kiroshi net (›) placé le long d'un rail directionnel."""
    if alpha <= 0:
        return
    dx, dy = dir_xy
    L = math.hypot(dx, dy) or 1.0
    ux, uy = dx / L, dy / L
    nx, ny = -uy, ux
    cx, cy = center_xy
    tip = (cx + ux * (size * 0.55), cy + uy * (size * 0.55))
    wing_l = (cx - ux * (size * 0.45) + nx * size, cy - uy * (size * 0.45) + ny * size)
    wing_r = (cx - ux * (size * 0.45) - nx * size, cy - uy * (size * 0.45) - ny * size)
    back = (cx + ux * (size * 0.55 - thickness * 1.4), cy + uy * (size * 0.55 - thickness * 1.4))
    in_l = (wing_l[0] - ux * thickness * 1.35, wing_l[1] - uy * thickness * 1.35)
    in_r = (wing_r[0] - ux * thickness * 1.35, wing_r[1] - uy * thickness * 1.35)
    d.polygon([pt(*tip), pt(*wing_l), pt(*in_l), pt(*back), pt(*in_r), pt(*wing_r)],
              fill=int(clamp(alpha, 0, 255)))


def draw_thick_arrow(d, start_xy, end_xy, w0, w1, head_len, head_half, alpha=255, cut_halo=0):
    if alpha <= 0:
        return
    dx, dy = end_xy[0] - start_xy[0], end_xy[1] - start_xy[1]
    L = math.hypot(dx, dy)
    if L < 4:
        return
    ux, uy = dx / L, dy / L
    hl = min(head_len, L * 0.78)
    hh = head_half * (hl / head_len)
    shaft_end = (end_xy[0] - ux * (hl * 0.62), end_xy[1] - uy * (hl * 0.62))
    if cut_halo > 0:
        if L > hl * 0.7:
            draw_ribbon(d, [start_xy, shaft_end], w0 + cut_halo * 2, w1 + cut_halo * 2, alpha=0)
        draw_arrowhead(d, (end_xy[0] + ux * cut_halo, end_xy[1] + uy * cut_halo), (ux, uy),
                       hl + cut_halo * 2, hh + cut_halo * 1.4, notch=0.24, alpha=0)
    if L > hl * 0.65:
        draw_ribbon(d, [start_xy, shaft_end], w0, w1, alpha=alpha, chamfer_start=True)
    draw_arrowhead(d, end_xy, (ux, uy), hl, hh, notch=0.28, alpha=alpha)


def draw_curve_rail(d, p0, p1, p2, width=10, alpha=75):
    """Rail guide permanent en filigrane (style Arkham Shadow) montrant le chemin à suivre."""
    pts = bezier_quad(p0, p1, p2, steps=56)
    draw_ribbon(d, pts, width * 0.55, width, alpha=alpha)
    dir_end = (pts[-1][0] - pts[-4][0], pts[-1][1] - pts[-4][1])
    draw_chevron(d, pts[-3], dir_end, size=24, thickness=7, alpha=min(255, int(alpha * 1.35)))


def draw_curve_sweep(d, p0, p1, p2, t_tail, t_head, w0, w1, head_len, head_half, alpha=255, cut_halo=0):
    """Portion active d'un arc courbé [t_tail .. t_head] avec pointe massive en tête."""
    t_tail, t_head = clamp(t_tail), clamp(t_head)
    if t_head - t_tail < 0.05 or alpha <= 0:
        return
    full = bezier_quad(p0, p1, p2, steps=72)
    n = len(full) - 1
    i0 = int(round(t_tail * n))
    i1 = max(i0 + 2, int(round(t_head * n)))
    seg = full[i0:i1 + 1]
    dir_end = (seg[-1][0] - seg[max(0, len(seg) - 4)][0],
               seg[-1][1] - seg[max(0, len(seg) - 4)][1])
    L = math.hypot(*dir_end) or 1.0
    ux, uy = dir_end[0] / L, dir_end[1] / L
    # Recule légèrement la fin du ruban dans l'encoche de la pointe
    ribbon_seg = seg[:-4] if len(seg) > 6 else seg
    tip_xy = (seg[-1][0] + ux * (head_len * 0.22), seg[-1][1] + uy * (head_len * 0.22))
    if cut_halo > 0:
        draw_ribbon(d, ribbon_seg, w0 + cut_halo * 2, w1 + cut_halo * 2, alpha=0)
        draw_arrowhead(d, (tip_xy[0] + ux * cut_halo, tip_xy[1] + uy * cut_halo), (ux, uy),
                       head_len + cut_halo * 2.1, head_half + cut_halo * 1.3, notch=0.22, alpha=0)
    draw_ribbon(d, ribbon_seg, w0, w1, alpha=alpha)
    draw_arrowhead(d, tip_xy, (ux, uy), head_len, head_half, notch=0.26, alpha=alpha)


def draw_reticle(d, cx, cy, r=48, alpha=160, thickness=9, dot_r=11):
    rr = r * U
    ox, oy = pt(cx, cy)
    for start in range(0, 360, 90):
        d.arc((ox - rr, oy - rr, ox + rr, oy + rr), start + 18, start + 72,
              fill=int(clamp(alpha, 0, 255)), width=int(thickness * U))
    dr = dot_r * U
    d.ellipse((ox - dr, oy - dr, ox + dr, oy + dr), fill=int(clamp(alpha + 55, 0, 255)))


def draw_diamond(d, cx, cy, rx, ry=None, alpha=255):
    ry = rx if ry is None else ry
    d.polygon([pt(cx, cy - ry), pt(cx + rx, cy), pt(cx, cy + ry), pt(cx - rx, cy)],
              fill=int(clamp(alpha, 0, 255)))


def draw_sparks(d, cx, cy, r_in, r_out, angles, w=9, alpha=220):
    if alpha <= 0 or r_out <= r_in:
        return
    for a in angles:
        rad = math.radians(a)
        p0 = pt(cx + r_in * math.cos(rad), cy + r_in * math.sin(rad))
        p1 = pt(cx + r_out * math.cos(rad), cy + r_out * math.sin(rad))
        d.line((*p0, *p1), fill=int(clamp(alpha, 0, 255)), width=int(w * U))


# ===================== 4 PIÈCES D'ÉTAT STATIQUES =====================

def static_ring(d):
    draw_reticle(d, 0, 0, r=108, alpha=235, thickness=12, dot_r=14)
    rr = 64 * U
    d.ellipse((C - rr, C - rr, C + rr, C + rr), outline=115, width=int(4 * U))
    draw_sparks(d, 0, 0, 118, 134, (0, 90, 180, 270), w=6, alpha=165)


def static_burst(d):
    draw_sparks(d, 0, 0, 42, 136, range(15, 360, 60), w=11, alpha=255)
    draw_sparks(d, 0, 0, 48, 102, range(45, 360, 60), w=7, alpha=205)
    draw_diamond(d, 0, 0, 38, 38, alpha=255)


def static_cross(d):
    draw_reticle(d, 0, 0, r=108, alpha=210, thickness=11, dot_r=0)
    for a, b in (((-52, -52), (52, 52)), ((52, -52), (-52, 52))):
        d.line((*pt(*a), *pt(*b)), fill=255, width=int(18 * U))


def static_kill(d):
    draw_diamond(d, 0, 0, 56, 56, alpha=255)
    for s in (-1, 1):
        d.polygon([pt(s * 74, -8), pt(s * 134, -4), pt(s * 134, 4), pt(s * 74, 8)], fill=230)


# ===================== 8 GESTES DYNAMIQUES (7 FRAMES CHACUN) =====================
# Cadence : f0 amorce -> f1 départ -> f2 traversée -> f3 impact/croisement -> f4 plein geste -> f5 relâche -> f6 beat

def anim_thrust(d, s, f):
    """Estoc dynamique : le réticule se contracte tandis que la flèche droite plonge et perce la cible."""
    cx, cy = -s * 18, -24
    # Rail d'axe discret permanent
    origin = (s * 124, 116)
    target_hit = (cx + s * 12, cy + 12)
    draw_ribbon(d, [origin, target_hit], 6, 10, alpha=68)

    # Contraction du réticule façon Arkham Shadow
    ret_r = [64, 58, 50, 44, 46, 52, 60][f]
    ret_a = [120, 150, 180, 235, 220, 145, 115][f]
    draw_reticle(d, cx, cy, r=ret_r, alpha=ret_a, thickness=9, dot_r=12 if f in (3, 4) else 9)

    # Progression de la flèche (tail -> head le long du rail)
    # (t_tail, t_head, alpha, spark_alpha, spark_r1)
    kf = [
        (0.00, 0.36, 175, 0, 54),
        (0.00, 0.62, 235, 0, 54),
        (0.02, 0.88, 255, 110, 66),
        (0.06, 1.00, 255, 250, 82),
        (0.08, 1.00, 255, 215, 86),
        (0.32, 1.00, 170, 95, 92),
        (0.00, 0.24, 115, 0, 54),
    ][f]
    t0, t1, alpha, spark_a, spark_out = kf
    base_ang = -45 if s == -1 else -135
    if spark_a > 0:
        draw_sparks(d, cx, cy, ret_r + 8, spark_out, (base_ang - 32, base_ang, base_ang + 32), w=9, alpha=spark_a)
    p_start = lerp2(origin, target_hit, t0)
    p_end = lerp2(origin, target_hit, t1)
    draw_thick_arrow(d, p_start, p_end, w0=16, w1=28, head_len=56, head_half=34, alpha=alpha, cut_halo=8)


def anim_thrust_both(d, f):
    """Double estoc dynamique : les deux flèches convergent en perçant le réticule qui se resserre."""
    cx, cy = 0, -28
    for s in (-1, 1):
        draw_ribbon(d, [(s * 124, 114), (s * 22, cy + 18)], 5, 9, alpha=66)

    ret_r = [60, 54, 48, 42, 44, 50, 58][f]
    ret_a = [120, 150, 180, 240, 220, 145, 115][f]
    draw_reticle(d, cx, cy, r=ret_r, alpha=ret_a, thickness=9, dot_r=12 if f in (3, 4) else 9)

    kf = [
        (0.00, 0.36, 175, 0, 54),
        (0.00, 0.62, 235, 0, 54),
        (0.02, 0.88, 255, 115, 66),
        (0.06, 1.00, 255, 255, 82),
        (0.08, 1.00, 255, 215, 86),
        (0.32, 1.00, 170, 95, 92),
        (0.00, 0.24, 115, 0, 54),
    ][f]
    t0, t1, alpha, spark_a, spark_out = kf
    if spark_a > 0:
        draw_sparks(d, cx, cy, ret_r + 8, spark_out, (-126, -90, -54), w=9, alpha=spark_a)
    for s in (-1, 1):
        origin = (s * 124, 114)
        target_hit = (s * 22, cy + 18)
        draw_thick_arrow(d, lerp2(origin, target_hit, t0), lerp2(origin, target_hit, t1),
                         w0=15, w1=26, head_len=52, head_half=31, alpha=alpha, cut_halo=7)


def anim_slash(d, s, f):
    """Taille dynamique (style Arkham Shadow) : rail courbé permanent + vague croissant qui balaie franchement."""
    p0 = (s * 122, -56)
    p1 = (0, 76)
    p2 = (-s * 106, -14)

    # Ligne de cible verticale centrale (se fend en un éclair au moment du passage f3-f4)
    split_flash = f in (3, 4)
    axis_a = 165 if split_flash else 105
    d.rounded_rectangle((*pt(-4, -92), *pt(4, 92)), radius=int(4 * U), fill=axis_a)
    draw_diamond(d, 0, 2, 18 if split_flash else 14, 18 if split_flash else 14, alpha=215 if split_flash else 120)

    # Rail guide courbé permanent (le joueur voit toujours la trajectoire complète)
    draw_curve_rail(d, p0, p1, p2, width=10, alpha=78)

    # Vague lumineuse glissante le long du croissant
    # (t_tail, t_head, head_scale, alpha)
    kf = [
        (0.00, 0.28, 0.72, 185),
        (0.00, 0.56, 0.88, 240),
        (0.05, 0.80, 0.98, 255),
        (0.10, 0.96, 1.04, 255),
        (0.00, 1.00, 1.00, 255),  # Hero frame (plein croissant iconique)
        (0.42, 1.00, 0.94, 175),
        (0.00, 0.20, 0.65, 115),
    ][f]
    t0, t1, hs, alpha = kf
    if f in (3, 4):
        draw_sparks(d, 0, 12, 20, 42, (-130, -50, 50, 130), w=7, alpha=205 if f == 3 else 145)
    draw_curve_sweep(d, p0, p1, p2, t0, t1, w0=7, w1=34,
                     head_len=66 * hs, head_half=39 * hs, alpha=alpha, cut_halo=9)


def anim_scissors_C(d, f):
    """Décapitation (Choix C) : tête à visière Kiroshi + coupe cou + deux lames ciseaux qui claquent en X."""
    # Au moment de la coupe (f3-f4), la tête Kiroshi se soulève d'un cran (+10 u) et la ligne de coupe s'illumine !
    head_lift = [0, 0, 0, -9, -11, -5, 0][f]
    head_alpha = [140, 145, 155, 200, 190, 145, 135][f]
    hy = head_lift
    # Tête Kiroshi stylisée + visière sombre
    d.polygon([
        pt(-18, -116 + hy), pt(18, -116 + hy), pt(34, -94 + hy), pt(30, -48 + hy),
        pt(0, -32 + hy), pt(-30, -48 + hy), pt(-34, -94 + hy)
    ], fill=head_alpha)
    d.polygon([pt(-24, -82 + hy), pt(24, -82 + hy), pt(19, -68 + hy), pt(-19, -68 + hy)], fill=0)

    # Ligne de coupe pointillée au niveau du cou (flash vif centré sous la tête en f3-f4)
    if f in (3, 4):
        d.rounded_rectangle((*pt(-78, -14), *pt(78, -6)), radius=int(3 * U), fill=235 if f == 3 else 175)
    else:
        for x in (-76, -44, -12, 20, 52):
            d.rectangle((*pt(x - 10, -12), *pt(x + 10, -4)), fill=108)

    # Deux rails ciseaux symétriques permanents
    for s in (-1, 1):
        draw_curve_rail(d, (s * 124, 72), (s * 12, 16), (-s * 108, -14), width=8, alpha=70)

    # Animation des deux lames qui démarrent écartées et se croisent net en ciseaux sous la tête !
    kf = [
        (0.00, 0.30, 0.74, 185),
        (0.00, 0.56, 0.88, 240),
        (0.04, 0.82, 0.98, 255),
        (0.08, 0.98, 1.04, 255),
        (0.00, 1.00, 1.00, 255),  # Hero frame (plein X ciseaux)
        (0.40, 1.00, 0.92, 175),
        (0.00, 0.22, 0.65, 115),
    ][f]
    t0, t1, hs, alpha = kf
    for s in (-1, 1):
        draw_curve_sweep(d, (s * 124, 72), (s * 12, 16), (-s * 108, -14),
                         t0, t1, w0=9, w1=26, head_len=52 * hs, head_half=30 * hs, alpha=alpha, cut_halo=8)


def anim_spread(d, f):
    """Écarter (Clouage) : les deux moitiés centrales s'ouvrent pendant que les flèches jaillissent vers l'extérieur."""
    # Rails horizontaux permanents
    for s in (-1, 1):
        draw_ribbon(d, [(s * 22, 0), (s * 130, 0)], 7, 10, alpha=68)

    # Fente centrale qui s'écarte dynamiquement
    gap = [6, 10, 16, 22, 20, 14, 7][f]
    bar_a = [145, 165, 190, 225, 200, 140, 125][f]
    for s in (-1, 1):
        d.polygon([pt(s * gap, -54), pt(s * (gap + 10), -42),
                   pt(s * (gap + 10), 42), pt(s * gap, 54)], fill=bar_a)

    kf = [
        (0.00, 0.38, 180),
        (0.00, 0.64, 235),
        (0.02, 0.88, 255),
        (0.06, 1.00, 255),
        (0.00, 1.00, 255),  # Hero frame
        (0.36, 1.00, 175),
        (0.00, 0.24, 115),
    ][f]
    t0, t1, alpha = kf
    for s in (-1, 1):
        p0, p1 = (s * 24, 0), (s * 132, 0)
        draw_thick_arrow(d, lerp2(p0, p1, t0), lerp2(p0, p1, t1),
                         w0=18, w1=30, head_len=54, head_half=38, alpha=alpha, cut_halo=6)


def anim_rip(d, f):
    """Arracher vers le haut (Démembrement) : deux flèches parallèles jaillissent vivement du ventre vers le haut."""
    # Base basse (ventre)
    base_a = [165, 150, 130, 175, 160, 125, 145][f]
    d.rounded_rectangle((*pt(-96, 86), *pt(96, 98)), radius=int(5 * U), fill=base_a)
    for s in (-1, 1):
        x = s * 46
        draw_ribbon(d, [(x, 94), (x, -118)], 7, 10, alpha=68)

    kf = [
        (0.00, 0.36, 180),
        (0.00, 0.62, 235),
        (0.02, 0.86, 255),
        (0.06, 1.00, 255),
        (0.00, 1.00, 255),  # Hero frame
        (0.38, 1.00, 175),
        (0.00, 0.24, 115),
    ][f]
    t0, t1, alpha = kf
    for s in (-1, 1):
        x = s * 46
        p0, p1 = (x, 96), (x, -120)
        draw_thick_arrow(d, lerp2(p0, p1, t0), lerp2(p0, p1, t1),
                         w0=18, w1=28, head_len=56, head_half=35, alpha=alpha, cut_halo=6)


GESTURES = [
    ("thrust_left", lambda d, f: anim_thrust(d, -1, f), "Estoc Gauche"),
    ("thrust_right", lambda d, f: anim_thrust(d, 1, f), "Estoc Droit"),
    ("thrust_both", anim_thrust_both, "Double Estoc"),
    ("slash_left", lambda d, f: anim_slash(d, -1, f), "Taille Gauche"),
    ("slash_right", lambda d, f: anim_slash(d, 1, f), "Taille Droite"),
    ("scissors", anim_scissors_C, "Décapitation (Choix C)"),
    ("spread", anim_spread, "Écarter (Clouage)"),
    ("rip", anim_rip, "Arracher (Démembr.)"),
]


def render_cell(draw_fn):
    img, d = canvas()
    draw_fn(d)
    small = img.resize((CELL, CELL), Image.Resampling.LANCZOS)
    # Halo Kiroshi serré : net en VR sans bouillie visuelle
    glow = small.filter(ImageFilter.GaussianBlur(3.0)).point(lambda v: int(v * 0.30))
    return Image.composite(small, glow, small.point(lambda v: 255 if v > 48 else 0))


def load_font(size, bold=False):
    for p in (
        "C:/Windows/Fonts/segoeuib.ttf" if bold else "C:/Windows/Fonts/segoeui.ttf",
        "C:/Windows/Fonts/arialbd.ttf" if bold else "C:/Windows/Fonts/arial.ttf",
    ):
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def tint_cell(cell_l, color=(252, 231, 71), bg=(16, 20, 28), size=160):
    out = Image.new("RGBA", (CELL, CELL), (*bg, 255))
    tint = Image.new("RGBA", (CELL, CELL), (*color, 255))
    tint.putalpha(cell_l)
    out.alpha_composite(tint)
    if size != CELL:
        out = out.resize((size, size), Image.Resampling.LANCZOS)
    return out


def build_previews(gesture_cells):
    """Génère le storyboard complet (7 frames x 8 gestes) + GIF animé temps réel (11 Hz)."""
    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    f_title = load_font(28, bold=True)
    f_sub = load_font(17)
    f_lbl = load_font(16, bold=True)
    f_small = load_font(14)

    YELLOW = (252, 231, 71)
    CYAN = (94, 245, 255)
    RED = (255, 74, 74)
    WHITE = (242, 246, 252)
    MUTED = (165, 178, 198)
    BG = (11, 14, 20)
    CARD = (18, 24, 34)
    BORDER = (46, 58, 78)

    # 1. Storyboard statique complet (8 lignes x 7 frames)
    tile = 148
    left_w = 240
    W = left_w + FRAMES * (tile + 14) + 40
    H = 112 + len(GESTURES) * (tile + 18) + 28
    sb = Image.new("RGBA", (W, H), (*BG, 255))
    d = ImageDraw.Draw(sb)
    d.text((32, 20), "PICTOGRAMMES DYNAMIQUES V3 (ARKHAM SHADOW · CHOIX C) — STORYBOARD 7 FRAMES", fill=YELLOW, font=f_title)
    d.text((32, 56), "Cycle 0,63 s (~11 Hz via SetTexturePart, zéro recalcul de layout InkUI). Frame 4 = pic plein geste.", fill=MUTED, font=f_sub)

    step_names = ["F0 Amorce", "F1 Départ", "F2 Trajet", "F3 Impact", "F4 Plein", "F5 Suite", "F6 Beat"]
    for fi, sname in enumerate(step_names):
        x = left_w + fi * (tile + 14)
        d.text((x + 8, 86), sname, fill=CYAN if fi in (3, 4) else MUTED, font=f_small)

    for gi, (name, _, label) in enumerate(GESTURES):
        y = 112 + gi * (tile + 18)
        d.text((32, y + 48), label, fill=WHITE, font=f_lbl)
        d.text((32, y + 72), name, fill=MUTED, font=f_small)
        color = CYAN if name in ("spread", "rip") else YELLOW
        for fi in range(FRAMES):
            x = left_w + fi * (tile + 14)
            bd = RED if (name in ("scissors", "spread", "rip") and fi == 3) else (YELLOW if fi == HERO_FRAME else BORDER)
            d.rounded_rectangle((x - 3, y - 3, x + tile + 3, y + tile + 3), radius=10, fill=(*CARD, 255), outline=bd, width=2)
            sb.alpha_composite(tint_cell(gesture_cells[name][fi], color=color, bg=CARD, size=tile), (x, y))

    sb_path = PREVIEW_DIR / "storyboard_v3.png"
    sb.save(sb_path)
    print("storyboard:", sb_path)

    # 2. GIF animé temps réel (grille 4 x 2, 90 ms par frame = 11,1 Hz)
    gtile = 220
    gw, gh = 4 * (gtile + 28) + 64, 2 * (gtile + 76) + 124
    gif_frames = []
    for fi in range(FRAMES):
        im = Image.new("RGBA", (gw, gh), (*BG, 255))
        gd = ImageDraw.Draw(im)
        gd.text((36, 20), "APERÇU ANIMÉ V3 — STYLE ARKHAM SHADOW (11 Hz · CHOIX C)", fill=YELLOW, font=f_title)
        gd.text((36, 56), f"Frame {fi + 1}/{FRAMES}  |  En jeu : accélération + éclat lumineux dès que ta lame approche la cible", fill=MUTED, font=f_sub)
        for gi, (name, _, label) in enumerate(GESTURES):
            col, row = gi % 4, gi // 4
            x = 36 + col * (gtile + 28)
            y = 104 + row * (gtile + 76)
            is_final = name in ("scissors", "spread", "rip")
            gd.rounded_rectangle((x - 6, y - 6, x + gtile + 6, y + gtile + 46), radius=14,
                                 fill=(*CARD, 255), outline=RED if is_final else BORDER, width=2)
            color = CYAN if name in ("spread", "rip") else YELLOW
            im.alpha_composite(tint_cell(gesture_cells[name][fi], color=color, bg=CARD, size=gtile), (x, y))
            if is_final:
                gd.polygon([(x + gtile - 18, y + 8), (x + gtile - 10, y + 16),
                            (x + gtile - 18, y + 24), (x + gtile - 26, y + 16)], fill=RED)
            gd.text((x + 6, y + gtile + 12), label, fill=WHITE, font=f_lbl)
        gif_frames.append(im.convert("P", palette=Image.Palette.ADAPTIVE, colors=128))

    gif_path = PREVIEW_DIR / "apercu_anime_v3.gif"
    gif_frames[0].save(gif_path, save_all=True, append_images=gif_frames[1:], duration=90, loop=0, optimize=True)
    print("animated gif:", gif_path)


def main():
    (ROOT / "source").mkdir(parents=True, exist_ok=True)
    alpha = Image.new("L", (COLS * CELL, ROWS * CELL), 0)
    positions = {}
    gesture_cells = {}

    idx = 0

    def place(part_name, cell_l):
        nonlocal idx
        assert idx < COLS * ROWS, f"atlas full at {part_name}"
        x, y = (idx % COLS) * CELL, (idx // COLS) * CELL
        alpha.paste(cell_l, (x, y))
        positions[part_name] = (x, y)
        idx += 1

    # 4 pièces d'état statiques
    for name, fn in (("ring", static_ring), ("burst", static_burst), ("cross", static_cross), ("kill", static_kill)):
        place(name, render_cell(fn))

    # 8 gestes x 7 frames d'animation
    for name, fn, _ in GESTURES:
        gesture_cells[name] = []
        for fi in range(FRAMES):
            cell_l = render_cell(lambda d, _fn=fn, _fi=fi: _fn(d, _fi))
            gesture_cells[name].append(cell_l)
            place(f"{name}_{fi}", cell_l)
        # Alias statique sans suffixe pointant vers la frame pic (compatibilité)
        positions[name] = positions[f"{name}_{HERO_FRAME}"]

    w, h = alpha.size
    white = Image.new("L", alpha.size, 255)
    Image.merge("RGBA", (white, white, white, alpha)).save(ROOT / "finisher_cues.png")

    preview = Image.new("RGBA", alpha.size, (14, 18, 26, 255))
    tint = Image.new("RGBA", alpha.size, (252, 231, 71, 255))
    tint.putalpha(alpha)
    preview.alpha_composite(tint)
    preview.save(ROOT / "finisher_cues_preview.png")

    # Prévisualisations lisibles (storyboard + GIF animé)
    build_previews(gesture_cells)

    # XBM (alpha prémultiplié blanc, lignes de bas en haut)
    rgba = Image.merge("RGBA", (alpha,) * 4).transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    encoded = rgba.tobytes()

    def load_json(path):
        return json.loads(path.read_text(encoding="utf-8-sig"))

    def emit(doc, filename):
        doc["Header"]["ArchiveFileName"] = filename.removesuffix(".json")
        (ROOT / "source" / filename).write_text(json.dumps(doc, separators=(",", ":")), encoding="utf-8")

    texture = load_json(BUILD / "mantis-071-hud" / "templates" / "vr_controls_icons.xbm.json")
    chunk = texture["Data"]["RootChunk"]
    chunk["width"], chunk["height"] = w, h
    chunk["setup"].update(compression="TCM_None", rawFormat="TRF_TrueColor", hasMipchain=0)
    blob = chunk["renderTextureResource"]["renderResourceBlobPC"]["Data"]
    header = blob["header"]
    header["sizeInfo"].update(width=w, height=h)
    mip = header["mipMapInfo"][0]
    mip["layout"].update(rowPitch=w * 4, slicePitch=len(encoded))
    mip["placement"].update(offset=0, size=len(encoded))
    del header["mipMapInfo"][1:]
    header["textureInfo"].update(mipCount=1, sliceCount=1, sliceSize=len(encoded), textureDataSize=len(encoded))
    blob["textureData"]["Bytes"] = base64.b64encode(encoded).decode("ascii")
    emit(texture, "finisher_cues.xbm.json")

    atlas = load_json(BUILD / "upstream-0.2.5" / "mods/archive/source/raw/vrport/ui/vr_controls_icons.inkatlas.json")
    slots = atlas["Data"]["RootChunk"]["slots"]["Elements"]
    slots[0]["texture"] = {
        "DepotPath": {"$type": "ResourcePath", "$storage": "string", "$value": DEPOT + ".xbm"},
        "Flags": "Soft",
    }
    slots[0]["parts"] = [
        {
            "$type": "inkTextureAtlasMapper",
            "clippingRectInPixels": {"$type": "Rect", "bottom": 0, "left": 0, "right": 0, "top": 0},
            "clippingRectInUVCoords": {
                "$type": "RectF",
                "Bottom": (y + CELL) / h,
                "Left": x / w,
                "Right": (x + CELL) / w,
                "Top": y / h,
            },
            "partName": {"$type": "CName", "$storage": "string", "$value": name},
        }
        for name, (x, y) in positions.items()
    ]
    emit(atlas, "finisher_cues.inkatlas.json")
    print(f"atlas: {w}x{h}, {idx} cells, {len(positions)} parts")


if __name__ == "__main__":
    main()
