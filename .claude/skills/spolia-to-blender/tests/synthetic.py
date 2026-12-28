"""Makes a small recording in Spolia's format, of an invented room whose measurements are known.

The room is 4 x 3 x 2.4 m. Its largest unbroken wall is at y = 3 and carries a red picture with a green lower right
quarter. A cabinet stands against the wall at y = 0. The phone turns around in the middle, held upright.
"""
import contextlib, io, json, os, subprocess, sys
import numpy as np
from mathutils import Matrix
import prepare, spolia

ROOM = np.array([4., 3., 2.4])
CABINET = (np.array([1., 0, 0]), np.array([3., .6, 1.]))
PICTURE = dict(x=(1.5, 2.5), z=(1.0, 1.6))                       # on the wall y = 3
RED, GREEN, WALL, FLOOR, CEILING, WOOD = (200, 40, 40), (40, 180, 60), (205, 200, 190), (120, 100, 80), (235, 235, 235), (90, 60, 30)
YAW, OFFSET = 25., np.array([1.3, -.7, -1.4])                    # how ARKit's world lies relative to the room


def trace(origin, directions):
    """Distance along each ray (in units of its direction), color and normal of what it hits."""
    d = np.where(np.abs(directions) < 1e-9, 1e-9, directions)
    s = np.max(np.stack([(0 - origin) / d, (ROOM - origin) / d]), 0)
    axis = s.argmin(-1); t = s.min(-1)
    p = origin + t[..., None] * d
    color = np.empty(p.shape); color[:] = WALL
    color[(axis == 2) & (d[..., 2] < 0)] = FLOOR; color[(axis == 2) & (d[..., 2] > 0)] = CEILING
    back = (axis == 1) & (d[..., 1] > 0)
    inside = back & (p[..., 0] > PICTURE['x'][0]) & (p[..., 0] < PICTURE['x'][1]) & (p[..., 2] > PICTURE['z'][0]) & (p[..., 2] < PICTURE['z'][1])
    color[inside] = RED; color[inside & (p[..., 0] > 2.) & (p[..., 2] < 1.3)] = GREEN
    a, b = (CABINET[0] - origin) / d, (CABINET[1] - origin) / d
    near, far = np.minimum(a, b).max(-1), np.maximum(a, b).min(-1)
    hit = (near < far) & (near > 0) & (near < t)
    color[hit] = WOOD
    return np.where(hit, near, t), color


def pose(yaw, pitch, at):
    """Camera to room rotation for a phone held upright, whose sensor therefore lies on its side."""
    y, p = np.radians(yaw), np.radians(pitch)
    z = np.array([np.cos(y) * np.cos(p), np.sin(y) * np.cos(p), np.sin(p)])
    down = np.array([0, 0, -1.]) + z * z[2]; x = down / np.linalg.norm(down)
    return np.stack([x, np.cross(z, x), z], 1), np.asarray(at, float)


def to_world(R, t):
    """From the room to ARKit's coordinates, with y up."""
    turn = spolia.turn_z(YAW)
    return spolia.Z_UP.T @ turn @ R, spolia.Z_UP.T @ (turn @ t + OFFSET)


def write_png16(path, a):
    import OpenImageIO as oiio
    f = oiio.ImageOutput.create(path); f.open(path, oiio.ImageSpec(a.shape[1], a.shape[0], 1, 'uint16')); f.write_image(np.ascontiguousarray(a[..., None].astype(np.uint16))); f.close()


def make(folder, version=2, photos=True, jump=None, seconds=12, fps=10):
    """Writes the recording. jump = (from, to, meters) shifts the reported position during these seconds."""
    for d in ('depth', 'confidence') + (('photos',) if photos else ()):
        os.makedirs(os.path.join(folder, d), exist_ok=True)
    n, (w, h), (W, H) = seconds * fps, (128, 96), (640, 480)
    f = 440.; K = (f, f, W / 2 + 3, H / 2 - 2)                   # in pixels of the video
    k = w / W; rays = spolia.rays(w, h, f * k, f * k, K[2] * k, K[3] * k); big = spolia.rays(W // 2, H // 2, f / 2, f / 2, K[2] / 2, K[3] / 2)
    rows, shots, video = ['timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, distortion_center_x, distortion_center_y'], ['timestamp, photo, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, width, height'], []
    for i in range(n):
        a = i / n
        R, t = pose(90 + 720 * a, -14 + 22 * np.sin(9 * a), (2 + .35 * np.cos(6 * a), 1.75 + .25 * np.sin(6 * a), 1.4))
        Rw, tw = to_world(R, t)
        if jump and jump[0] <= i / fps < jump[1]:
            tw = tw + [jump[2], 0, 0]
        q = Matrix(Rw.tolist()).to_quaternion(); pose_text = ', '.join(f'{v:.7f}' for v in (*tw, q.x, q.y, q.z, q.w)); time = f'{5000 + i / fps:.4f}'
        rows.append(f'{time}, {i:06d}, {pose_text}, ' + ', '.join(map(str, K)) + ', , ')
        z, color = trace(t, rays @ R.T)
        write_png16(os.path.join(folder, 'depth', f'{i:06d}.png'), np.round(z * 1000))
        c = np.full((h, w), 2, np.uint8); c[:4] = 0
        spolia.write_image(os.path.join(folder, 'confidence', f'{i:06d}.png'), c)
        picture = trace(t, big @ R.T)[1].astype(np.uint8)
        video.append(picture)
        if photos and i % 3 == 0:
            m = len(shots) - 1
            spolia.write_image(os.path.join(folder, 'photos', f'{m:06d}.jpg'), picture.repeat(2, 0).repeat(2, 1))
            shots.append(f'{time}, {m:06d}, {pose_text}, ' + ', '.join(map(str, K)) + f', {W}, {H}')
    if version == 1:
        video = video[1:]                                        # such recordings lose their first video frame
    subprocess.run([prepare.ffmpeg(), '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{W // 2}x{H // 2}', '-r', str(fps), '-i', '-', '-vf', f'scale={W}:{H}',
                    '-c:v', 'mpeg4', '-q:v', '2', os.path.join(folder, 'rgb.mp4')], input=np.stack(video).tobytes(), check=True)
    open(os.path.join(folder, 'odometry.csv'), 'w').write('\n'.join(rows) + '\n')
    if photos:
        open(os.path.join(folder, 'photos.csv'), 'w').write('\n'.join(shots) + '\n')
    if version > 1:
        json.dump(dict(format_version=version, video_size=dict(width=W, height=H)), open(os.path.join(folder, 'metadata.json'), 'w'))
    return folder


def expected(points):
    """Where points of the room should end up in the straightened scene."""
    return np.asarray(points, float) + np.r_[(spolia.turn_z(-YAW) @ OFFSET)[:2], 0]


def run(module, *arguments):
    """Calls a tool the way Blender's command line does and returns what it printed."""
    old, out = sys.argv, io.StringIO()
    sys.argv = ['blender', '--'] + [str(a) for a in arguments]
    try:
        with contextlib.redirect_stdout(out):
            module.main()
    finally:
        sys.argv = old
    return out.getvalue()


_shared = {}


def shared_work():
    """One prepared recording with photos, used by several tests."""
    if not _shared:
        import tempfile
        d = _shared['dir'] = tempfile.TemporaryDirectory()
        _shared['report'] = run(prepare, make(os.path.join(d.name, 'recording')), os.path.join(d.name, 'work'))
        _shared['work'] = os.path.join(d.name, 'work'); _shared['recording'] = os.path.join(d.name, 'recording')
    return _shared['work'], _shared['report'], _shared['recording']
