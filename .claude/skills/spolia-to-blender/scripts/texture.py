"""Pulls a straightened picture of a flat surface out of the photos: a rug, a painting, tiles, a facade.

texture WORK NAME --corners TL TR BL [--size 1500] [--images 3,7] [--tolerance 0.1] [--even]

Corners are x,y,z in scene coordinates, as seen when looking at the surface: top left, top right, bottom left.
For a floor, "top" is wherever you want the top of the picture. What stands in front of the surface is left out if
another picture shows the place behind it; what no picture shows is filled in smoothly and reported.
--even removes slow changes in brightness, such as lamp light on a wall. Writes textures/NAME.png.
"""
import argparse, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia


def sample(picture, u, v):
    """Bilinear colors at pixel positions, where (0.5, 0.5) is the middle of the first pixel."""
    h, w = picture.shape[:2]
    u, v = np.clip(u - .5, 0, w - 1.001), np.clip(v - .5, 0, h - 1.001)
    x, y = u.astype(int), v.astype(int)
    fx, fy = (u - x)[..., None].astype(np.float32), (v - y)[..., None].astype(np.float32)
    p = picture.astype(np.float32)
    return (p[y, x] * (1 - fx) + p[y, x + 1] * fx) * (1 - fy) + (p[y + 1, x] * (1 - fx) + p[y + 1, x + 1] * fx) * fy


def nearest_depth(camera, cloud, cells=160):
    """Coarse picture of how far away the nearest of these points is, and its camera. Each point also covers the cells
    around it, because a scanned object is full of small holes that the surface behind it would shine through."""
    small = camera.scaled(cells, max(1, round(cells * camera.height / camera.width)))
    u, v, z = small.project(cloud)
    k = (z > .1) & (u >= 0) & (v >= 0) & (u < small.width) & (v < small.height)
    d = np.full((small.height, small.width), np.inf)
    np.minimum.at(d, (v[k].astype(int), u[k].astype(int)), z[k])
    q = np.pad(d, 1, constant_values=np.inf)
    return np.min([q[1 + i:q.shape[0] - 1 + i, 1 + j:q.shape[1] - 1 + j] for i in (-1, 0, 1) for j in (-1, 0, 1)], 0), small


