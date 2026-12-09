"""Build ready-to-print STLs of both shell halves.

The top shell comes out with its membrane mounts (D-pad and A/B collars,
flange-stop pads, the bridge and rib, and all four locating posts) built
in, so there is nothing to import or Combine in Fusion.

Parameters are read straight out of build_controller_shell.py rather than
duplicated here, so this can't silently drift from the parametric model.
Run with a python that has trimesh + manifold3d + shapely installed.
"""
import math
import os
import re
import sys

import numpy as np
import shapely.geometry as sg
import trimesh

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'stl')

ARC_SEGMENTS = 256   # stadium arc resolution
CYL_SEGMENTS = 96


def load_params():
    """Exec the parameter section of the Fusion script, stubbing the adsk API."""
    src = open(os.path.join(HERE, 'build_controller_shell.py')).read()
    head = src.split('def stadium_profile_sketch')[0]
    head = head.replace('import adsk.core', '').replace('import adsk.fusion', '')
    head = re.sub(r'def pt\(.*?\n\n', 'def pt(*a, **k):\n    return None\n\n', head, flags=re.S)
    head = re.sub(r'def mmv\(.*?\n\n', 'def mmv(*a, **k):\n    return None\n\n', head, flags=re.S)
    ns = {}
    exec(head, ns)
    return ns


P = load_params()


def stadium(cx, cy, length, width):
    r = width / 2.0
    hs = (length - width) / 2.0
    pts = []
    for i in range(ARC_SEGMENTS + 1):          # right cap, -90 -> +90
        a = -math.pi / 2 + math.pi * i / ARC_SEGMENTS
        pts.append((cx + hs + r * math.cos(a), cy + r * math.sin(a)))
    for i in range(ARC_SEGMENTS + 1):          # left cap, +90 -> +270
        a = math.pi / 2 + math.pi * i / ARC_SEGMENTS
        pts.append((cx - hs + r * math.cos(a), cy + r * math.sin(a)))
    return sg.Polygon(pts)


def cross(cx, cy, span, arm):
    hs, ha = span / 2.0, arm / 2.0
    return sg.Polygon([
        (cx + ha, cy + hs), (cx + ha, cy + ha), (cx + hs, cy + ha),
        (cx + hs, cy - ha), (cx + ha, cy - ha), (cx + ha, cy - hs),
        (cx - ha, cy - hs), (cx - ha, cy - ha), (cx - hs, cy - ha),
        (cx - hs, cy + ha), (cx - ha, cy + ha), (cx - ha, cy + hs),
    ])


def prism(poly, z0, z1):
    m = trimesh.creation.extrude_polygon(poly, height=z1 - z0)
    m.apply_translation([0, 0, z0])
    return m


def cyl(cx, cy, dia, z0, z1):
    m = trimesh.creation.cylinder(radius=dia / 2.0, height=z1 - z0, sections=CYL_SEGMENTS)
    m.apply_translation([cx, cy, (z0 + z1) / 2.0])
    return m


def box(x0, x1, y0, y1, z0, z1):
    m = trimesh.creation.box(extents=[x1 - x0, y1 - y0, z1 - z0])
    m.apply_translation([(x0 + x1) / 2.0, (y0 + y1) / 2.0, (z0 + z1) / 2.0])
    return m


def diff(a, b):
    return trimesh.boolean.difference([a, b], engine='manifold')


def union(a, b):
    return trimesh.boolean.union([a, b], engine='manifold')


EPS = 1.0   # overshoot so cuts break cleanly through faces


