"""Draws the point cloud as measured plans and elevations: a grid line every half meter, with its coordinate.

view WORK                       the standard set: plans at three heights and an elevation of each side
view WORK NAME --look down|up|north|south|east|west [--x A B] [--y A B] [--z A B] [--scale 200] [--by-time]

north looks along +y, east along +x. The limits choose which slice of the cloud is drawn, so a wall behind
furniture shows when the furniture is cut off. --by-time colors points by when they were seen (red first, then
yellow, green, blue, magenta): a wall that shows as two parallel lines in two colors means the position drifted.
"""
import argparse, math, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia

# across, up, depth (what is nearer to the viewer is drawn last): axis and sign
LOOK = dict(down=((0, 1), (1, 1), (2, 1)), up=((0, 1), (1, 1), (2, -1)), north=((0, 1), (2, 1), (1, -1)),
            south=((0, -1), (2, 1), (1, 1)), east=((1, -1), (2, 1), (0, -1)), west=((1, 1), (2, 1), (0, 1)))


def time_colors(times, end):
    h = np.clip(times / max(end, 1e-9), 0, .999) * 5
    k, f = h.astype(int), h % 1
    one, no = np.ones_like(f), np.zeros_like(f)
    table = [(one, f, no), (1 - f, one, no), (no, one, f), (no, 1 - f, one), (f, no, one)]
    return 40 + 215 * np.select([(k == i)[:, None] for i in range(5)], [np.stack(c, -1) for c in table])


def draw(points, colors, look, limits, scale, voxel=.02, step=.5):
    """The picture (h, w, 3) of the points within limits = [(x0, x1), (y0, y1), (z0, z1)]."""
    k = np.ones(len(points), bool)
    for a, (lo, hi) in enumerate(limits):
        k &= (points[:, a] >= lo) & (points[:, a] <= hi)
    p, c = points[k], colors[k].astype(float)
    if not len(p):
        raise SystemExit('There are no points in this slice')
    (ax, sx), (ay, sy), (az, sz) = LOOK[look]
    def span(axis, sign):
        lo, hi = np.percentile(p[:, axis], .2) - .1, np.percentile(p[:, axis], 99.8) + .1
        lo, hi = max(lo, limits[axis][0] - .05), min(hi, limits[axis][1] + .05)
        return (lo, hi) if sign > 0 else (-hi, -lo)
    u0, u1 = span(ax, sx); v0, v1 = span(ay, sy)
    w, h = int((u1 - u0) * scale) + 1, int((v1 - v0) * scale) + 1
    im = np.full((h, w, 3), 18.)
    o = np.argsort(p[:, az] * sz, kind='stable')
    u, v = ((p[o, ax] * sx - u0) * scale).astype(int), h - 1 - ((p[o, ay] * sy - v0) * scale).astype(int)
    c = np.minimum(255, c[o] * 1.25 + 20)
    s = max(1, math.ceil(voxel * scale * .8))
    for du in range(s):
        for dv in range(s):
            a, b = u + du, v + dv
            m = (a >= 0) & (a < w) & (b >= 0) & (b < h)
            im[b[m], a[m]] = c[m]
    size = 2 if scale < 260 else 3
    marks = []
    for q in np.arange(math.ceil(u0 / step), math.floor(u1 / step) + 1):
        x = int((q * step - u0) * scale); im[:, x] = im[:, x] * .5 + [0, 75, 85]; marks.append((x + 2, 0, q * step * sx))
    for q in np.arange(math.ceil(v0 / step), math.floor(v1 / step) + 1):
        y = h - 1 - int((q * step - v0) * scale); im[y] = im[y] * .5 + [0, 75, 85]; marks.append((0, y + 2, q * step * sy))
    for x, y, value in marks:
        spolia.draw_text(im, x, y, f'{value + 0:g}', size=size)
    spolia.draw_text(im, w, h, f'{"xyz"[ax]} {"xyz"[ay]}', (255, 160, 90), size)
    return im


def main():
    ap = argparse.ArgumentParser(prog='view', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('name', nargs='?')
    ap.add_argument('--look', choices=sorted(LOOK), default='down')
    for a in 'xyz':
        ap.add_argument('--' + a, nargs=2, type=float, metavar=('A', 'B'), default=(-math.inf, math.inf))
    ap.add_argument('--scale', type=float, help='pixels per meter')
    ap.add_argument('--by-time', action='store_true')
    a = spolia.arguments(ap)
    w = spolia.Work(a.work)
    p, c, n, t = w.cloud()
    if a.by_time:
        c = time_colors(t.mean(1), w.info['duration'])
    every = (-math.inf, math.inf)
    if a.name:
        jobs = [(a.name, a.look, [a.x, a.y, a.z])]
    else:
        lo, hi = np.percentile(p, 1, 0), np.percentile(p, 99, 0)
        mid = (lo + hi) / 2
        jobs = [('plan-low', 'down', [every, every, (.03, 1.)]), ('plan-mid', 'down', [every, every, (1., 2.)]), ('plan-floor', 'down', [every, every, (-.1, .06)]),
                ('north', 'north', [every, (mid[1], math.inf), every]), ('south', 'south', [every, (-math.inf, mid[1]), every]),
                ('east', 'east', [(mid[0], math.inf), every, every]), ('west', 'west', [(-math.inf, mid[0]), every, every])]
    for name, look, limits in jobs:
        k = np.all([(p[:, i] >= l[0]) & (p[:, i] <= l[1]) for i, l in enumerate(limits)], 0)
        if not k.any():
            print(f'{name}: nothing there'); continue
        size = np.ptp(np.percentile(p[k], [.2, 99.8], 0), axis=0)
        longest = max(size[LOOK[look][0][0]], size[LOOK[look][1][0]]) + .2
        im = draw(p, c, look, limits, a.scale or min(300, 1500 / longest), w.info['voxel'])
        f = w.file('views', name + '.png'); spolia.write_image(f, im); print(f'{f} ({im.shape[1]} x {im.shape[0]})')


if __name__ == '__main__':
    main()
