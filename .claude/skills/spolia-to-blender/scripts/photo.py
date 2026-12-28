"""Shows a picture upright, finds where in the scene something in it is, and cuts flat things out of it.

photo WORK 12 [--crop X0 Y0 X1 Y1] [--width 1400]        views/photo-12.jpg with a ruler in pixels
photo WORK 12 --at U,V [U,V ...]                         the scene position of these places, measured by the scan
photo WORK 12 --find X,Y,Z [...]                         the other way round: where in the picture a scene position is
photo WORK 12 --cut NAME --corners TL TR BR BL --shape W H [--size 700]
                                                         textures/NAME.png: a label, a lid, a box front, a book cover
photo WORK 12 --cut NAME --erase U,V,U,V,U,V ...         textures/NAME.png: the picture without what these outlines surround

A file from WORK/textures can stand in for the number: `photo WORK board.png --cut note --corners ...` cuts the note out
of a straightened whiteboard, and `--erase` then takes it off the board, so that the note becomes a thing of its own and
the board stays whole when somebody deletes it. --erase paints over with the colors around the outline, so it suits
plain surfaces. With both, --corners says what to keep.

All pixels are those of the upright picture at full size, which is what the ruler shows. --cut straightens four
corners into a rectangle of W x H meters (only the proportion matters). It is sharper than the texture tool and does
not depend on the pose, so use it for small things, and the texture tool for walls and floors.
"""
import argparse, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia
from texture import sample


def to_stored(u, v, turns, width, height):
    """Pixels of the upright picture to pixels of the stored one, whose size is width x height."""
    return [(u, v), (width - v, u), (width - u, height - v), (v, height - u)][turns % 4]


def to_upright(u, v, turns, width, height):
    return [(u, v), (v, width - u), (width - u, height - v), (height - v, u)][turns % 4]


def locate(camera, cloud, u, v, radius=6.):
    """The nearest scanned surface at a pixel of the stored picture, or None. radius is in thousandths of the width."""
    a, b, z = camera.project(cloud)
    near = (z > .2) & (np.hypot(a - u, b - v) < radius / 1000 * camera.width)
    if near.sum() < 2:
        return None
    front = np.sort(z[near])[:3].mean()
    return np.median(cloud[near][z[near] < front + .05], 0)


def homography(corners):
    """The 3 x 3 matrix that takes (0, 0), (1, 0), (1, 1), (0, 1) to these four corners."""
    A, b = [], []
    for (x, y), (u, v) in zip([(0, 0), (1, 0), (1, 1), (0, 1)], corners):
        A += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]; b += [u, v]
    return np.append(np.linalg.solve(np.array(A, float), np.array(b, float)), 1).reshape(3, 3)


def cut(picture, corners, width, height):
    """The rectangle between four corners (top left, top right, bottom right, bottom left) of a picture."""
    c = np.array(corners, float); e = np.roll(c, -1, 0) - c; turn = e[:, 0] * np.roll(e, -1, 0)[:, 1] - e[:, 1] * np.roll(e, -1, 0)[:, 0]
    if not (turn > 0).all():
        raise SystemExit('Give the corners in the order top left, top right, bottom right, bottom left')
    k = max(1, min(4, int(np.ceil(max(np.linalg.norm(c[1] - c[0]) / width, np.linalg.norm(c[3] - c[0]) / height)))))
    x, y = np.meshgrid((np.arange(width * k) + .5) / (width * k), (np.arange(height * k) + .5) / (height * k))
    q = np.stack([x, y, np.ones_like(x)], -1) @ homography(corners).T
    im = sample(picture, q[..., 0] / q[..., 2], q[..., 1] / q[..., 2])
    return im.reshape(height, k, width, k, 3).mean((1, 3))


def erase(picture, outlines):
    """The picture with each outline [(u, v), ...] filled by a smooth blend of the plain color around it."""
    im = np.array(picture, float); H, W = im.shape[:2]; yy, xx = np.mgrid[0:H, 0:W] + .5; masks = []
    for o in outlines:
        m = np.zeros((H, W), bool)
        for (a, b), (c, d) in zip(o, o[1:] + o[:1]):   # inside where a line to the right crosses the outline an odd number of times
            if b != d:
                m ^= ((b > yy) != (d > yy)) & (xx < (c - a) * (yy - b) / (d - b) + a)
        masks.append(m)
    gone = np.any(masks, 0)
    for o, m in zip(outlines, masks):
        o = np.array(o, float); (x0, y0), (x1, y1) = o.min(0), o.max(0); g = max(8, .12 * max(x1 - x0, y1 - y0))
        near = ~gone & (xx > x0 - g) & (xx < x1 + g) & (yy > y0 - g) & (yy < y1 + g)
        if near.sum() < 30 or not m.any():
            continue
        basis = lambda k: np.stack([np.ones(k.sum()), (xx[k] - x0) / g, (yy[k] - y0) / g], 1)
        A, v = basis(near), im[near]; w = np.ones(len(v))
        for _ in range(12):                            # writing and edges count less and less
            X = np.linalg.lstsq(A * w[:, None], v * w[:, None], rcond=None)[0]; off = np.abs(v - A @ X).sum(1); w = 1 / (off + .1 * np.median(off) + 1e-6)
        im[m] = np.clip(basis(m) @ X, v.min(0), v.max(0))
    return im