# ── Membrane mounts ────────────────────────────────────────────────────────
# Collars that guide the Game Boy Pocket D-pad and A/B buttons, pads that set
# how far the buttons stand proud (their flanges stop against them), and
# tapered posts that locate the membranes on the board. Original parametric
# geometry; the sizes are the fit dimensions the GBP parts need.
POST_Z0         = P['PCB_THICKNESS'] + P['POST_GAP']   # where every post stops, short of the board
MOUNT_Z0        = 4.35    # collar / rib bottom: the membrane's top surface
FLANGE_STOP_Z   = 7.15    # pad underside: where button flanges stop
POST_TIP_DIA    = 1.5     # membrane locating posts: diameter at the board
POST_ROOT_DIA   = 2.4     #                          diameter at the collar
POST_BIG_DIA    = 3.0     # the lower A/B post is straight and thicker
DPAD_COLLAR_ID  = 24.6    # D-pad flange guide
DPAD_COLLAR_W   = 1.5
DPAD_POSTS      = [(-11.49, 9.485), (11.09, -10.445)]   # from the D-pad centre
DPAD_POST_TAB   = 4.2     # tab that carries each post out to the collar
BTN_COLLAR_ID   = 9.8     # A/B flange guide (buttons are 9.75 mm)
BTN_COLLAR_W    = 1.4
AB_POST_TOP     = (27.82, 3.77)     # tapered post between the buttons, above
AB_POST_LOW     = (28.18, -6.29)    # straight post between them, below
AB_BRIDGE       = (25.5, 30.5, 2.6, 5.0)   # x0 x1 y0 y1: links the collars, carries the top post
AB_RIB_Y        = (-7.5, -5.1)             # rib along the bottom of both collars


def frustum(cx, cy, d0, d1, z0, z1):
    """Tapered post: diameter d0 at z0, d1 at z1."""
    m = trimesh.creation.cylinder(radius=1.0, height=1.0, sections=CYL_SEGMENTS)
    v = m.vertices.copy()
    top = v[:, 2] > 0
    r = np.where(top, d1 / 2.0, d0 / 2.0)
    v[:, 0] *= r
    v[:, 1] *= r
    v[:, 2] = np.where(top, z1, z0)
    v[:, 0] += cx
    v[:, 1] += cy
    return trimesh.Trimesh(v, m.faces, process=True)


def ring(cx, cy, id_, w, z0, z1):
    return diff(cyl(cx, cy, id_ + 2 * w, z0, z1), cyl(cx, cy, id_, z0 - EPS, z1 + EPS))


