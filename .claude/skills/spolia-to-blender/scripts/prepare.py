"""Turns a Spolia recording into a clean, straightened point cloud and a set of posed pictures.

prepare RECORDING WORK [--skip 0-8,108-126] [--voxel 0.02] [--reach 4.5] [--floor M] [--turn DEG]

WORK gets cloud.npz and cloud.ply, scan.json (camera poses, planes, what was left out), images/ and sheet.jpg.
Read the printed report before modelling: it says where the phone lost its position.
"""
import argparse, json, os, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia
from spolia import Recording, Camera, Z_UP, turn_z, rays, depth_normals


# ---------------------------------------------------------------- drift
def find_jumps(time, positions, least=.025):
    """Moments at which the position moves much further in one frame than in the frames around it."""
    step = np.linalg.norm(np.diff(positions, axis=0), axis=1)
    dt = np.maximum(np.diff(time), 1e-6)
    out = []
    for i in range(len(step)):
        near = np.r_[step[max(0, i - 4):i] / dt[max(0, i - 4):i], step[i + 1:i + 5] / dt[i + 1:i + 5]]
        extra = step[i] - (np.median(near) if len(near) else 0) * dt[i]
        if extra > least:
            out.append((float(time[i + 1]), float(extra)))
    return out


def parse_spans(text):
    spans = []
    for part in filter(None, (text or '').split(',')):
        a, _, b = part.partition('-')
        try:
            a, b = float(a), float(b)
        except ValueError:
            raise SystemExit(f'--skip needs seconds such as 0-8,108-126, not {part!r}')
        if b <= a:
            raise SystemExit(f'--skip: {part} does not end after it starts')
        spans.append((a, b))
    return spans


def outside(time, spans):
    keep = np.ones(len(time), bool)
    for a, b in spans:
        keep &= ~((time >= a) & (time <= b))
    return keep


def compare_frames(a, b):
    """How far the surfaces seen by frame a lie from the same surfaces seen by frame b, in meters.
    A frame is (camera, scene points (h, w, 3), scene normals, valid)."""
    camera, points, normals, valid = b
    P, N = a[1][a[3]], a[2][a[3]]
    u, v, z = camera.project(P)
    k = (z > .3) & (u >= 1) & (v >= 1) & (u < camera.width - 1) & (v < camera.height - 1)
    ui, vi = u[k].astype(int), v[k].astype(int)
    q, n = points[vi, ui], normals[vi, ui]
    m = valid[vi, ui] & ((n * N[k]).sum(-1) > .85)             # the same side of the same surface
    d = np.abs(((q - P[k]) * n).sum(-1))[m]
    return d[d < .3]


def disagreement(times, frames, duration, blocks=20, least=60):
    """Median distance (m) between what each pair of time blocks saw, NaN where they saw nothing in common,
    and how many pairs of frames that is based on."""
    found = [[[] for _ in range(blocks)] for _ in range(blocks)]
    where = np.minimum((np.asarray(times) / max(duration, 1e-9) * blocks).astype(int), blocks - 1)
    def row(i):
        return [(i, j, compare_frames(frames[i], frames[j])) for j in range(i + 1, len(frames))]
    with ThreadPoolExecutor(8) as pool:
        for i, j, d in (x for r in pool.map(row, range(len(frames))) for x in r):
            if len(d) >= least:
                found[where[i]][where[j]].append(np.median(d))
    m, n = np.full((blocks, blocks), np.nan), np.zeros((blocks, blocks))
    for i in range(blocks):
        for j in range(i, blocks):
            if found[i][j]:
                m[i, j] = m[j, i] = np.median(found[i][j])
                n[i, j] = n[j, i] = len(found[i][j])
    return m, n


def weighted_median(values, weights):
    o = np.argsort(values)
    c = np.cumsum(np.asarray(weights, float)[o])
    return float(np.asarray(values)[o][np.searchsorted(c, c[-1] / 2)])