def fill_holes(im, seen):
    """Fills unseen pixels from their surroundings, coarse to fine."""
    if seen.all() or not seen.any():
        return im
    h, w = seen.shape
    if min(h, w) < 2:
        return np.where(seen[..., None], im, im[seen].mean(0))
    ph, pw = h + h % 2, w + w % 2
    m = np.pad(seen.astype(np.float32), ((0, ph - h), (0, pw - w)))
    q = np.pad(im * seen[..., None], ((0, ph - h), (0, pw - w), (0, 0)))
    ms = m.reshape(ph // 2, 2, pw // 2, 2).sum((1, 3))
    qs = q.reshape(ph // 2, 2, pw // 2, 2, 3).sum((1, 3)) / np.maximum(ms, 1e-6)[..., None]
    low = fill_holes(qs, ms > 0)
    y, x = np.mgrid[0:h, 0:w]
    return np.where(seen[..., None], im, sample(low, (x + .5) / 2, (y + .5) / 2) if min(low.shape[:2]) > 1 else low[y // 2, x // 2])


def even_light(im):
    """Divides by a very blurred copy, so that only the pattern stays."""
    k = max(1, max(im.shape[:2]) // 12)
    small = spolia.shrink(im, 12)
    y, x = np.mgrid[0:im.shape[0], 0:im.shape[1]]
    if min(small.shape[:2]) < 2:
        return im
    slow = sample(small, (x + .5) / im.shape[1] * small.shape[1], (y + .5) / im.shape[0] * small.shape[0])
    return im * im.mean((0, 1)) / np.maximum(slow, 8)


def match_brightness(samples):
    """A factor per picture and color channel that makes overlapping pictures agree. samples = [(mask, colors)] on the
    same few places of the surface. Phones change their exposure all the time, which would show as hard seams."""
    n = len(samples); gains = np.zeros((n, 3))
    if n < 2:
        return np.exp(gains)
    logs = [np.log(np.maximum(c, 4)) for _, c in samples]
    A, B = np.eye(n) * 1e-3, np.zeros((n, 3))
    for i in range(n):
        for j in range(i + 1, n):
            k = samples[i][0] & samples[j][0]
            if k.sum() >= 12:
                d = np.median(logs[j][k] - logs[i][k], 0); w = k.mean()
                A[i, i] += w; A[j, j] += w; A[i, j] -= w; A[j, i] -= w; B[i] += w * d; B[j] -= w * d
    gains = np.linalg.solve(A, B)
    return np.exp(gains - gains.mean(0)).clip(.4, 2.5)


def rectify(corners, cameras, picture_of, cloud, size=1500, tolerance=.1):
    """The surface as a picture, which pixels were seen, and the pictures used. cameras is {index: Camera}."""
    tl, tr, bl = (np.asarray(c, float) for c in corners)
    right, down = tr - tl, bl - tl
    W, H = np.linalg.norm(right), np.linalg.norm(down)
    if min(W, H) < 1e-6 or abs(right @ down) > .05 * W * H:
        raise SystemExit('The corners must form a right angle at the top left')
    s = size / max(W, H)
    w, h = max(2, round(W * s)), max(2, round(H * s))
    normal = np.cross(right / W, -down / H)            # towards the viewer
    a, b = np.meshgrid((np.arange(w) + .5) / w, (np.arange(h) + .5) / h)
    in_front = cloud[(cloud - tl) @ normal > tolerance]
    P = tl + a[..., None] * right + b[..., None] * down
    total, weight, best, used = np.zeros((h, w, 3), np.float32), np.zeros((h, w), np.float32), np.zeros((h, w), np.float32), []
    layers = []
    for i, cam in cameras.items():
        u, v, z = cam.project(P)
        ok = (z > .2) & (u > 4) & (v > 4) & (u < cam.width - 4) & (v < cam.height - 4)
        if ok.mean() < .01:
            continue
        d, small = nearest_depth(cam, in_front)
        su, sv, _ = small.project(P)
        ok &= z < d[np.clip(sv, 0, small.height - 1).astype(int), np.clip(su, 0, small.width - 1).astype(int)]
        to = cam.t - P
        far = np.linalg.norm(to, axis=-1)
        facing = (to @ normal) / far
        ok &= facing > .2
        if ok.mean() < .01:
            continue
        g = np.where(ok, facing / far ** 2, 0).astype(np.float32)
        layers.append((i, g)); best = np.maximum(best, g)
    layers = [(i, np.where(g > 0, (g / np.maximum(best, 1e-12)) ** 12, 0), g > 0) for i, g in layers]   # mostly the best picture, with soft seams
    layers = [l for l in layers if l[1].max() >= .5]
    step = max(1, max(w, h) // 60); colors = {}
    for i, g, ok in layers:
        u, v, _ = cameras[i].project(P); colors[i] = sample(picture_of(i), u, v)
    gains = match_brightness([(ok[::step, ::step], colors[i][::step, ::step]) for i, _, ok in layers])
    for (i, g, _), gain in zip(layers, gains):
        total += g[..., None] * colors.pop(i) * gain.astype(np.float32); weight += g; used.append(i)
    seen = weight > 0
    return total / np.maximum(weight, 1e-9)[..., None], seen, used


def main():
    ap = argparse.ArgumentParser(prog='texture', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('name')
    ap.add_argument('--corners', nargs=3, required=True, metavar=('TL', 'TR', 'BL'))
    ap.add_argument('--size', type=int, default=1500, help='pixels of the longer side')
    ap.add_argument('--images', help='use only these pictures, by their number in sheet.jpg')
    ap.add_argument('--tolerance', type=float, default=.1, help='how far (m) something may stand out from the surface and still belong to it')
    ap.add_argument('--even', action='store_true')
    argv = sys.argv[sys.argv.index('--') + 1:]
    # "-1,2,0" looks like an option to argparse, so give such values a leading space
    a = ap.parse_args([' ' + x if x[:1] == '-' and x[1:2] in tuple('.0123456789') else x for x in argv])
    w = spolia.Work(a.work)
    corners = [[float(v) for v in c.split(',')] for c in a.corners]
    wanted = [int(i) for i in a.images.split(',')] if a.images else [i for i, m in enumerate(w.images) if not m['skipped']]
    points = w.cloud()[0]
    im, seen, used = rectify(corners, {i: w.camera(i) for i in wanted}, w.picture, points, a.size, a.tolerance)
    if not used:
        raise SystemExit('No picture shows this surface. Check the corners (is it seen from the other side?) or raise --tolerance.')
    im = fill_holes(im, seen)
    if a.even:
        im = even_light(im)
    f = w.file('textures', a.name + '.png'); spolia.write_image(f, im)
    print(f'{f} ({im.shape[1]} x {im.shape[0]}), {seen.mean() * 100:.0f}% seen, from pictures {used}')


if __name__ == '__main__':
    main()