def build_mounts(top_inner):
    dx, dy = P['DPAD_CENTER']
    # D-pad: collar, flange-stop pad with the cross through it, two posts on tabs
    od = DPAD_COLLAR_ID + 2 * DPAD_COLLAR_W
    m = ring(dx, dy, DPAD_COLLAR_ID, DPAD_COLLAR_W, MOUNT_Z0, FLANGE_STOP_Z + 0.01)
    m = union(m, diff(cyl(dx, dy, od, FLANGE_STOP_Z, top_inner + 0.01),
                      prism(cross(dx, dy, P['DPAD_SPAN'] + P['DPAD_CUTOUT_CLEARANCE'],
                                  P['DPAD_ARM_W'] + P['DPAD_CUTOUT_CLEARANCE']),
                            FLANGE_STOP_Z - EPS, top_inner + EPS)))
    for ox, oy in DPAD_POSTS:
        px, py = dx + ox, dy + oy
        # tab from the collar wall out to the post, hanging from the face
        ang = math.atan2(oy, ox)
        r0 = DPAD_COLLAR_ID / 2.0
        r1 = math.hypot(ox, oy)
        mx, my = dx + math.cos(ang) * (r0 + r1) / 2.0, dy + math.sin(ang) * (r0 + r1) / 2.0
        tab = box(-(r1 - r0) / 2.0 - 0.5, (r1 - r0) / 2.0 + 0.5,
                  -DPAD_POST_TAB / 2.0, DPAD_POST_TAB / 2.0, MOUNT_Z0, top_inner + 0.01)
        tab.apply_transform(trimesh.transformations.rotation_matrix(ang, [0, 0, 1]))
        tab.apply_translation([mx, my, 0])
        m = union(m, tab)
        m = union(m, cyl(px, py, DPAD_POST_TAB, MOUNT_Z0, top_inner + 0.01))
        m = union(m, frustum(px, py, POST_TIP_DIA, POST_ROOT_DIA, POST_Z0, MOUNT_Z0 + 0.01))

    # A/B: a collar and flange-stop pad per button, a bridge and a rib between them
    hole = P['BTN_DIA'] + P['BUTTON_CUTOUT_CLEARANCE']
    for bx, by in (P['BTN_A'], P['BTN_B']):
        m = union(m, ring(bx, by, BTN_COLLAR_ID, BTN_COLLAR_W, MOUNT_Z0, FLANGE_STOP_Z + 0.01))
        m = union(m, diff(cyl(bx, by, BTN_COLLAR_ID + 2 * BTN_COLLAR_W, FLANGE_STOP_Z, top_inner + 0.01),
                          cyl(bx, by, hole, FLANGE_STOP_Z - EPS, top_inner + EPS)))
    ax, bx = P['BTN_A'][0], P['BTN_B'][0]
    x0, x1, y0, y1 = AB_BRIDGE
    web = union(box(x0, x1, y0, y1, MOUNT_Z0, top_inner + 0.01),
                box(bx, ax, AB_RIB_Y[0], AB_RIB_Y[1], MOUNT_Z0, top_inner + 0.01))
    for cx_, cy_ in (P['BTN_A'], P['BTN_B']):          # keep the button bores clear
        web = diff(web, cyl(cx_, cy_, BTN_COLLAR_ID, MOUNT_Z0 - EPS, top_inner + EPS))
    m = union(m, web)
    m = union(m, frustum(*AB_POST_TOP, POST_TIP_DIA, POST_ROOT_DIA, POST_Z0, MOUNT_Z0 + 0.01))
    m = union(m, cyl(*AB_POST_LOW, POST_BIG_DIA, POST_Z0, MOUNT_Z0 + 0.01))
    return m


def build_top():
    cx, cy = P['PCB_CENTER_X'], P['PCB_CENTER_Y']
    top_outer, top_inner = P['TOP_OUTER_Z'], P['TOP_INNER_Z']

    m = prism(stadium(cx, cy, P['OUTER_LENGTH'], P['OUTER_WIDTH']), 0, top_outer)
    m = diff(m, prism(stadium(cx, cy, P['INNER_LENGTH'], P['INNER_WIDTH']), -EPS, top_inner))

    # D-pad cross + A/B button holes, straight through the ceiling
    m = diff(m, prism(cross(P['DPAD_CENTER'][0], P['DPAD_CENTER'][1],
                            P['DPAD_SPAN'] + P['DPAD_CUTOUT_CLEARANCE'],
                            P['DPAD_ARM_W'] + P['DPAD_CUTOUT_CLEARANCE']), -EPS, top_outer + EPS))
    for b in (P['BTN_A'], P['BTN_B']):
        m = diff(m, cyl(b[0], b[1], P['BTN_DIA'] + P['BUTTON_CUTOUT_CLEARANCE'],
                        -EPS, top_outer + EPS))

    # micro-USB notch through the +Y (top) end wall
    yw = cy + P['OUTER_WIDTH'] / 2.0
    m = diff(m, box(P['USB_CENTER_X'] - P['USB_WIDTH'] / 2.0,
                    P['USB_CENTER_X'] + P['USB_WIDTH'] / 2.0,
                    yw - P['WALL_T'] - EPS, yw + EPS,
                    P['USB_Z_BOTTOM'], P['USB_Z_TOP']))

    # ...and the outer counterbore that lets the plug's overmold sink in
    usb_mid_z = (P['USB_Z_BOTTOM'] + P['USB_Z_TOP']) / 2.0
    m = diff(m, box(P['USB_CENTER_X'] - P['USB_CB_WIDTH'] / 2.0,
                    P['USB_CENTER_X'] + P['USB_CB_WIDTH'] / 2.0,
                    yw - P['USB_CB_DEPTH'], yw + EPS,
                    usb_mid_z - P['USB_CB_HEIGHT'] / 2.0,
                    usb_mid_z + P['USB_CB_HEIGHT'] / 2.0))

    # M2.5 pilot bosses down onto the PCB
    for (hx, hy) in P['MOUNT_HOLES']:
        m = union(m, cyl(hx, hy, P['BOSS_OD'], POST_Z0, top_inner))
    for (hx, hy) in P['MOUNT_HOLES']:
        m = diff(m, cyl(hx, hy, P['SCREW_PILOT_DIA'],
                        POST_Z0 - EPS,
                        POST_Z0 + P['SCREW_PILOT_DEPTH']))

    # Membrane mounts: original geometry, see build_mounts()
    m = union(m, build_mounts(top_inner))
    return m


