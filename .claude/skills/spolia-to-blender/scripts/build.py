"""Builds WORK/scene.py in Blender, saves WORK/model.blend and renders pictures.

build WORK [--camera NAME ...] [--size 1200 800] [--samples 64]

A camera is a name from scene.py, `all` for each of them, or `photo:12` for the place where picture 12 was taken:
that one writes the photo and the render side by side, which is the quickest way to see what is wrong.
Without --camera it only builds and saves. Use 32 to 64 samples while working and 300 or more for the final pictures.
"""
import argparse, os, runpy, sys, traceback
import bpy
import numpy as np
from mathutils import Matrix
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kit, spolia


def use_gpu():
    if 'cycles' not in bpy.context.preferences.addons:
        bpy.ops.preferences.addon_enable(module='cycles')
    p = bpy.context.preferences.addons['cycles'].preferences
    for kind in ('METAL', 'OPTIX', 'CUDA', 'HIP', 'ONEAPI'):
        try:
            p.compute_device_type = kind; p.get_devices()
        except TypeError:
            continue
        found = [d for d in p.devices if d.type == kind]
        if found:
            for d in p.devices:
                d.use = d.type == kind
            return kind
    return None


def photo_camera(cam, name):
    """A Blender camera that takes the same picture as this spolia.Camera."""
    c = bpy.data.cameras.new(name); o = bpy.data.objects.new(name, c)
    c.sensor_fit = 'HORIZONTAL'; c.sensor_width = 36; c.clip_start = .03
    c.lens = cam.fx / cam.width * 36
    c.shift_x = -(cam.cx - cam.width / 2) / cam.width; c.shift_y = (cam.cy - cam.height / 2) / cam.width
    M = Matrix.Identity(4)
    R = cam.R @ np.diag([1., -1, -1])                  # OpenCV looks along +z with y down, Blender along -z with y up
    for i in range(3):
        M[i][3] = cam.t[i]
        for j in range(3):
            M[i][j] = R[i, j]
    o.matrix_world = M; bpy.context.scene.collection.objects.link(o)
    return o


def main():
    ap = argparse.ArgumentParser(prog='build', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('--camera', nargs='+', default=[])
    ap.add_argument('--size', nargs=2, type=int, default=(1200, 800), metavar=('W', 'H'))
    ap.add_argument('--samples', type=int, default=64)
    ap.add_argument('--scene', default='scene.py', help='another file than scene.py')
    a = spolia.arguments(ap); w = spolia.Work(a.work)
    kit.reset(w.path)
    try:
        runpy.run_path(w.file(a.scene)); kit.finish()
    except Exception as e:                             # show the line in scene.py, not the way there
        tb = [f for f in traceback.extract_tb(e.__traceback__) if f.filename == w.file(a.scene)]
        raise SystemExit(f'{a.scene}' + (f', line {tb[-1].lineno}: {tb[-1].line}' if tb else '') + f'\n{type(e).__name__}: {e}')
    s = bpy.context.scene; own = [o.name for o in s.objects if o.type == 'CAMERA']
    names = [n for c in a.camera for n in (own if c == 'all' else [c])]
    s.render.engine = 'CYCLES'; c = s.cycles
    kind = use_gpu(); c.device = 'GPU' if kind else 'CPU'
    c.samples = a.samples; c.use_denoising = True; c.denoiser = 'OPENIMAGEDENOISE'; c.max_bounces = 10; c.transparent_max_bounces = 64
    c.sample_clamp_indirect = 6; c.caustics_reflective = c.caustics_refractive = False
    s.render.resolution_x, s.render.resolution_y = a.size
    if own:
        s.camera = s.objects[own[0]]
    dg = bpy.context.evaluated_depsgraph_get(); dg.update()
    print(f'Built {sum(o.type in ("MESH", "CURVE") for o in s.objects)} things, {len(bpy.data.materials)} materials; rendering on {kind or "CPU"}')
    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=w.file('model.blend'), compress=True)
    for n in names:
        photo = n.startswith('photo:')
        if photo:
            i = int(n[6:])
            if not 0 <= i < len(w.images):
                raise SystemExit(f'There is no picture {i}; there are {len(w.images)}, starting at 0')
            cam = w.camera(i); o = photo_camera(cam, n); f = w.file('renders', f'photo-{i}.png')
            longest = max(a.size); k = longest / max(cam.width, cam.height)
            s.render.resolution_x, s.render.resolution_y = round(cam.width * k), round(cam.height * k)
        else:
            if n not in own:
                raise SystemExit(f'There is no camera {n!r} in scene.py; there are: {", ".join(own) or "none"}')
            o = s.objects[n]; f = w.file('renders', n + '.png'); s.render.resolution_x, s.render.resolution_y = a.size
        s.camera = o; s.render.filepath = f; bpy.ops.render.render(write_still=True)
        if photo:                                      # photo left, render right, both upright
            r = np.rot90(spolia.read_image(f)[..., :3], cam.upright_turns()); p = np.rot90(w.picture(i), cam.upright_turns())
            y, x = np.mgrid[0:r.shape[0], 0:r.shape[1]]
            p = spolia.shrink(p, r.shape[1])
            from texture import sample
            p = sample(p, (x + .5) / r.shape[1] * p.shape[1], (y + .5) / r.shape[0] * p.shape[0])
            f = w.file('renders', f'compare-{i}.jpg'); spolia.write_image(f, np.concatenate([p, np.zeros((r.shape[0], 8, 3)), r], 1))
            os.remove(w.file('renders', f'photo-{i}.png'))
        print(f'Rendered {f}')


if __name__ == '__main__':
    main()
