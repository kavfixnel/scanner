"""Reads Spolia recordings and holds the geometry the other tools share.

Scene coordinates are Blender's: x right, y away from you, z up, in meters, with the floor at z = 0.
Camera coordinates are OpenCV's: x right, y down, z forward.
"""
import argparse, csv, json, os, sys
import numpy as np

# ARKit's world has y up. This turns it so that z is up.
Z_UP = np.array([[1., 0, 0], [0, 0, -1.], [0, 1., 0]])


def arguments(parser: argparse.ArgumentParser):
    """Parses what follows '--' on Blender's command line."""
    return parser.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])


# ---------------------------------------------------------------- geometry
def quaternion_matrix(q):
    """Rotation matrix of quaternions (..., 4) in x, y, z, w order."""
    q = np.asarray(q, float)
    x, y, z, w = np.moveaxis(q / np.linalg.norm(q, axis=-1, keepdims=True), -1, 0)
    return np.stack([np.stack([1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)], -1),
                     np.stack([2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)], -1),
                     np.stack([2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)], -1)], -2)


def turn_z(degrees):
    a = np.radians(degrees)
    return np.array([[np.cos(a), -np.sin(a), 0], [np.sin(a), np.cos(a), 0], [0, 0, 1.]])


def rays(width, height, fx, fy, cx, cy):
    """Direction of each pixel with z = 1, for intrinsics in pixels of an image of this size."""
    u, v = np.meshgrid(np.arange(width) + .5, np.arange(height) + .5)
    return np.stack([(u - cx) / fx, (v - cy) / fy, np.ones_like(u)], -1)


def depth_normals(points, max_step):
    """Unit normals of a (h, w, 3) grid of camera-space points, facing the camera.
    Zero at the border and where the depth jumps, because edges there are not real surfaces."""
    n = np.zeros_like(points)
    du = points[1:-1, 2:] - points[1:-1, :-2]
    dv = points[2:, 1:-1] - points[:-2, 1:-1]
    c = np.cross(du, dv)
    length = np.linalg.norm(c, axis=-1)
    z = points[1:-1, 1:-1, 2]
    ok = (length > 1e-12) & (np.abs(du[..., 2]) < max_step * z) & (np.abs(dv[..., 2]) < max_step * z)
    c = np.where(ok[..., None], c / np.maximum(length, 1e-12)[..., None], 0)
    c[(c * points[1:-1, 1:-1]).sum(-1) > 0] *= -1
    n[1:-1, 1:-1] = c
    return n


class Camera:
    """A pinhole camera placed in the scene."""
    def __init__(self, R, t, fx, fy, cx, cy, width, height):
        self.R, self.t = np.asarray(R, float), np.asarray(t, float)
        self.fx, self.fy, self.cx, self.cy = fx, fy, cx, cy
        self.width, self.height = int(width), int(height)

    def project(self, points):
        """Pixel u, v and depth of scene points (..., 3). Points behind the camera get a negative depth."""
        q = (np.asarray(points) - self.t) @ self.R
        z = q[..., 2]
        s = np.where(np.abs(z) < 1e-9, 1e-9, z)
        return self.fx * q[..., 0] / s + self.cx, self.fy * q[..., 1] / s + self.cy, z

    def scaled(self, width, height):
        a, b = width / self.width, height / self.height
        return Camera(self.R, self.t, self.fx * a, self.fy * b, self.cx * a, self.cy * b, width, height)

    def upright_turns(self):
        """Quarter turns counterclockwise (np.rot90) that bring the picture upright."""
        up = self.R.T @ [0, 0, 1.]          # up in camera axes: x right, y down
        return int(np.round(np.degrees(np.arctan2(up[0], -up[1])) / 90)) % 4


# ---------------------------------------------------------------- recordings
def read_table(path):
    """Reads one of Spolia's CSV files by its header. Empty fields become NaN."""
    with open(path, newline='') as f:
        rows = [r for r in csv.reader(f, skipinitialspace=True) if r]
    names = [n.strip() for n in rows[0]]
    data = np.array([[float(v) if v.strip() else np.nan for v in r] for r in rows[1:] if len(r) == len(names)], float)
    data = data.reshape(-1, len(names))
    return {n: data[:, i] for i, n in enumerate(names)}


class Recording:
    """A folder exported from Spolia."""
    def __init__(self, path):
        self.path = os.path.abspath(path)
        if not os.path.exists(self.file('odometry.csv')):
            raise SystemExit(f'{path} is not a Spolia recording: there is no odometry.csv')
        self.metadata = json.load(open(self.file('metadata.json'))) if os.path.exists(self.file('metadata.json')) else {}
        self.version = self.metadata.get('format_version', 1)
        o = read_table(self.file('odometry.csv'))
        if len(o['timestamp']) < 2:
            raise SystemExit('The recording is empty: odometry.csv has no frames')
        self.time = o['timestamp'] - o['timestamp'][0]
        self.start = o['timestamp'][0]
        self.frames = o['frame'].astype(int)
        self.t = np.stack([o[k] for k in 'xyz'], -1)
        self.R = quaternion_matrix(np.stack([o[k] for k in ('qx', 'qy', 'qz', 'qw')], -1))
        self.K = np.stack([o[k] for k in ('fx', 'fy', 'cx', 'cy')], -1)
        self.photos = None
        if os.path.exists(self.file('photos.csv')):
            p = read_table(self.file('photos.csv'))
            if len(p['timestamp']):
                self.photos = p

    def file(self, *names):
        return os.path.join(self.path, *names)

    def __len__(self):
        return len(self.time)

    def depth(self, i):
        """Depth in meters and confidence (0 to 2) of row i."""
        name = f'{self.frames[i]:06d}.png'
        d = read_image(self.file('depth', name), 'uint16')[..., 0].astype(np.float32) / 1000
        return d, read_image(self.file('confidence', name), 'uint8')[..., 0]

    def has_depth(self, i):
        name = f'{self.frames[i]:06d}.png'
        return os.path.exists(self.file('depth', name)) and os.path.exists(self.file('confidence', name))