def ruler(im, x0, y0, scale):
    """Lines and numbers every so many pixels of the full picture."""
    step = next(s for s in (50, 100, 200, 250, 500, 1000) if s * scale >= 95)
    for x in range(-(-int(x0) // step) * step, int(x0 + im.shape[1] / scale), step):
        i = int((x - x0) * scale); im[:, i] = im[:, i] * .5 + [0, 90, 100]; spolia.draw_text(im, i + 2, 0, str(x), size=3)
    for y in range(-(-int(y0) // step) * step, int(y0 + im.shape[0] / scale), step):
        i = int((y - y0) * scale); im[i] = im[i] * .5 + [0, 90, 100]; spolia.draw_text(im, 0, i + 2, str(y), size=3)


def main():
    ap = argparse.ArgumentParser(prog='photo', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('number', metavar='12|FILE')
    ap.add_argument('--crop', nargs=4, type=float, metavar=('X0', 'Y0', 'X1', 'Y1')); ap.add_argument('--width', type=int, default=1400)
    ap.add_argument('--at', nargs='+', metavar='U,V'); ap.add_argument('--find', nargs='+', metavar='X,Y,Z')
    ap.add_argument('--cut', metavar='NAME'); ap.add_argument('--corners', nargs=4, metavar='U,V'); ap.add_argument('--shape', nargs=2, type=float, metavar=('W', 'H')); ap.add_argument('--size', type=int, default=700); ap.add_argument('--erase', nargs='+', metavar='U,V,...')
    a = ap.parse_args([' ' + x if x[:1] == '-' and x[1:2] in tuple('.0123456789') else x for x in sys.argv[sys.argv.index('--') + 1:]])
    w = spolia.Work(a.work); i = a.number; cam = None
    if i.isdigit():
        i = int(i)
        if i >= len(w.images):
            raise SystemExit(f'There is no picture {i}; there are {len(w.images)}, starting at 0')
        cam = w.camera(i); turns = cam.upright_turns(); size = (cam.width, cam.height); upright = lambda: np.rot90(w.picture(i), turns)
    else:
        f = w.file('textures', i)
        if not os.path.exists(f):
            raise SystemExit(f'There is no {f}')
        upright = lambda: spolia.read_image(f)[..., :3]; i = os.path.splitext(i)[0]
        if a.at or a.find:
            ap.error('--at and --find need the number of a picture')
    numbers = lambda t: [float(v) for v in t.split(',')]
    if a.at:
        cloud = w.cloud()[0]
        for t in a.at:
            p = locate(cam, cloud, *to_stored(*numbers(t), turns, *size))
            print(f'{t}: ' + ('nothing scanned there' if p is None else 'x {:.2f}  y {:.2f}  z {:.2f}'.format(*p)))
    elif a.find:
        for t in a.find:
            u, v, z = cam.project(numbers(t)); u, v = to_upright(u, v, turns, *size)
            print(f'{t}: ' + ('behind the camera' if z <= 0 else f'{u:.0f},{v:.0f}, {z:.2f} m away'))
    elif a.cut:
        im = upright()
        if a.erase:
            im = erase(im, [[tuple(p) for p in np.reshape(numbers(o), (-1, 2)).tolist()] for o in a.erase])
        if a.corners:
            if not a.shape:
                ap.error('--corners needs --shape')
            k = a.size / max(a.shape); im = cut(im, [numbers(c) for c in a.corners], max(2, round(a.shape[0] * k)), max(2, round(a.shape[1] * k)))
        elif not a.erase:
            ap.error('--cut needs --corners and --shape, or --erase')
        f = w.file('textures', a.cut + '.png'); spolia.write_image(f, im); print(f'{f} ({im.shape[1]} x {im.shape[0]})')
    else:
        im = upright(); x0, y0, x1, y1 = a.crop or (0, 0, im.shape[1], im.shape[0])
        x0, y0, x1, y1 = max(0, x0), max(0, y0), min(im.shape[1], x1), min(im.shape[0], y1)
        if x1 - x0 < 8 or y1 - y0 < 8:
            raise SystemExit(f'The crop is empty. The picture is {im.shape[1]} x {im.shape[0]}')
        k = min(1.5, a.width / (x1 - x0)); W, H = round((x1 - x0) * k), round((y1 - y0) * k)
        out = cut(im, [(x0, y0), (x1, y0), (x1, y1), (x0, y1)], W, H); ruler(out, x0, y0, k)
        f = w.file('views', f'photo-{i}.jpg'); spolia.write_image(f, out); print(f'{f}: {x0:.0f},{y0:.0f} to {x1:.0f},{y1:.0f}')


if __name__ == '__main__':
    main()