def build_bottom():
    cx, cy = P['PCB_CENTER_X'], P['PCB_CENTER_Y']
    floor_z = -(P['WALL_T'] + P['STANDOFF_H'])

    m = prism(stadium(cx, cy, P['OUTER_LENGTH'], P['OUTER_WIDTH']), floor_z, 0)
    m = diff(m, prism(stadium(cx, cy, P['INNER_LENGTH'], P['INNER_WIDTH']),
                      -P['STANDOFF_H'], EPS))

    for (hx, hy) in P['MOUNT_HOLES']:
        m = union(m, cyl(hx, hy, P['BOSS_OD'], -P['STANDOFF_H'], 0))

    # magnet backing boss, then the blind pocket from outside
    m = union(m, cyl(P['MAGNET_CENTER'][0], P['MAGNET_CENTER'][1], P['MAGNET_BOSS_DIA'],
                     -P['STANDOFF_H'], -P['STANDOFF_H'] + P['MAGNET_BOSS_H']))
    for (hx, hy) in P['MOUNT_HOLES']:
        m = diff(m, cyl(hx, hy, P['SCREW_CLEARANCE_DIA'], floor_z - EPS, EPS))
    m = diff(m, cyl(P['MAGNET_CENTER'][0], P['MAGNET_CENTER'][1], P['MAGNET_DIA'],
                    floor_z - EPS, floor_z + P['MAGNET_DEPTH']))
    return m


def report(name, m, expect_z=None):
    b = m.bounds
    ok = 'watertight' if m.is_watertight else '*** NOT WATERTIGHT ***'
    print(f'  {name}: {ok}  X[{b[0][0]:.2f},{b[1][0]:.2f}] '
          f'Y[{b[0][1]:.2f},{b[1][1]:.2f}] Z[{b[0][2]:.2f},{b[1][2]:.2f}]  '
          f'vol={m.volume/1000:.2f}cm3  bodies={m.body_count}')
    if expect_z is not None and abs(b[1][2] - expect_z) > 1e-6:
        print(f'    WARNING: expected max Z {expect_z}')


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    print('params: TOP_OUTER_Z=%.3f  TOP_INNER_Z=%.3f  STANDOFF_H=%.2f'
          % (P['TOP_OUTER_Z'], P['TOP_INNER_Z'], P['STANDOFF_H']))

    print('\nTOP SHELL')
    top = build_top()
    report('top', top, expect_z=P['TOP_OUTER_Z'])
    top.export(os.path.join(OUT, 'glyphbox_top_shell.stl'))

    print('\nBOTTOM SHELL')
    bot = build_bottom()
    report('bottom', bot)
    bot.export(os.path.join(OUT, 'glyphbox_bottom_shell.stl'))

    # magnet pocket must be blind
    zc = -(P['WALL_T'] + P['STANDOFF_H']) + P['MAGNET_DEPTH'] + P['MAGNET_BACKING'] / 2.0
    solid = bot.contains(np.array([[P['MAGNET_CENTER'][0], P['MAGNET_CENTER'][1], zc]]))[0]
    print(f'\n  magnet backing present at Z={zc:.2f}: {solid}')

    print('\nwrote', OUT)