def suspicious_blocks(m, n, least=.04, evidence=6):
    """Blocks that disagree with most of the rest of the recording. The worst goes first, then the others are judged
    again without it, so that one bad stretch does not make good ones look bad."""
    m, n = m.copy(), n.copy()
    bad = []
    while True:
        score = np.full(len(m), np.nan)
        for i in range(len(m)):
            far = [j for j in range(len(m)) if abs(i - j) > 1 and np.isfinite(m[i, j])]
            if len(far) >= 2 and n[i, far].sum() >= evidence:
                score[i] = weighted_median(m[i, far], n[i, far])
        if not np.isfinite(score).any():
            return sorted(bad)
        i = int(np.nanargmax(score))
        if score[i] <= max(least, 2 * np.nanmedian(score)):
            return sorted(bad)
        bad.append(i); m[i, :] = m[:, i] = np.nan


# ---------------------------------------------------------------- straightening
def wall_turn(normals):
    """Degrees (-45 to 45) by which to turn the scene about z so that most walls follow the x and y axes."""
    n = normals[np.abs(normals[:, 2]) < .2]
    if len(n) < 50:
        return 0.
    a = np.degrees(np.arctan2(n[:, 1], n[:, 0])) % 90
    h = np.histogram(a, 180, (0, 90))[0].astype(float)
    h = sum(np.roll(h, s) for s in range(-2, 3))
    peak = (np.argmax(h) + .5) / 2
    off = (a - peak + 45) % 90 - 45
    t = -(peak + off[np.abs(off) < 3].mean())
    return float((t + 45) % 90 - 45)


def floor_height(points, normals):
    """Height of the lowest large surface that faces up."""
    z = points[normals[:, 2] > .9, 2]
    if len(z) < 50:
        return float(np.percentile(points[:, 2], 1))
    e = np.arange(z.min() - .03, z.max() + .05, .02)
    h = np.convolve(np.histogram(z, e)[0], [1, 1, 1], 'same')
    i = int(np.flatnonzero(h >= .25 * h.max())[0])
    while i + 1 < len(h) and h[i + 1] > h[i]:
        i += 1
    c = (e[i] + e[i + 1]) / 2
    return float(np.median(z[np.abs(z - c) < .03]))


def find_planes(points, normals, voxel, least_area=.4):
    """Flat surfaces along the axes: position, which way they face, extent and seen area."""
    out = []
    for axis in range(3):
        for sign in (-1, 1):
            k = normals[:, axis] * sign > .92
            p = points[k]
            if not len(p):
                continue
            e = np.arange(p[:, axis].min() - .05, p[:, axis].max() + .07, .02)
            h = np.convolve(np.histogram(p[:, axis], e)[0], [1, 1, 1], 'same').astype(float)
            while h.max() * voxel ** 2 > least_area:
                i = int(np.argmax(h))
                c = (e[i] + e[i + 1]) / 2
                q = p[np.abs(p[:, axis] - c) < .04]
                others = [a for a in range(3) if a != axis]
                cells = len(np.unique(np.floor(q[:, others] / voxel), axis=0))
                lo, hi = np.percentile(q, 1, 0), np.percentile(q, 99, 0)
                if cells * voxel ** 2 > least_area:
                    out.append(dict(axis='xyz'[axis], at=round(float(np.median(q[:, axis])), 3), faces='-+'[sign > 0] + 'xyz'[axis],
                                    area=round(cells * voxel ** 2, 2), **{'xyz'[a]: [round(float(lo[a]), 2), round(float(hi[a]), 2)] for a in others}))
                h[max(0, i - 3):i + 4] = 0
    return sorted(out, key=lambda p: -p['area'])


# ---------------------------------------------------------------- fusing
class Fuser:
    """Averages everything seen in the same small cube."""
    def __init__(self, voxel):
        self.voxel, self.parts = voxel, []

    @staticmethod
    def _merge(keys, sums, first, last):
        order = np.argsort(keys, kind='stable')
        keys = keys[order]
        starts = np.flatnonzero(np.r_[True, keys[1:] != keys[:-1]])
        return (keys[starts], np.add.reduceat(sums[order], starts), np.minimum.reduceat(first[order], starts), np.maximum.reduceat(last[order], starts))

    def add(self, points, normals, colors, time):
        if not len(points):
            return
        g = np.floor(points / self.voxel).astype(np.int64) + (1 << 20)
        keys = g[:, 0] << 42 | g[:, 1] << 21 | g[:, 2]
        t = np.full(len(points), time, np.float32)
        self.parts.append(self._merge(keys, np.concatenate([points, normals, colors, np.ones((len(points), 1))], 1), t, t))
        if len(self.parts) > 60:
            self.parts = [self._merge(*map(np.concatenate, zip(*self.parts)))]

    def result(self, least=4):
        """points, normals, colors, times of the cubes that were seen at least this often."""
        if not self.parts:
            raise SystemExit('No depth was usable. Try --confidence 1 or a larger --reach.')
        _, s, first, last = self._merge(*map(np.concatenate, zip(*self.parts)))
        k = s[:, 9] >= least
        s, first, last = s[k], first[k], last[k]
        n = s[:, 3:6] / np.maximum(np.linalg.norm(s[:, 3:6], axis=1, keepdims=True), 1e-9)
        return s[:, :3] / s[:, 9:], n, s[:, 6:9] / s[:, 9:], np.stack([first, last], 1)