def video_offset(rows, decoded):
    """The row of odometry.csv that the first decoded video frame belongs to.
    Recordings of format version 1 lose their first video frame in most decoders."""
    return 1 if decoded == rows - 1 else 0


# ---------------------------------------------------------------- images
def read_image(path, kind='uint8'):
    """Pixels as (h, w, channels), as stored: no color conversion and no turning."""
    import OpenImageIO as oiio
    f = oiio.ImageInput.open(path)
    if not f:
        raise OSError(f'Cannot read {path}: {oiio.geterror()}')
    a = f.read_image(kind); f.close()
    if a is None:
        raise OSError(f'Cannot read {path}')
    return a if a.ndim == 3 else a[..., None]


def write_image(path, pixels):
    import OpenImageIO as oiio
    a = np.ascontiguousarray(np.clip(pixels, 0, 255).astype(np.uint8))
    if a.ndim == 2:
        a = a[..., None]
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    f = oiio.ImageOutput.create(path)
    spec = oiio.ImageSpec(a.shape[1], a.shape[0], a.shape[2], 'uint8')
    spec.attribute('CompressionQuality', 93)
    if not f or not f.open(path, spec) or not f.write_image(a):
        raise OSError(f'Cannot write {path}: {oiio.geterror()}')
    f.close()


def shrink(pixels, width):
    """Averages whole blocks of pixels until the picture is about this wide."""
    k = max(1, round(pixels.shape[1] / width))
    h, w = pixels.shape[0] // k * k, pixels.shape[1] // k * k
    return pixels[:h, :w].reshape(h // k, k, w // k, k, -1).mean((1, 3))


FONT = {c: [int(x) for x in rows] for c, rows in {
    '0': '75557', '1': '26227', '2': '71747', '3': '71717', '4': '55711', '5': '74717', '6': '74757', '7': '71111', '8': '75757',
    '9': '75717', '-': '00700', '.': '00002', ':': '02020', 's': '03627', 'm': '05755', 'x': '05255', 'y': '05527', 'z': '07247',
    '=': '07070', ' ': '00000'}.items()}


def draw_text(im, x, y, text, color=(255, 255, 0), size=3):
    """Writes digits and a few letters into an (h, w, 3) picture, on a dark box so that it stays readable."""
    x, y = int(x), int(y)
    w, h = 4 * size * len(text) + size, 7 * size
    x, y = max(0, min(x, im.shape[1] - w)), max(0, min(y, im.shape[0] - h))
    im[y:y + h, x:x + w] = im[y:y + h, x:x + w] * .3
    for i, c in enumerate(text):
        for r, bits in enumerate(FONT.get(c, FONT['-'])):
            for b in range(3):
                if bits >> (2 - b) & 1:
                    px, py = x + size * (1 + 4 * i + b), y + size * (1 + r)
                    im[py:py + size, px:px + size] = color


def contact_sheet(pictures, labels, columns=5, cell=420):
    """One picture with all of them side by side, each with its label."""
    small = []
    for p, l in zip(pictures, labels):
        q = shrink(p, max(1, p.shape[1] * cell // max(p.shape[:2])))[:cell, :cell, :3]
        c = np.full((cell, cell, 3), 24.)
        c[:q.shape[0], :q.shape[1]] = q
        draw_text(c, 4, 4, l, size=4)
        small.append(c)
    while len(small) % columns:
        small.append(np.full((cell, cell, 3), 24.))
    return np.concatenate([np.concatenate(small[i:i + columns], 1) for i in range(0, len(small), columns)])


# ---------------------------------------------------------------- work folder
class Work:
    """The folder that prepare.py makes and the other tools read."""
    def __init__(self, path):
        self.path = os.path.abspath(path)
        if not os.path.exists(self.file('scan.json')):
            raise SystemExit(f'{path} has no scan.json. Run prepare first.')
        self.info = json.load(open(self.file('scan.json')))

    def file(self, *names):
        return os.path.join(self.path, *names)

    def cloud(self):
        """Points, colors (0 to 255), normals and the times (s) at which each point was first and last seen."""
        d = np.load(self.file('cloud.npz'))
        return d['points'].astype(float), d['colors'], d['normals'].astype(float), d['times']

    @property
    def images(self):
        return self.info['images']

    def camera(self, i):
        c = self.images[i]
        return Camera(c['R'], c['t'], c['fx'], c['fy'], c['cx'], c['cy'], c['width'], c['height'])

    def picture(self, i):
        f = self.images[i]['file']
        return read_image(f if os.path.isabs(f) else self.file(f))[..., :3]