def write_ply(path, points, colors):
    a = np.empty(len(points), [('p', '<f4', 3), ('c', 'u1', 3)])
    a['p'], a['c'] = points, np.clip(colors, 0, 255)
    with open(path, 'wb') as f:
        f.write(('ply\nformat binary_little_endian 1.0\nelement vertex %d\n' % len(a) + ''.join(f'property float {k}\n' for k in 'xyz')
                 + ''.join(f'property uchar {k}\n' for k in ('red', 'green', 'blue')) + 'end_header\n').encode())
        f.write(a.tobytes())


# ---------------------------------------------------------------- video
def ffmpeg():
    f = shutil.which('ffmpeg') or next((p for p in ('/opt/homebrew/bin/ffmpeg', '/usr/local/bin/ffmpeg') if os.path.exists(p)), None)
    if not f:
        raise SystemExit('FFmpeg was not found. It is needed to read the video.')
    return f


def read_colors(recording, rows, width, height):
    """Small color pictures for these rows of odometry.csv, as {row: (h, w, 3)}, and the offset of the video."""
    cmd = [ffmpeg(), '-v', 'error', '-hwaccel', 'auto', '-i', recording.file('rgb.mp4'), '-vf', f'scale={width}:{height}:flags=area',
           '-fps_mode', 'passthrough', '-pix_fmt', 'rgb24', '-f', 'rawvideo', 'pipe:1']
    wanted = set(int(r) for r in rows)
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    size, n, kept = width * height * 3, 0, {}
    while True:
        b = p.stdout.read(size)
        if len(b) < size:
            break
        if n in wanted or n + 1 in wanted:          # the offset is only known at the end
            kept[n] = np.frombuffer(b, np.uint8).reshape(height, width, 3)
        n += 1
    if p.wait() or not n:
        raise SystemExit('FFmpeg could not read rgb.mp4')
    offset = spolia.video_offset(len(recording), n)
    if n + offset != len(recording):
        print(f'WARNING: the video has {n} frames, odometry.csv has {len(recording)} rows. Colors may be shifted.')
    return {r: kept[r - offset] for r in wanted if r - offset in kept}, offset


def extract_frames(recording, rows, offset, folder):
    """Full size pictures of these rows, for recordings without photos."""
    rows = [r for r in rows if r >= offset]
    pick = '+'.join(f'eq(n\\,{r - offset})' for r in rows)
    subprocess.run([ffmpeg(), '-v', 'error', '-y', '-hwaccel', 'auto', '-i', recording.file('rgb.mp4'), '-vf', f"select='{pick}'",
                    '-fps_mode', 'passthrough', '-q:v', '3', os.path.join(folder, 'frame-%04d.jpg')], check=True)
    return rows


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(prog='prepare', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('recording'); ap.add_argument('work')
    ap.add_argument('--skip', default='', help='seconds to leave out of the point cloud, such as 0-8,108-126')
    ap.add_argument('--voxel', type=float, default=.02, help='point spacing in meters')
    ap.add_argument('--reach', type=float, default=4.5, help='ignore depth beyond this many meters')
    ap.add_argument('--confidence', type=int, default=2, choices=(0, 1, 2), help='least confidence')
    ap.add_argument('--rate', type=float, default=5, help='depth maps to use per second')
    ap.add_argument('--floor', type=float, help='floor height in unshifted scene coordinates, if the automatic one is wrong')
    ap.add_argument('--turn', type=float, help='degrees to turn the scene about z, instead of following the walls')
    a = ap.parse_args(sys.argv[sys.argv.index('--') + 1:])
    r = Recording(a.recording)
    os.makedirs(a.work, exist_ok=True)
    spans = parse_spans(a.skip)
    duration = float(r.time[-1])
    print(f'Recording: format version {r.version}, {len(r)} frames, {duration:.0f} s, photos: {len(r.photos["timestamp"]) if r.photos else 0}')

    R, t = Z_UP @ r.R, r.t @ Z_UP.T                    # z up, not yet turned or shifted
    pick = np.unique(np.searchsorted(r.time, np.arange(0, duration + 1e-9, 1 / a.rate)).clip(0, len(r) - 1))
    pick = [i for i in pick if r.has_depth(i)]
    with ThreadPoolExecutor(8) as pool:
        depth = dict(zip(pick, pool.map(r.depth, pick)))
    if not depth:
        raise SystemExit('The recording has no depth maps')
    h, w = depth[pick[0]][0].shape
    colors, offset = read_colors(r, pick, w, h)
    if r.version >= 2 and offset:
        print('WARNING: the first video frame is missing, which format version 2 should not have')
    vh = r.metadata.get('video_size', {}).get('height') or probe_height(r)
    s = h / vh                                         # the intrinsics are in pixels of the video

    def unproject(i):
        d, c = depth[i]
        fx, fy, cx, cy = r.K[i] * s
        p = rays(w, h, fx, fy, cx, cy) * d[..., None]
        n = depth_normals(p, .05)
        ok = (c >= a.confidence) & (d > .25) & (d < a.reach) & (np.abs(n).sum(-1) > 0)
        return p @ R[i].T + t[i], n @ R[i].T, ok

    # ---- where did the phone lose its position?
    jumps = find_jumps(r.time, t)
    for at, by in jumps:
        print(f'JUMP: the position jumps by {by * 100:.0f} cm at {at:.1f} s')
    keep = outside(r.time, spans)
    test = [i for i in pick if keep[i]]
    test = test[::max(1, -(-len(test) // 300))]
    frames = []
    for i in test:
        p, n, ok = unproject(i)
        m = 2 if w >= 256 else 1
        cam = Camera(R[i], t[i], *(r.K[i] * s / m), w // m, h // m)
        frames.append((cam, p[::m, ::m][:h // m, :w // m], n[::m, ::m][:h // m, :w // m], (ok & (depth[i][0] < 3.5))[::m, ::m][:h // m, :w // m]))
    m, n = disagreement(r.time[test], frames, duration, int(np.clip(duration / 5, 6, 60)))
    far = [m[i, j] for i in range(len(m)) for j in range(i + 2, len(m)) if np.isfinite(m[i, j])]
    if far:
        print(f'DRIFT: the same surfaces seen at different times are typically {np.median(far) * 100:.1f} cm apart, at worst {max(far) * 100:.1f} cm')
    bad = suspicious_blocks(m, n)
    if bad:
        size = duration / len(m)
        merged = []
        for b in bad:
            if merged and abs(merged[-1][1] - b * size) < 1e-6:
                merged[-1][1] = (b + 1) * size
            else:
                merged.append([b * size, (b + 1) * size])
        # a stretch that ends near a jump really ends at the jump
        merged = [(x, next((j - .01 for j, _ in jumps if abs(j - y) < size), y)) for x, y in merged]
        print('SUGGESTION: these seconds may not fit the rest. Look at them with view --by-time, then try --skip ' + ','.join(f'{x:.1f}-{y:.2f}' for x, y in merged))
    del frames

    # ---- fuse
    fuser = Fuser(a.voxel)
    for i in pick:
        if keep[i] and i in colors:
            p, n, ok = unproject(i)
            fuser.add(p[ok], n[ok], colors[i][ok].astype(float), r.time[i])
    points, normals, rgb, times = fuser.result()

    # ---- straighten: walls along the axes, the largest wall at the back, floor at zero
    turn = a.turn
    if turn is None:
        turn = wall_turn(normals)
        q, n = points @ turn_z(turn).T, normals @ turn_z(turn).T
        walls = [p for p in find_planes(q, n, a.voxel) if p['axis'] != 'z']
        if walls:
            turn += {'-y': 0, '-x': 90, '+y': 180, '+x': -90}[walls[0]['faces']]
    T = turn_z(turn)
    points, normals = points @ T.T, normals @ T.T
    floor = floor_height(points, normals) if a.floor is None else a.floor
    points[:, 2] -= floor
    R, t = T @ R, t @ T.T - [0, 0, floor]
    planes = find_planes(points, normals, a.voxel)

    # ---- posed pictures: the photos, or frames of the video if there are none
    images = []
    if r.photos:
        p = r.photos
        pr = T @ Z_UP @ spolia.quaternion_matrix(np.stack([p[k] for k in ('qx', 'qy', 'qz', 'qw')], -1))
        pt = np.stack([p[k] for k in 'xyz'], -1) @ Z_UP.T @ T.T - [0, 0, floor]
        for i in range(len(p['timestamp'])):
            f = r.file('photos', f'{int(p["photo"][i]):06d}.jpg')
            if os.path.exists(f):
                images.append(dict(file=f, time=float(p['timestamp'][i] - r.start), R=pr[i].tolist(), t=pt[i].tolist(),
                                   **{k: float(p[k][i]) for k in ('fx', 'fy', 'cx', 'cy')}, width=int(p['width'][i]), height=int(p['height'][i])))
    if not images:
        folder = os.path.join(a.work, 'images'); os.makedirs(folder, exist_ok=True)
        rows = []
        for x in np.arange(0, duration + 1e-9, max(2, duration / 100)):     # the sharpest frame of each interval
            near = [i for i in colors if x <= r.time[i] < x + max(2, duration / 100)]
            if near:
                rows.append(max(near, key=lambda i: np.abs(np.diff(colors[i].astype(float).mean(-1), axis=1)).mean()))
        rows = extract_frames(r, sorted(rows), offset, folder)
        for k, i in enumerate(rows):
            f = f'images/frame-{k + 1:04d}.jpg'
            hh, ww = spolia.read_image(os.path.join(a.work, f)).shape[:2]
            images.append(dict(file=f, time=float(r.time[i]), R=R[i].tolist(), t=t[i].tolist(), **dict(zip(('fx', 'fy', 'cx', 'cy'), map(float, r.K[i]))), width=ww, height=hh))
    for im in images:
        im['skipped'] = bool(not outside(np.array([im['time']]), spans)[0])

    np.savez(os.path.join(a.work, 'cloud.npz'), points=points.astype(np.float32), normals=normals.astype(np.float32), colors=np.clip(rgb, 0, 255).astype(np.uint8), times=times)
    write_ply(os.path.join(a.work, 'cloud.ply'), points, rgb)
    json.dump(dict(recording=r.path, version=r.version, duration=duration, skip=spans, voxel=a.voxel, turn=turn, floor=floor, planes=planes, images=images),
              open(os.path.join(a.work, 'scan.json'), 'w'), indent=1)
    work = spolia.Work(a.work)
    n = len(images); shown = sorted(set(np.linspace(0, n - 1, min(n, 40)).round().astype(int)))
    def small(i):
        return spolia.shrink(np.rot90(work.picture(i), work.camera(i).upright_turns()), 420)
    with ThreadPoolExecutor(8) as pool:
        spolia.write_image(work.file('sheet.jpg'), spolia.contact_sheet(list(pool.map(small, shown)), [str(i) for i in shown]))

    lo, hi = np.percentile(points, .5, 0), np.percentile(points, 99.5, 0)
    print(f'Cloud: {len(points)} points, x {lo[0]:.2f} to {hi[0]:.2f}, y {lo[1]:.2f} to {hi[1]:.2f}, z {lo[2]:.2f} to {hi[2]:.2f} m (turned {turn:.1f} degrees)')
    print('Flat surfaces, largest first (m):')
    for p in planes[:24]:
        print(f"  {p['axis']} = {p['at']:6.2f} facing {p['faces']}  " + '  '.join(f'{k} {p[k][0]:.2f} to {p[k][1]:.2f}' for k in 'xyz' if k in p) + f"  {p['area']:.1f} m2 seen")
    print(f'Wrote {work.path}: cloud.npz, cloud.ply, scan.json, sheet.jpg ({n} pictures)')


def probe_height(recording):
    p = subprocess.run([ffmpeg(), '-hide_banner', '-i', recording.file('rgb.mp4')], capture_output=True, text=True)
    import re
    m = re.search(r'Video:.*?\b(\d{3,5})x(\d{3,5})\b', p.stderr)
    if not m:
        raise SystemExit('Cannot tell the size of rgb.mp4')
    return int(m.group(2))


if __name__ == '__main__':
    main()
