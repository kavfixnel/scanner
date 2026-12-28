"""Building blocks for scene.py: parts, materials, lights and cameras, in scene coordinates (x right, y away, z up, meters).

scene.py starts with `from kit import *`. references/scene-kit.md lists everything with examples.
"""
import contextlib, math, os, random
import bpy, bmesh
import numpy as np
from mathutils import Matrix, Vector

WORK = None                    # the work folder; set by build.py
_frames = [Matrix()]
_materials = {}
_names = {}
_area = [None]
_open = []                     # the parts of the thing that is being made
_rng = np.random.default_rng(3)


def reset(work_path):
    """Empties the scene. build.py calls this before scene.py runs."""
    global WORK, _rng
    WORK = work_path; _rng = np.random.default_rng(3)
    _frames[:] = [Matrix()]; _materials.clear(); _names.clear(); _area[:] = [None]; _open.clear()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.view_settings.view_transform = 'AgX'
    look()
    sky(color=(40, 45, 60), strength=.2)


# ---------------------------------------------------------------- placing
@contextlib.contextmanager
def frame(x=0, y=0, turn=0, z=0, tilt=0, lean=0):
    """Inside this block, coordinates are relative to (x, y, z) and turned counterclockwise by `turn` degrees.
    For furniture that stands at an angle, and for repeating the same thing in several places. tilt (about x) and lean
    (about y) tip it over around (x, y, z): lean=90 lays an upright bottle down, pointing along x."""
    turned = Matrix.Rotation(math.radians(turn), 4, 'Z') @ Matrix.Rotation(math.radians(tilt), 4, 'X') @ Matrix.Rotation(math.radians(lean), 4, 'Y')
    _frames.append(_frames[-1] @ Matrix.Translation((x, y, z)) @ turned)
    try:
        yield
    finally:
        _frames.pop()


@contextlib.contextmanager
def area(name):
    """Things made inside go into a collection of this name, so that Blender's list is easy to read and a piece of
    furniture can be removed together with everything on it."""
    c = bpy.data.collections.get(name)
    if not c:
        c = bpy.data.collections.new(name); (_area[-1] or bpy.context.scene.collection).children.link(c)
    _area.append(c)
    try:
        yield c
    finally:
        _area.pop()


@contextlib.contextmanager
def thing(name, x=0, y=0, turn=0, z=0, tilt=0, lean=0):
    """All parts made inside become one object with this name, which can be selected, moved or deleted with one click.
    x, y, turn, z, tilt and lean work as in frame(). Every single real thing gets its own: each bottle, each box, each book that
    someone could pick up. A second thing of the same name is called `name 2`, and so on."""
    if _open:
        raise ValueError(f'{name!r} is made inside another thing. End that one first, so that each can be deleted alone.')
    before = set(bpy.data.objects); _open.append(name)
    try:
        with frame(x, y, turn, z, tilt, lean):
            yield
            M = _frames[-1].copy()
    finally:
        _open.pop()
    parts = [o for o in bpy.data.objects if o not in before and o.type in ('MESH', 'CURVE')]
    if not parts:
        raise ValueError(f'{name!r} has no parts')
    _join(name, parts, M)


def _bake(parts):
    """Turns curves into meshes, applies the modifiers and remembers where on its part each point is, because wood grain
    and scratches follow the part, not the thing that it becomes a piece of."""
    dg = bpy.context.evaluated_depsgraph_get(); out = []
    meshes = [bpy.data.meshes.new_from_object(o.evaluated_get(dg), depsgraph=dg) for o in parts]
    for o, me in zip(parts, meshes):
        if o.type == 'CURVE':
            n = bpy.data.objects.new(o.name, me); n.matrix_world = o.matrix_world.copy(); o.users_collection[0].objects.link(n)
            bpy.data.objects.remove(o); o = n
        else:
            o.modifiers.clear(); o.data = me
        at = np.empty(len(me.vertices) * 3, np.float32); me.vertices.foreach_get('co', at)
        at = at.reshape(-1, 3) + _rng.uniform(0, 8, 3)       # no two parts get the same piece of wood
        me.attributes.new('place', 'FLOAT_VECTOR', 'POINT').data.foreach_set('vector', at.ravel().astype(np.float32))
        if me.uv_layers:
            me.uv_layers[0].name = 'UVMap'
        else:
            me.uv_layers.new(name='UVMap')     # without it in the first part, joining loses the pictures of the others
        out.append(o)
    return out


def _unlink(o):
    for c in o.users_collection:
        c.objects.unlink(o)


def _join(name, parts, M):
    bpy.context.view_layer.update(); done = _bake(parts); bpy.context.view_layer.update()
    skip = all(o.get('skip_compare') for o in done)
    if len(done) > 1:
        with bpy.context.temp_override(active_object=done[0], object=done[0], selected_objects=done, selected_editable_objects=done):
            bpy.ops.object.join()
    o = done[0]; me = o.data
    me.transform(M.inverted() @ o.matrix_world)
    p = np.empty(len(me.vertices) * 3, np.float32); me.vertices.foreach_get('co', p); p = p.reshape(-1, 3)
    base = Vector((*((p.min(0) + p.max(0)) / 2)[:2].tolist(), float(p[:, 2].min())))      # the origin: middle of the bottom
    me.transform(Matrix.Translation(-base)); o.matrix_world = M @ Matrix.Translation(base)
    k = _names[name] = _names.get(name, 0) + 1
    o.name = me.name = name if k == 1 else f'{name} {k}'
    o['thing'] = True
    if skip:
        o['skip_compare'] = True
    _unlink(o); (_area[-1] or bpy.context.scene.collection).objects.link(o)
    return o


def finish():
    """build.py calls this after scene.py: parts that belong to no thing become things of their own."""
    for o in [o for o in bpy.context.scene.objects if o.type in ('MESH', 'CURVE') and not o.get('thing')]:
        name = o.name.rsplit('.', 1)[0] if o.name[-3:].isdigit() and o.name[-4:-3] == '.' else o.name
        M = Matrix.Translation(o.matrix_world.translation) if o.type == 'MESH' else Matrix()
        home = o.users_collection[0]; _area.append(home)
        try:
            _join(name, [o], M)
        finally:
            _area.pop()


def _object(name, verts, faces, mat, local=None, smooth=False, uv=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(map(float, v)) for v in verts], [], [tuple(int(i) for i in f) for f in faces])
    if uv is not None:
        layer = me.uv_layers.new()
        layer.data.foreach_set('uv', np.array([uv[f][k] for f in range(len(faces)) for k in range(len(faces[f]))], np.float32).ravel())
    if mat:
        me.materials.append(material_of(mat))
    if smooth:
        me.polygons.foreach_set('use_smooth', [True] * len(me.polygons))
    me.validate()
    o = bpy.data.objects.new(name, me)
    o.matrix_world = _frames[-1] @ (local or Matrix())
    (_area[-1] or bpy.context.scene.collection).objects.link(o)
    return o


def _bevel(o, width, segments=2, everywhere=False):
    m = o.modifiers.new('bevel', 'BEVEL')
    m.width, m.segments, m.limit_method = width, segments, 'NONE' if everywhere else 'ANGLE'


# ---------------------------------------------------------------- parts
def box(name, x, y, z, mat, bevel=.003, tilt=0, lean=0, faces=None, rough=.55):
    """A box from x = (x0, x1), y = (y0, y1), z = (z0, z1). tilt turns it about its x axis, lean about its y axis (degrees).
    faces = {'front': 'file.png', ...} puts pictures on its sides: front (-y), back (+y), left (-x), right (+x), top."""
    lo, hi = np.array([sorted(v) for v in (x, y, z)], float).T
    # Up to .15 mm larger on each side. Where two boxes would share a surface exactly, as at the corner of a door frame,
    # Blender finds each in the shadow of the other and shows a black patch.
    lo, hi = lo - _rng.uniform(.00002, .00015, 3), hi + _rng.uniform(.00002, .00015, 3); s = hi - lo
    # the longest side becomes the object's x axis, so that wood grain follows it
    i = int(np.argmax(s))
    L = [Matrix(), Matrix.Rotation(math.pi / 2, 4, 'Z'), Matrix.Rotation(-math.pi / 2, 4, 'Y')][i]
    a, b, c = (s if i == 0 else [s[1], s[0], s[2]] if i == 1 else [s[2], s[1], s[0]])
    v = [(p * a / 2, q * b / 2, r * c / 2) for p in (-1, 1) for q in (-1, 1) for r in (-1, 1)]
    f = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    M = Matrix.Translation((lo + hi) / 2) @ Matrix.Rotation(math.radians(tilt), 4, 'X') @ Matrix.Rotation(math.radians(lean), 4, 'Y') @ L
    o = _object(name, v, f, mat, M)
    if bevel:
        _bevel(o, min(bevel, s.min() * .45), 4 if bevel > .012 else 2)
    for side, image in (faces or {}).items():
        (a, b, c), e = (hi - lo) / 2, .0006
        corners = {'front': ((-a, -b, c), (a, -b, c), (-a, -b, -c)), 'back': ((a, b, c), (-a, b, c), (a, b, -c)), 'left': ((-a, b, c), (-a, -b, c), (-a, b, -c)),
                   'right': ((a, -b, c), (a, b, c), (a, -b, -c)), 'top': ((-a, b, c), (a, b, c), (-a, -b, c))}
        if side not in corners:
            raise ValueError(f'{name}: a box has no side {side!r}; choose from {", ".join(corners)}')
        q = [Vector(p) for p in corners[side]]; out = (q[2] - q[0]).cross(q[1] - q[0]).normalized() * e; m = min(bevel, s.min() * .45) if bevel else 0
        r, d = (q[1] - q[0]).normalized() * m, (q[2] - q[0]).normalized() * m          # inside the rounded edge
        T = Matrix.Translation((lo + hi) / 2) @ Matrix.Rotation(math.radians(tilt), 4, 'X') @ Matrix.Rotation(math.radians(lean), 4, 'Y')
        picture(name + ' ' + side, *[T @ (p + out) for p in (q[0] + r + d, q[1] - r + d, q[2] + r - d)], image, e / 2, rough)
    return o


def wall(name, a, b, z, thickness, mat, openings=()):
    """A wall from a = (x, y) to b, from z[0] to z[1]. The given line is its visible face; the thickness goes to the
    right of the direction a to b. So list a room's walls counterclockwise (seen from above), with the room on the left.
    openings = [(from, to, bottom, top)], measured along the wall from a."""
    a, b = Vector(a), Vector(b)
    d = b - a; length = d.length
    cuts = sorted({0., length, *(min(max(v, 0), length) for o in openings for v in o[:2])})
    t = sorted((0, -thickness))
    out = []
    with frame(a.x, a.y, math.degrees(math.atan2(d.y, d.x))):
        for p, q in zip(cuts, cuts[1:]):
            if q - p < 1e-5:
                continue
            holes = sorted((max(o[2], z[0]), min(o[3], z[1])) for o in openings if o[0] < (p + q) / 2 < o[1])
            low = z[0]
            for h0, h1 in holes + [(z[1], z[1])]:
                if h0 - low > 1e-5:
                    out.append(box(name, (p, q), t, (low, h0), mat, bevel=0))
                low = max(low, h1)
    return out


def lathe(name, x, y, profile, mat, sides=64, smooth=True):
    """A round shape: profile = [(radius, z), ...] from bottom to top, turned about the vertical axis at x, y."""
    z0 = profile[0][1]
    n = len(profile)
    v = [(r * math.cos(2 * math.pi * j / sides), r * math.sin(2 * math.pi * j / sides), z - z0) for r, z in profile for j in range(sides)]
    f = [(i * sides + j, i * sides + (j + 1) % sides, (i + 1) * sides + (j + 1) % sides, (i + 1) * sides + j) for i in range(n - 1) for j in range(sides)]
    o = _object(name, v, f, mat, Matrix.Translation((x, y, z0)), smooth=smooth)
    bm = bmesh.new(); bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(o.data); bm.free()
    if smooth:
        o.data.set_sharp_from_angle(angle=math.radians(35))
    return o


def loft(name, x, y, sections, mat, steps=6):
    """Like lathe, but with a rounded rectangle instead of a circle: sections = [(width, depth, corner radius, z), ...]
    from bottom to top, closed at both ends. Tubs, tapered bins, appliances, cases. To hollow it out, go up the outside
    and down the inside again."""
    v, f, m = [], [], 4 * (steps + 1)
    for w, d, c, z in sections:
        c = min(c, w / 2 - 1e-5, d / 2 - 1e-5)
        v += [(sx * (w / 2 - c) + c * math.cos(a), sy * (d / 2 - c) + c * math.sin(a), z)
              for q, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))) for a in np.linspace(q, q + 1, steps + 1) * math.pi / 2]
    n = len(sections)
    f = [(i * m + j, i * m + (j + 1) % m, (i + 1) * m + (j + 1) % m, (i + 1) * m + j) for i in range(n - 1) for j in range(m)] + [tuple(range(m))[::-1], tuple(range((n - 1) * m, n * m))]
    o = _object(name, v, f, mat, Matrix.Translation((x, y, 0)), smooth=True)
    bm = bmesh.new(); bm.from_mesh(o.data); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(o.data); bm.free()
    o.data.set_sharp_from_angle(angle=math.radians(32))
    return o


def tub(name, w, d, h, mat, taper=.85, corner=.03, wall=.004, rim=.012, z=0, ribs=0):
    """An open plastic tub or crate around (0, 0), w x d at the top; the bottom is `taper` times as large."""
    a, b, i = w * taper, d * taper, 2 * wall
    o = loft(name, 0, 0, [(a, b, corner * taper, z), (w, d, corner, z + h - 1.6 * rim), (w + 2 * rim, d + 2 * rim, corner + rim, z + h - 1.6 * rim), (w + 2 * rim, d + 2 * rim, corner + rim, z + h),
                          (w - i, d - i, corner, z + h), (a - i, b - i, corner * taper, z + wall)], mat)
    for j in range(ribs):
        for s in (-1, 1):
            u = (j + .5) / ribs - .5
            rod(name + ' rib', (u * a, s * (b / 2), z + .004), (u * w, s * (d / 2), z + h - rim), .005, mat, 8)
            rod(name + ' rib', (s * (a / 2), u * b, z + .004), (s * (w / 2), u * d, z + h - rim), .005, mat, 8)
    return o


def carton(name, w, d, h, mat='cardboard', flaps=(110, 110, 110, 110), z=0, faces=None, depth=None, board=.004):
    """An open cardboard box around (0, 0). flaps = how far the front, back, left and right flap are folded out from
    lying shut (0) to hanging down (270), None for no flap. faces works as in box()."""
    box(name, (-w / 2, w / 2), (-d / 2, d / 2), (z, z + board), mat, 0)
    sides = dict(front=((-w / 2, w / 2), (-d / 2, -d / 2 + board)), back=((-w / 2, w / 2), (d / 2 - board, d / 2)), left=((-w / 2, -w / 2 + board), (-d / 2, d / 2)), right=((w / 2 - board, w / 2), (-d / 2, d / 2)))
    for k, (a, b) in sides.items():
        box(name + ' side', a, b, (z, z + h), mat, 0, faces={k: faces[k]} if faces and k in faces else None)
    L = depth or min(w, d) / 2
    for a, x, y, turn, n in zip(flaps, (0, 0, -w / 2, w / 2), (-d / 2, d / 2, 0, 0), (0, 180, -90, 90), (w, w, d, d)):
        if a is not None:
            with frame(x, y, turn, z + h, tilt=a):
                box(name + ' flap', (-n / 2 + .002, n / 2 - .002), (0, L), (0, board), mat, 0)


def bottle(name, h, r, mat='glass', fill=None, level=.7, neck=.013, shoulder=.62, cap='white', capped=.018, image=None, toward=-90, around=170, span=(.12, .45)):
    """A bottle standing at (0, 0, 0). shoulder is where it narrows (part of the height), fill the material inside, and
    image a picture for the label, from span[0] to span[1] of the height."""
    s = shoulder * h; p = [(r * .9, 0), (r, .006), (r, s), (r * .93, s + .06 * h), (r * .6, s + .15 * h), (neck * 1.15, s + .24 * h), (neck, h - .012), (neck * 1.2, h - .01), (neck * 1.2, h)]
    vessel(name, 0, 0, 0, p, mat, .0025, fill, level)
    if cap:
        cylinder(name + ' cap', 0, 0, (h - .004, h - .004 + capped), neck * 1.3, cap)
    if image:
        label(name + ' label', 0, 0, (span[0] * h, span[1] * h), r + .0004, image, toward, around)


def jar(name, h, r, lid='white', mat='glass', fill=None, level=.8, image=None, toward=-90, around=170):
    """A jar with a screw lid, standing at (0, 0, 0). lid=None leaves it open."""
    vessel(name, 0, 0, 0, [(r * .9, 0), (r, .008), (r, h * .78), (r * .95, h * .85), (r * .82, h * .9), (r * .82, h)], mat, .0025, fill, level)
    if lid:
        cylinder(name + ' lid', 0, 0, (h - .014, h + .003), r * .88, lid)
    if image:
        label(name + ' label', 0, 0, (h * .18, h * .7), r + .0004, image, toward, around)


def crumple(name, center, size, mat, folds=5., thickness=.003, seed=0, rough=.5):
    """A cloth, bag or jacket dropped in a heap: center = (x, y, z) of the bottom, size = (width, depth, height)."""
    from mathutils import noise
    G = 70; w, d, h = size; v = []; off = Vector((seed * 7.3 + 1.7, seed * 3.1, seed * 5.9))
    for i in range(G + 1):
        for j in range(G + 1):
            a, b = i / G * 2 - 1, j / G * 2 - 1; q = Vector((a * w * folds * 1.6 / max(w, d), b * d * folds * 1.6 / max(w, d), 0)) * .5 + off
            n = 1 - abs(noise.noise(q)) * 2.2; m = noise.noise(q * 2.6 + off); e = max(0, 1 - max(abs(a), abs(b)) ** 3) ** .7
            wide = 1 + .22 * noise.noise(Vector((a * 1.4, b * 1.4, 4)) + off)
            v.append((a * w / 2 * wide + .012 * m, b * d / 2 * wide + .012 * n * rough, max(.001, h * e * (.45 + .55 * n * (1 - rough * .3) + .18 * m))))
    f = [(i * (G + 1) + j, (i + 1) * (G + 1) + j, (i + 1) * (G + 1) + j + 1, i * (G + 1) + j + 1) for i in range(G) for j in range(G)]
    o = _object(name, v, f, mat, Matrix.Translation(center), smooth=True)
    m = o.modifiers.new('thick', 'SOLIDIFY'); m.thickness = thickness; m.offset = 1
    return o


def sheet(name, tl, tr, bl, image, curl=.02, back='paper', rough=.7):
    """A paper, held at its upper edge, whose lower end stands `curl` meters off the wall. Corners as in picture()."""
    tl, tr, bl = (Vector(p) for p in (tl, tr, bl)); a, b = tr - tl, bl - tl; out = b.cross(a).normalized(); G = 12; v, uv, f = [], [], []
    for i in range(G + 1):
        for j in range(G + 1):
            s, t = j / G, i / G; v.append(tl + a * s + b * t + out * (.001 + curl * t ** 2.2 * (.7 + .5 * s ** 2))); uv.append((s, 1 - t))
    f = [(i * (G + 1) + j, (i + 1) * (G + 1) + j, (i + 1) * (G + 1) + j + 1, i * (G + 1) + j + 1) for i in range(G) for j in range(G)]
    _object(name + ' back', [p - out * .0004 for p in v], [q[::-1] for q in f], back, smooth=True)
    return _object(name, v, f, image_material(image, rough, 0), smooth=True, uv=[[uv[i] for i in q] for q in f])


def cylinder(name, x, y, z, r, mat, top=None, bevel=.003):
    """An upright cylinder from z[0] to z[1]; `top` is the radius at the top if it differs."""
    t = r if top is None else top
    o = lathe(name, x, y, [(0, z[0]), (r, z[0]), (t, z[1]), (0, z[1])], mat)
    if bevel:
        _bevel(o, min(bevel, abs(z[1] - z[0]) * .4, max(r, t) * .4))
    return o


def rod(name, a, b, r, mat, sides=20):
    """A round bar between two points (x, y, z)."""
    a, b = Vector(a), Vector(b); d = b - a
    v = [(l, r * math.cos(2 * math.pi * j / sides), r * math.sin(2 * math.pi * j / sides)) for l in (0, d.length) for j in range(sides)]
    f = [(j, (j + 1) % sides, sides + (j + 1) % sides, sides + j) for j in range(sides)] + [tuple(range(sides))[::-1], tuple(range(sides, 2 * sides))]
    o = _object(name, v, f, mat, Matrix.Translation(a) @ d.to_track_quat('X', 'Z').to_matrix().to_4x4(), smooth=True)
    o.data.set_sharp_from_angle(angle=.7)
    return o


def tube(name, points, r, mat, closed=False):
    """A smooth hose, cable or handle through the points."""
    c = bpy.data.curves.new(name, 'CURVE'); c.dimensions = '3D'; c.bevel_depth = r; c.bevel_resolution = 3; c.use_fill_caps = True
    s = c.splines.new('NURBS'); s.points.add(len(points) - 1)
    for p, q in zip(s.points, points):
        p.co = (*q, 1)
    s.order_u = min(4, len(points)); s.use_endpoint_u = not closed; s.use_cyclic_u = closed; s.resolution_u = 8
    c.materials.append(material_of(mat))
    o = bpy.data.objects.new(name, c); o.matrix_world = _frames[-1]
    (_area[-1] or bpy.context.scene.collection).objects.link(o)
    return o


def ring(name, center, R, r, mat, axis='z'):
    """A torus: a rim, a hoop or a round handle. axis is the direction it faces."""
    A, B = 64, 12
    v = [((R + r * math.cos(b)) * math.cos(a), (R + r * math.cos(b)) * math.sin(a), r * math.sin(b)) for a in np.linspace(0, 2 * math.pi, A, False) for b in np.linspace(0, 2 * math.pi, B, False)]
    f = [(i * B + j, (i + 1) % A * B + j, (i + 1) % A * B + (j + 1) % B, i * B + (j + 1) % B) for i in range(A) for j in range(B)]
    M = {'z': Matrix(), 'x': Matrix.Rotation(math.pi / 2, 4, 'Y'), 'y': Matrix.Rotation(math.pi / 2, 4, 'X')}[axis]
    return _object(name, v, f, mat, Matrix.Translation(center) @ M, smooth=True)


def ball(name, center, r, mat, squash=1):
    n = 16
    return lathe(name, center[0], center[1], [(r * math.sin(math.pi * i / n), center[2] - r * squash * math.cos(math.pi * i / n)) for i in range(n + 1)], mat, 32)


def prism(name, outline, z, mat, bevel=.003):
    """An upright solid with this outline [(x, y), ...] from z[0] to z[1]."""
    m = len(outline)
    if sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(outline, outline[1:] + outline[:1])) < 0:
        outline = outline[::-1]
    v = [(x, y, h) for h in z for x, y in outline]
    f = [tuple(range(m))[::-1], tuple(range(m, 2 * m))] + [(i, (i + 1) % m, (i + 1) % m + m, i + m) for i in range(m)]
    o = _object(name, v, f, mat)
    if bevel:
        _bevel(o, bevel)
    return o


def molding(name, a, b, z, profile, mat):
    """A profile [(out, up), ...] drawn along a = (x, y) to b at height z: cornices, skirting, sills, string courses.
    `out` goes to the left of the direction a to b."""
    a, b = Vector(a), Vector(b); d = b - a; m = len(profile)
    v = [(l, p, q) for l in (0, d.length) for p, q in profile]
    f = [tuple(range(m)), tuple(range(m, 2 * m))[::-1]] + [(i, i + m, (i + 1) % m + m, (i + 1) % m) for i in range(m)]
    o = _object(name, v, f, mat, Matrix.Translation((a.x, a.y, z)) @ Matrix.Rotation(math.atan2(d.y, d.x), 4, 'Z'))
    bm = bmesh.new(); bm.from_mesh(o.data); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(o.data); bm.free()
    return o


def picture(name, tl, tr, bl, image, thickness=.004, rough=.6, mat=None, repeat=(1, 1)):
    """A flat card showing textures/<image> with these corners (x, y, z), as seen from the front. The corners are the ones
    given to `texture --corners`, so the picture lands where it was taken. Leave the card a few mm in front of the wall."""
    tl, tr, bl = (Vector(p) for p in (tl, tr, bl)); br = tr + bl - tl
    back = (tr - tl).cross(bl - tl).normalized() * thickness        # away from the viewer
    v = [bl, br, tr, tl] + [p + back for p in (bl, br, tr, tl)]
    f = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    q = [(0, 0), (repeat[0], 0), repeat, (0, repeat[1])]
    edge = lambda i, j: [q[i], q[i], q[j], q[j]]
    uv = [q, [q[0], q[3], q[2], q[1]], edge(0, 1), edge(1, 2), edge(2, 3), edge(3, 0)]
    return _object(name, v, f, mat or image_material(image, rough), uv=uv)


def disc(name, center, r, image, facing=(0, -1, 0), thickness=.002, rough=.5):
    """A round picture: a sticker, a coaster, a clock face, the print on a lid. `facing` is the side it is seen from."""
    n = Vector(facing).normalized(); c = Vector(center); across = Vector((0, 0, 1)).cross(n) if abs(n.z) < .9 else Vector((1, 0, 0))
    across.normalize(); up = n.cross(across); N = 48
    ring_ = [(math.cos(2 * math.pi * i / N), math.sin(2 * math.pi * i / N)) for i in range(N)]
    v = [c + n * h + across * (a * r) + up * (b * r) for h in (thickness, 0) for a, b in ring_]
    q = [(.5 + a / 2, .5 + b / 2) for a, b in ring_]
    f = [tuple(range(N)), tuple(range(2 * N - 1, N - 1, -1))] + [(i, N + i, N + (i + 1) % N, (i + 1) % N) for i in range(N)]
    return _object(name, v, f, image_material(image, rough), uv=[[q[k % N] for k in p] for p in f])


def label(name, x, y, z, r, image, toward=-90, around=180, rough=.5, top=None):
    """A picture bent around an upright round thing of radius r (`top` at the upper end), from z[0] to z[1]: bottle labels,
    cans, printed buckets. Its middle faces `toward` (degrees from +x, -90 is the front), and it covers `around` degrees."""
    n = max(4, int(around / 6)); t = r if top is None else top; v, uv, f = [], [], []
    for i in range(n + 1):
        a = math.radians(toward + around * (i / n - .5)); c, s = math.cos(a), math.sin(a)
        v += [((r + .0006) * c, (r + .0006) * s, z[0]), ((t + .0006) * c, (t + .0006) * s, z[1])]; uv += [(i / n, 0), (i / n, 1)]
    f = [(2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1) for i in range(n)]
    return _object(name, v, f, image_material(image, rough), Matrix.Translation((x, y, 0)), smooth=True, uv=[[uv[i] for i in q] for q in f])


def vessel(name, x, y, z, profile, mat, wall=.003, fill=None, level=0., lid=None):
    """A hollow round thing standing at height z. profile = [(radius, height above z), ...] is its outside from bottom to
    rim. fill is a material for what is in it, up to `level` (0 to 1 of its height)."""
    inside = [(max(r - wall, 0), max(h, wall)) for r, h in profile]
    o = lathe(name, x, y, [(0, z)] + [(r, z + h) for r, h in profile] + [(r, z + h) for r, h in inside[::-1]] + [(0, z + wall)], mat)
    if fill and level > 0:
        rs, hs = zip(*inside); top = wall + (hs[-1] - wall) * level; at = lambda h: float(np.interp(h, hs, rs)) - .0008
        body = [(at(h), z + h) for h in (wall + .001, *(h for h in hs if wall + .001 < h < top), top)]
        lathe(name + ' content', x, y, [(0, body[0][1])] + body + [(0, z + top)], fill)
    if lid:
        r, h = profile[-1]; cylinder(name + ' lid', x, y, (z + h - .012, z + h + .006), r + .003, lid)
    return o


def cushion(name, x, y, z, mat, crown=.12, tilt=0, lean=0, seed=None):
    """A soft, slightly wrinkled block for seats and backs."""
    lo, hi = np.array([sorted(v) for v in (x, y, z)], float).T
    n = 14
    g = np.linspace(-1, 1, n + 1); g = np.sign(g) * (1 - (1 - abs(g)) ** 1.6)
    ids, pts, faces = {}, [], []
    def vid(p):
        k = tuple(np.round(p, 5))
        if k not in ids:
            ids[k] = len(pts); pts.append(p)
        return ids[k]
    for ax in range(3):
        for s in (-1, 1):
            for i in range(n):
                for j in range(n):
                    q = []
                    for a, b in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)):
                        p = [0, 0, 0]; p[ax] = s; p[(ax + 1) % 3] = g[a]; p[(ax + 2) % 3] = g[b]; q.append(vid(p))
                    faces.append(q if s > 0 else q[::-1])
    p = np.array(pts, float); p /= ((np.abs(p) ** 9).sum(1) ** (1 / 9))[:, None]
    h = (hi - lo) / 2; t = int(np.argmin(h)); u, w = [i for i in range(3) if i != t]
    middle = (1 - p[:, u] ** 2) * (1 - p[:, w] ** 2)
    r = np.random.default_rng(seed if seed is not None else len(bpy.data.objects)); ph = r.uniform(0, 6, 3)
    q = p * h; q[:, t] *= 1 - crown + 2.2 * crown * middle
    q[:, t] += .005 * (np.sin(q[:, u] * 23 + ph[0] + 3 * np.sin(q[:, w] * 7 + ph[1])) + .6 * np.sin(q[:, w] * 31 + ph[2])) * np.sign(p[:, t]) * np.clip(middle * 1.6, 0, 1)
    M = Matrix.Translation((lo + hi) / 2) @ Matrix.Rotation(math.radians(tilt), 4, 'X') @ Matrix.Rotation(math.radians(lean), 4, 'Y')
    o = _object(name, q, faces, mat, M, smooth=True)
    m = o.modifiers.new('smooth', 'SUBSURF'); m.levels = m.render_levels = 1
    return o


def pillow(name, center, size, mat, turn=0, tilt=-20):
    """A throw pillow: size = (width, height, thickness), standing, facing -y, leaned back by -tilt degrees."""
    G = 26; w, h, t = size
    A, B = np.meshgrid(np.linspace(-1, 1, G + 1), np.linspace(-1, 1, G + 1))
    pin = 1 - .06 * ((1 - A ** 2) * np.abs(B) ** 6 + (1 - B ** 2) * np.abs(A) ** 6)
    T = t * .6 * np.clip((1 - A ** 4) * (1 - B ** 4), 0, 1) ** .42 * (1 + .05 * np.sin(7 * A) * np.sin(5 * B))
    front = np.stack([A * w / 2 * pin, -T, B * h / 2 * pin], -1).reshape(-1, 3); back = front * [1, -1, 1]
    q = (G + 1) ** 2; f = []
    for i in range(G):
        for j in range(G):
            a = i * (G + 1) + j
            f += [(a, a + 1, a + G + 2, a + G + 1), (q + a, q + a + G + 1, q + a + G + 2, q + a + 1)]
    return _object(name, np.concatenate([front, back]), f, mat, Matrix.Translation(center) @ Matrix.Rotation(math.radians(turn), 4, 'Z') @ Matrix.Rotation(math.radians(tilt), 4, 'X'), smooth=True)


def curtain(name, a, b, z, mat, folds=6, depth=.035, tied=None):
    """Hanging cloth between a = (x, y) and b, from z[0] to z[1], gathered at height `tied` if given."""
    a, b = np.array(a, float), np.array(b, float); d = b - a; L = np.linalg.norm(d); d /= L; n = np.array([-d[1], d[0]])
    U, W = folds * 14, 30; v = []
    for j in range(W + 1):
        h = z[0] + (z[1] - z[0]) * j / W
        s = 1 if tied is None else 1 - .62 * math.exp(-((h - tied) / .38) ** 2) if h > tied else .38 + .25 * min(1, (tied - h) / .5)
        for i in range(U + 1):
            t = i / U; w = math.sin(t * folds * 2 * math.pi + .35 * math.sin(h * 2.1)) * depth * (1 + .25 * math.sin(5 * t + h))
            v.append((*(a + d * t * L * s + n * w), h))
    f = [(j * (U + 1) + i, j * (U + 1) + i + 1, (j + 1) * (U + 1) + i + 1, (j + 1) * (U + 1) + i) for j in range(W) for i in range(U)]
    return _object(name, v, f, mat, smooth=True)


def drape(name, center, size, mat, over, turn=0, top=3., thickness=.012, hang=.4):
    """A cloth of size (width, length) dropped onto the parts whose names start with one of `over`. It hangs down
    at most `hang` meters from the highest part it lies on."""
    from mathutils.bvhtree import BVHTree
    G = 60; dg = bpy.context.evaluated_depsgraph_get(); vs, fs = [], []
    for o in bpy.context.scene.objects:
        if o.type == 'MESH' and o.name.startswith(tuple(over)):
            e = o.evaluated_get(dg); me = e.to_mesh(); n = len(vs)
            vs += [e.matrix_world @ v.co for v in me.vertices]; fs += [[n + i for i in p.vertices] for p in me.polygons]
    if not vs:
        raise ValueError(f'{name}: there is no part named {over}')
    tree = BVHTree.FromPolygons(vs, fs); M = _frames[-1] @ Matrix.Translation((*center, 0)) @ Matrix.Rotation(math.radians(turn), 4, 'Z')
    P = np.zeros((G + 1, G + 1, 3))
    for i in range(G + 1):
        for j in range(G + 1):
            p = M @ Vector(((i / G - .5) * size[0] * (1 + .05 * math.sin(j * .17)), (j / G - .5) * size[1] * (1 + .05 * math.sin(i * .13)), 0))
            hit = tree.ray_cast(Vector((p.x, p.y, top)), Vector((0, 0, -1)))[0]
            P[i, j] = p.x, p.y, hit.z if hit else .02
    Z = P[..., 2]; low = max(Z.max() - hang, .02); below = Z <= low; Z = np.maximum(Z, low)
    for _ in range(4):                                 # keep the rows in which the cloth curves down, for an even hem
        q = np.pad(below, 1, constant_values=True); below = q[1:-1, 1:-1] & q[2:, 1:-1] & q[:-2, 1:-1] & q[1:-1, 2:] & q[1:-1, :-2]
    for _ in range(7):
        q = np.pad(Z, 1, mode='edge'); Z = np.maximum(Z, (q[2:, 1:-1] + q[:-2, 1:-1] + q[1:-1, 2:] + q[1:-1, :-2]) / 4 - .002)
    A, B = np.mgrid[0:G + 1, 0:G + 1] / G
    P[..., 2] = Z + thickness + .008 * (1 + np.sin(A * 21 + 4 * np.sin(B * 6)))
    f = [(i * (G + 1) + j, (i + 1) * (G + 1) + j, (i + 1) * (G + 1) + j + 1, i * (G + 1) + j + 1) for i in range(G) for j in range(G)
         if not below[i:i + 2, j:j + 2].all()]
    _frames.append(Matrix()); o = _object(name, P.reshape(-1, 3), f, mat, smooth=True); _frames.pop()
    m = o.modifiers.new('thick', 'SOLIDIFY'); m.thickness = thickness; m = o.modifiers.new('smooth', 'SUBSURF'); m.levels = m.render_levels = 1
    return o


def conifer(name, x, y, z, height, radius, mat='needles', trunk='bark'):
    """A fir tree made of needles. compare.py leaves it out, because a scan of leaves is mostly holes."""
    rng = _rng; T = []
    for _ in range(int(2600 * (radius / .68) ** 1.1)):
        t = 1 - (1 - rng.uniform() ** .5); h = (1 - t) * height * .97; r = radius * t * rng.uniform(.35, 1) ** .5; a = rng.uniform(0, 2 * math.pi)
        p = np.array([math.cos(a) * r * .55, math.sin(a) * r * .55, h + r * .18]); q = np.array([math.cos(a) * r, math.sin(a) * r, h - r * .1 + rng.uniform(-.02, .03)])
        T.append(_leaves_along(p, q, rng, .0015, (.02, .042)))
    o = _triangles(name, np.concatenate(T), mat, Matrix.Translation((x, y, z)))
    o['skip_compare'] = True
    cylinder(name + ' trunk', x, y, (z, z + height * .95), .03 * height / 2, trunk, .005)['skip_compare'] = True
    return o


def bush(name, center, size, mat='leaves', leaves=6000, leaf=.035):
    """A shrub, hedge or tree crown: leaves scattered in an ellipsoid of this size (x, y, z)."""
    d = _rng.normal(size=(leaves, 3)); d /= np.linalg.norm(d, axis=1)[:, None]
    p = d * _rng.uniform(.55, 1, (leaves, 1)) ** .5 * np.array(size) / 2 * (1 + .12 * np.sin(d @ [7, 5, 6]))[:, None]
    u = _rng.normal(size=(leaves, 3)); u /= np.linalg.norm(u, axis=1)[:, None]
    v = np.cross(u, _rng.normal(size=(leaves, 3))); v /= np.linalg.norm(v, axis=1)[:, None]
    o = _triangles(name, np.stack([p - u * leaf * .3, p + u * leaf * .3, p + v * leaf], 1).reshape(-1, 3), mat, Matrix.Translation(center))
    o['skip_compare'] = True
    return o


def _leaves_along(p, q, rng, width, length):
    d = q - p; L = np.linalg.norm(d) + 1e-6; d = d / L; n = int(26 + L * 150)
    a = rng.normal(size=(n, 3)); a -= (a @ d)[:, None] * d; a /= np.linalg.norm(a, axis=1)[:, None]; a = a * .8 + d * .6
    s = np.cross(a, rng.normal(size=(n, 3))); s /= np.linalg.norm(s, axis=1)[:, None]; o = p + rng.uniform(0, 1, n)[:, None] * L * d
    return np.stack([o - s * width, o + s * width, o + a * rng.uniform(*length, n)[:, None]], 1).reshape(-1, 3)


def _triangles(name, points, mat, local):
    me = bpy.data.meshes.new(name); n = len(points)
    me.vertices.add(n); me.vertices.foreach_set('co', points.astype(np.float32).ravel())
    me.loops.add(n); me.loops.foreach_set('vertex_index', np.arange(n, dtype=np.int32))
    me.polygons.add(n // 3); me.polygons.foreach_set('loop_start', np.arange(0, n, 3, dtype=np.int32)); me.update(calc_edges=True)
    me.materials.append(material_of(mat)); o = bpy.data.objects.new(name, me); o.matrix_world = _frames[-1] @ local
    bpy.context.scene.collection.objects.link(o); return o


def scanned(name, x, y, z, detail=.02, mat=None, smooth=6, drop=60):
    """The scan itself as a surface, within these limits: for statues, ornaments, stones and other shapes that no block
    describes. Keeps the scanned colors unless a material is given. `drop` removes loose crumbs of fewer faces."""
    d = np.load(os.path.join(WORK, 'cloud.npz')); p, c = d['points'].astype(float), d['colors'] / 255.
    lo, hi = np.array([sorted(v) for v in (x, y, z)], float).T
    k = ((p >= lo) & (p <= hi)).all(1)
    if k.sum() < 50:
        raise ValueError(f'{name}: only {k.sum()} scanned points there')
    p, c = p[k], c[k]
    me = bpy.data.meshes.new(name); me.from_pydata(p.tolist(), [], [])
    o = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(o)
    g = bpy.data.node_groups.new(name, 'GeometryNodeTree')
    g.interface.new_socket('Geometry', in_out='INPUT', socket_type='NodeSocketGeometry'); g.interface.new_socket('Geometry', in_out='OUTPUT', socket_type='NodeSocketGeometry')
    i, a, b, e, out = (g.nodes.new(t) for t in ('NodeGroupInput', 'GeometryNodeMeshToPoints', 'GeometryNodePointsToVolume', 'GeometryNodeVolumeToMesh', 'NodeGroupOutput'))
    r = detail * 1.5
    b.inputs['Radius'].default_value = r; b.inputs['Voxel Amount'].default_value = 1000
    for n in (b, e):
        try:
            n.resolution_mode = 'VOXEL_SIZE'
        except (AttributeError, TypeError):
            n.inputs['Resolution Mode'].default_value = 'Size'
        n.inputs['Voxel Size'].default_value = detail / 2
    for s, t in ((i, a), (a, b), (b, e), (e, out)):
        g.links.new(s.outputs[0], t.inputs[0])
    m = o.modifiers.new('surface', 'NODES'); m.node_group = g
    dg = bpy.context.evaluated_depsgraph_get(); me2 = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
    o.modifiers.clear(); o.data = me2; o.name = name
    bm = bmesh.new(); bm.from_mesh(me2)
    seen = set()                                        # drop crumbs
    for v in list(bm.verts):
        if v in seen:
            continue
        part, todo = [], [v]; seen.add(v)
        while todo:
            q = todo.pop(); part.append(q)
            for ed in q.link_edges:
                w = ed.other_vert(q)
                if w not in seen:
                    seen.add(w); todo.append(w)
        if len(part) < drop:
            bmesh.ops.delete(bm, geom=part, context='VERTS')
    for _ in range(smooth):
        bmesh.ops.smooth_vert(bm, verts=bm.verts, factor=.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    bm.normal_update()
    for v in bm.verts:                                  # the balls around the points made it fatter
        v.co -= v.normal * r * .7
    bm.to_mesh(me2); bm.free()
    if not len(me2.vertices):
        raise ValueError(f'{name}: no surface; try a larger detail')
    me2.polygons.foreach_set('use_smooth', [True] * len(me2.polygons)); me2.materials.clear()
    if mat:
        me2.materials.append(material_of(mat))
    else:
        from mathutils.kdtree import KDTree
        t = KDTree(len(p))
        for n, q in enumerate(p):
            t.insert(q, n)
        t.balance(); col = np.ones((len(me2.vertices), 4), np.float32); lin = np.where(c < .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)
        for n, v in enumerate(me2.vertices):
            col[n, :3] = lin[[h[1] for h in t.find_n(v.co, 4)]].mean(0)
        me2.color_attributes.new('scan', 'FLOAT_COLOR', 'POINT').data.foreach_set('color', col.ravel())
        me2.materials.append(_scan_material())
    return o


# ---------------------------------------------------------------- materials
def rgb(color):
    """(r, g, b) from 0 to 255, as a picture shows it, to Blender's linear color."""
    c = np.array(color[:3], float) / 255
    return (*np.where(c < .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4).tolist(), 1.)


def material_of(m):
    if not isinstance(m, str):
        return m
    if m not in _materials:
        if m not in PRESETS:
            raise KeyError(f'There is no material {m!r}. Define it with material({m!r}, ...) or use one of: {", ".join(sorted(PRESETS))}')
        kind, options = PRESETS[m]
        material(m, kind, **options)
    return _materials[m]


class _Nodes:
    """Short notation for shader nodes."""
    def __init__(self, name):
        self.m = bpy.data.materials.new(name)
        if not self.m.node_tree:
            self.m.use_nodes = True
        self.t = self.m.node_tree
        self.b = next(n for n in self.t.nodes if n.type == 'BSDF_PRINCIPLED')

    def new(self, kind, inputs=None, **attributes):
        n = self.t.nodes.new('ShaderNode' + kind)
        for k, v in attributes.items():
            setattr(n, k, v)
        for k, v in (inputs or {}).items():
            if isinstance(v, bpy.types.NodeSocket):
                self.t.links.new(v, n.inputs[k])
            else:
                n.inputs[k].default_value = v
        return n

    def math(self, op, *v):
        return self.new('Math', dict(enumerate(v)), operation=op).outputs[0]

    def set(self, **inputs):
        for k, v in inputs.items():
            k = k.replace('_', ' ')
            if isinstance(v, bpy.types.NodeSocket):
                self.t.links.new(v, self.b.inputs[k])
            else:
                self.b.inputs[k].default_value = v

    def place(self, scale=(1, 1, 1), world=False, turn=0):
        """Coordinates in meters, on the object (shifted at random, so that no two look the same) or in the scene."""
        if world:
            v, loc = self.new('NewGeometry').outputs['Position'], (0, 0, 0)
        else:
            v, loc = self.new('Attribute', attribute_name='place').outputs['Vector'], (0, 0, 0)     # written by _bake
        return self.new('Mapping', {'Vector': v, 'Location': loc, 'Scale': scale, 'Rotation': (0, 0, math.radians(turn))}).outputs[0]

    def noise(self, vector, scale, detail=5., rough=.5, distortion=0.):
        return self.new('TexNoise', {'Vector': vector, 'Scale': scale, 'Detail': detail, 'Roughness': rough, 'Distortion': distortion}).outputs[0]

    def ramp(self, value, stops):
        n = self.new('ValToRGB', {0: value}); e = n.color_ramp.elements
        while len(e) < len(stops):
            e.new(.5)
        for x, (p, c) in zip(e, stops):
            x.position, x.color = p, c
        return n.outputs[0]

    def mix(self, factor, a, b, blend='MIX'):
        n = self.t.nodes.new('ShaderNodeMix'); n.data_type = 'RGBA'; n.blend_type = blend
        for i, v in ((0, factor), (6, a), (7, b)):
            if isinstance(v, bpy.types.NodeSocket):
                self.t.links.new(v, n.inputs[i])
            else:
                n.inputs[i].default_value = v
        return n.outputs[2]

    def bump(self, height, strength=.3, distance=.002):
        self.set(Normal=self.new('Bump', {'Height': height, 'Strength': strength, 'Distance': distance}).outputs[0])

    def flat(self, turn=0):
        """Scene coordinates laid flat onto walls and floors: along the surface, and up (or y on floors)."""
        g = self.new('NewGeometry'); p = self.new('SeparateXYZ', {0: g.outputs['Position']}).outputs; n = self.new('SeparateXYZ', {0: g.outputs['Normal']}).outputs
        level = self.math('GREATER_THAN', self.math('ABSOLUTE', n[2]), .7); along_y = self.math('GREATER_THAN', self.math('ABSOLUTE', n[0]), .7)
        def pick(f, a, b):
            return self.math('ADD', self.math('MULTIPLY', f, a), self.math('MULTIPLY', self.math('SUBTRACT', 1., f), b))
        u = pick(level, p[0], pick(along_y, p[1], p[0])); v = pick(level, p[1], p[2])
        q = self.new('CombineXYZ', {0: u, 1: v}).outputs[0]
        return self.new('Mapping', {'Vector': q, 'Rotation': (0, 0, math.radians(turn))}).outputs[0]


def _shades(c, by=(.8, 1, 1.15)):
    c = list(c)
    if isinstance(c[0], (int, float)):
        c = [tuple(min(255, v * k) for v in c) for k in by]
    if len(c) == 2:
        c = [c[0], tuple((a + b) / 2 for a, b in zip(*c)), c[1]]
    return [rgb(x) for x in c]


def _plain(n, color, rough=.6, metal=0., bump=.05, grain=200., glow=0., alpha=1., coat=0., worn=.35):
    """Paint, plastic, paper. worn (0 to 1) adds the uneven color and shine that used things have."""
    n.set(Base_Color=rgb(color), Roughness=rough, Metallic=metal, Alpha=alpha, Coat_Weight=coat)
    if worn and not glow:
        big, small = n.noise(n.place(), 7., 6., .65), n.noise(n.place(), 45., 4., .7); g = n.math('ADD', n.math('MULTIPLY', big, .7), n.math('MULTIPLY', small, .3))
        n.set(Base_Color=n.new('HueSaturation', {'Color': rgb(color), 'Value': n.new('MapRange', {0: g, 'From Min': .3, 'From Max': .7, 'To Min': 1 - .28 * worn, 'To Max': 1 + .12 * worn}).outputs[0]}).outputs[0],
              Roughness=n.new('MapRange', {0: g, 'From Min': .3, 'From Max': .7, 'To Min': min(1, rough + .22 * worn), 'To Max': max(.02, rough - .14 * worn)}).outputs[0])
    if glow:
        n.set(Emission_Color=rgb(color), Emission_Strength=float(glow))
    if bump:
        n.bump(n.noise(n.place(), grain), bump)


def _wood(n, color, rough=.45, scale=1., bump=.15):
    a, b, c = _shades(color); v = n.place((1.2 * scale, 22 * scale, 22 * scale))
    g = n.math('ADD', n.math('MULTIPLY', n.noise(v, 2., 9., .62, .5), .65), n.math('MULTIPLY', n.noise(v, 9.), .35))
    n.set(Base_Color=n.ramp(g, [(.32, a), (.5, b), (.68, c)]), Roughness=rough); n.bump(g, bump)


def _planks(n, color, width=.15, length=1.8, rough=.45, turn=0, gap=.0015, gap_color=(50, 35, 22), bump=.35, contrast=.35):
    a, b, c = _shades(color); s = n.new('SeparateXYZ', {0: n.flat(turn)}).outputs
    row = n.math('FLOOR', n.math('DIVIDE', s[1], width)); shift = n.new('TexWhiteNoise', {'W': row}, noise_dimensions='1D').outputs['Value']
    v = n.new('CombineXYZ', {0: n.math('ADD', s[0], n.math('MULTIPLY', shift, length * 3)), 1: s[1]}).outputs[0]
    br = n.new('TexBrick', {'Vector': v, 'Scale': 1., 'Mortar Size': gap, 'Mortar Smooth': .2, 'Brick Width': length, 'Row Height': width, 'Color1': (0, 0, 0, 1), 'Color2': (1, 1, 1, 1), 'Mortar': (.5, .5, .5, 1)}, offset=0.)
    each = n.new('VectorMath', {0: br.outputs['Color'], 'Scale': 23.}, operation='SCALE').outputs[0]
    g = n.noise(n.new('VectorMath', {0: v, 1: (1.1, 17, 1), 2: each}, operation='MULTIPLY_ADD').outputs[0], 2.4, 12., .68, .6)
    tone = n.new('MapRange', {0: br.outputs['Color'], 'To Min': 1 - contrast / 2, 'To Max': 1 + contrast / 2}).outputs[0]
    col = n.new('HueSaturation', {'Color': n.ramp(g, [(.3, a), (.5, b), (.7, c)]), 'Value': tone}).outputs[0]
    n.set(Base_Color=n.mix(br.outputs['Fac'], col, rgb(gap_color)), Roughness=rough)
    n.bump(n.math('SUBTRACT', n.math('MULTIPLY', g, .35), br.outputs['Fac']), bump, .0015)


def _tiles(n, color, size=.3, height=None, joint=(150, 145, 138), gap=.004, rough=.3, turn=0, bond=0., vary=.06, coat=0., bump=.4, mottle=.15):
    """Tiles, brick (bond=.5 with height) and cut stone."""
    c = np.array(color, float); v = n.flat(turn)
    br = n.new('TexBrick', {'Vector': v, 'Scale': 1., 'Mortar Size': gap, 'Mortar Smooth': .3, 'Brick Width': size, 'Row Height': height or size, 'Color1': rgb(c * (1 - vary)), 'Color2': rgb(np.minimum(255, c * (1 + vary))), 'Mortar': rgb(joint)}, offset=bond)
    g = n.noise(v, 9., 7.)
    n.set(Base_Color=n.mix(mottle * 2, br.outputs['Color'], n.ramp(g, [(.25, (.25, .25, .25, 1)), (.75, (.75, .75, .75, 1))]), 'OVERLAY'), Roughness=rough, Coat_Weight=coat)
    n.bump(n.math('SUBTRACT', n.math('MULTIPLY', g, .4), br.outputs['Fac']), bump, .003)


def _fabric(n, color, weave=380., rough=.95, sheen=.25, bump=.8):
    a, b, c = _shades(color, (.88, 1, 1.08)); v = n.place()
    g = n.math('ADD', n.math('MULTIPLY', n.noise(v, 5., 3.), .4), n.math('MULTIPLY', n.noise(v, weave, 3.), .6))
    n.set(Base_Color=n.ramp(g, [(.35, a), (.5, b), (.65, c)]), Roughness=rough, Sheen_Weight=sheen, Specular_IOR_Level=.2); n.bump(g, bump, .0025)


def _checks(n, color, second=(235, 230, 220), size=.05, rough=.95, stripes=False):
    """Gingham, or stripes."""
    s = n.new('SeparateXYZ', {0: n.place()}).outputs
    def band(i):
        return n.math('GREATER_THAN', n.math('PINGPONG', s[i], size), size / 2)
    f = band(0) if stripes else n.math('MULTIPLY', n.math('ADD', band(0), band(1)), .5)
    n.set(Base_Color=n.mix(f, rgb(second), rgb(color)), Roughness=rough); n.bump(n.noise(n.place(), 600.), .4)


def _stone(n, color, rough=.85, scale=1., bump=.6, vary=.2):
    """Plaster, concrete, granite, sandstone: raise scale for a finer grain."""
    a, b, c = _shades(color, (1 - vary, 1, 1 + vary)); v = n.place(world=True)
    g = n.math('ADD', n.math('MULTIPLY', n.noise(v, 3. * scale, 10., .6), .6), n.math('MULTIPLY', n.noise(v, 60. * scale, 6.), .4))
    n.set(Base_Color=n.ramp(g, [(.35, a), (.5, b), (.65, c)]), Roughness=rough); n.bump(g, bump, .004)


def _brushed(n, color, rough=.3, scale=1., wear=.12):
    """Sheet metal: steel tables, pots, appliances."""
    v = n.place((2 * scale, 90 * scale, 90 * scale)); g = n.noise(v, 6., 6.); s = n.noise(n.place(), 6., 5.)
    n.set(Base_Color=rgb(color), Metallic=1., Roughness=n.math('ADD', rough - wear / 2, n.math('MULTIPLY', n.math('ADD', n.math('MULTIPLY', g, .4), n.math('MULTIPLY', s, .6)), wear))); n.bump(g, .04, .0005)


def _glass(n, color=(255, 255, 255), rough=0., solid=.0, reflect=.08):
    """Thin glass: see-through without bending the view, and it lets light pass. solid adds a body color (0 to 1)."""
    t = n.t; out = next(x for x in t.nodes if x.type == 'OUTPUT_MATERIAL')
    clear = n.new('BsdfTransparent', {0: rgb(color)}).outputs[0]
    if rough:
        clear = n.new('MixShader', {0: min(1, rough), 1: clear, 2: n.new('BsdfTranslucent', {0: rgb(color)}).outputs[0]}).outputs[0]
    if solid:
        clear = n.new('MixShader', {0: solid, 1: clear, 2: n.new('BsdfDiffuse', {0: rgb(color)}).outputs[0]}).outputs[0]
    gloss = n.new('BsdfAnisotropic', {'Roughness': rough}).outputs[0]
    # Seen from behind, Blender takes glass for the inside of a solid block, which mirrors everything and turns bottles black.
    ior = n.math('SUBTRACT', 1.5, n.math('MULTIPLY', n.new('NewGeometry').outputs['Backfacing'], 1.5 - 1 / 1.5))
    f = n.math('ADD', n.new('Fresnel', {'IOR': ior}).outputs[0], reflect - .04)
    t.links.new(n.new('MixShader', {0: f, 1: clear, 2: gloss}).outputs[0], out.inputs[0]); t.nodes.remove(n.b)


def _wicker(n, color, size=.034, height=.01):
    c = np.array(color, float)
    br = n.new('TexBrick', {'Vector': n.flat(), 'Scale': 1., 'Mortar Size': .0016, 'Mortar Smooth': 1., 'Brick Width': size, 'Row Height': height, 'Color1': rgb(c), 'Color2': rgb(c * .82), 'Mortar': rgb(c * .3)}, offset=.5)
    n.set(Base_Color=br.outputs['Color'], Roughness=.6); n.bump(n.math('SUBTRACT', 1., br.outputs['Fac']), 1., .006)


def _leafy(n, color, second=None, rough=.6):
    n.set(Base_Color=n.ramp(n.noise(n.place(), 14.), [(.35, rgb(color)), (.65, rgb(second or [min(255, v * 1.7) for v in color]))]), Roughness=rough)


KINDS = dict(plain=_plain, wood=_wood, planks=_planks, tiles=_tiles, fabric=_fabric, checks=_checks, stone=_stone, brushed=_brushed, glass=_glass, wicker=_wicker, leafy=_leafy)


def material(name, kind='plain', **options):
    """Defines a material. Colors are (r, g, b) from 0 to 255; planks, wood and fabric also take two or three colors."""
    if kind not in KINDS:
        raise ValueError(f'{name}: there is no kind {kind!r}; choose from {", ".join(KINDS)}')
    n = _Nodes(name); KINDS[kind](n, **options); _materials[name] = n.m
    return n.m


def image_material(image, rough=.6, bump=.15, name=None, brightness=1., saturation=1., size=None, turn=0):
    """textures/<image> as a material, for parts with UVs such as picture(). With size = (width, height) in meters it
    repeats over whole walls and floors instead: a clean piece of real wallpaper, planks or stone."""
    key = f'{image} {rough} {bump} {brightness} {saturation} {size} {turn}'
    if key in _materials:
        return _materials[key]
    f = image if os.path.isabs(image) else os.path.join(WORK, 'textures', image)
    if not os.path.exists(f):
        raise FileNotFoundError(f'{f} is missing. Make it with the texture tool.')
    n = _Nodes(name or os.path.splitext(os.path.basename(image))[0])
    where = {'Vector': n.new('VectorMath', {0: n.flat(turn), 1: (1 / size[0], 1 / size[1], 1)}, operation='MULTIPLY').outputs[0]} if size else {}
    i = n.new('TexImage', where, image=bpy.data.images.load(f, check_existing=True)).outputs[0]
    n.set(Base_Color=n.new('HueSaturation', {'Color': i, 'Value': brightness, 'Saturation': saturation}).outputs[0], Roughness=rough, Specular_IOR_Level=.3)
    if bump:
        n.bump(n.new('RGBToBW', {0: i}).outputs[0], bump, .001)
    _materials[key] = n.m
    if name:
        _materials[name] = n.m
    return n.m


def _scan_material():
    if 'scan colors' not in _materials:
        n = _Nodes('scan colors'); n.set(Base_Color=n.new('VertexColor', layer_name='scan').outputs[0], Roughness=.8); _materials['scan colors'] = n.m
    return _materials['scan colors']


PRESETS = dict(
    white=('plain', dict(color=(238, 235, 228), rough=.4)), black=('plain', dict(color=(22, 22, 23), rough=.4)), gray=('plain', dict(color=(128, 128, 126), rough=.5)),
    wall=('plain', dict(color=(232, 228, 218), rough=.92, bump=.08)), ceiling=('plain', dict(color=(238, 235, 229), rough=.95)),
    steel=('brushed', dict(color=(196, 196, 194))), chrome=('plain', dict(color=(225, 225, 225), rough=.08, metal=1., bump=0, worn=.15)), iron=('plain', dict(color=(32, 30, 29), rough=.5, metal=.6, bump=.25)),
    brass=('plain', dict(color=(190, 150, 80), rough=.3, metal=1.)), copper=('plain', dict(color=(200, 120, 85), rough=.3, metal=1.)),
    oak=('wood', dict(color=((150, 114, 76), (182, 146, 102), (202, 170, 126)))), pine=('wood', dict(color=((190, 140, 84), (214, 168, 110), (228, 190, 138)))), walnut=('wood', dict(color=((58, 32, 20), (98, 58, 36), (128, 80, 50)))),
    parquet=('planks', dict(color=((150, 114, 76), (182, 146, 102), (202, 170, 126)), width=.19, length=1.9)),
    glass=('glass', {}), frosted=('glass', dict(color=(225, 232, 230), rough=.6)), brown_glass=('glass', dict(color=(120, 62, 20), solid=.1)), green_glass=('glass', dict(color=(90, 130, 70), solid=.1)),
    linen=('fabric', dict(color=(178, 166, 146))), cardboard=('plain', dict(color=(176, 134, 92), rough=.9, bump=.12, grain=90.)), paper=('plain', dict(color=(236, 233, 226), rough=.9)),
    concrete=('stone', dict(color=(150, 147, 141))), sandstone=('stone', dict(color=(196, 172, 132))), limestone=('stone', dict(color=(208, 200, 182))), granite=('stone', dict(color=(130, 128, 126), scale=3.)), marble=('stone', dict(color=(230, 228, 222), rough=.3, bump=.05, vary=.07)),
    brick=('tiles', dict(color=(150, 78, 58), size=.25, height=.075, gap=.01, joint=(176, 168, 154), bond=.5, rough=.9, vary=.18)), asphalt=('stone', dict(color=(70, 70, 72), scale=6.)), grass=('stone', dict(color=(84, 106, 50), scale=8., vary=.4)),
    needles=('leafy', dict(color=(24, 50, 26))), leaves=('leafy', dict(color=(46, 78, 30))), bark=('stone', dict(color=(78, 58, 42), scale=4., bump=1.)), wicker=('wicker', dict(color=(168, 134, 96))))


# ---------------------------------------------------------------- light, camera, look
def _place_light(o, at, aim):
    M = _frames[-1]; o.location = M @ Vector(at)
    if aim is not None:
        o.rotation_euler = (M @ Vector(aim) - M @ Vector(at)).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.collection.objects.link(o)


def light(name, at, watts, kind='POINT', color=(255, 214, 170), size=.05, aim=None, angle=100, visible=False):
    """kind POINT, SPOT (aim, angle) or AREA (aim, size = (width, height)). Area lights stand in for windows, lamps
    behind the camera and light bounced from rooms that are not modelled; they stay out of sight and reflections."""
    l = bpy.data.lights.new(name, kind); l.energy = watts; l.color = rgb(color)[:3]
    if kind == 'AREA':
        l.shape = 'RECTANGLE'; l.size, l.size_y = size if isinstance(size, (tuple, list)) else (size, size)
    else:
        l.shadow_soft_size = size
    if kind == 'SPOT':
        l.spot_size = math.radians(angle); l.spot_blend = .8
    o = bpy.data.objects.new(name, l); _place_light(o, at, aim)
    o.visible_camera = visible
    if kind == 'AREA':
        o.visible_glossy = visible
    return o


def sun(elevation, direction, strength=3., color=(255, 244, 228), softness=.53):
    """Sunlight. direction is where the sun stands, in degrees counterclockwise from +x."""
    l = bpy.data.lights.new('Sun', 'SUN'); l.energy = strength; l.color = rgb(color)[:3]; l.angle = math.radians(softness)
    o = bpy.data.objects.new('Sun', l); a, e = math.radians(direction), math.radians(elevation)
    _place_light(o, (math.cos(a) * math.cos(e) * 30, math.sin(a) * math.cos(e) * 30, math.sin(e) * 30), (0, 0, 0))
    return o


def sky(color=(135, 170, 215), strength=1., horizon=None):
    """The surroundings: one color, or a gradient from `horizon` up to `color`."""
    s = bpy.context.scene; w = bpy.data.worlds.new('Sky'); s.world = w
    if not w.node_tree:
        w.use_nodes = True
    t = w.node_tree; b = next(n for n in t.nodes if n.type == 'BACKGROUND'); b.inputs[0].default_value = rgb(color); b.inputs[1].default_value = strength
    if horizon:
        g = t.nodes.new('ShaderNodeTexCoord'); x = t.nodes.new('ShaderNodeSeparateXYZ'); r = t.nodes.new('ShaderNodeValToRGB')
        r.color_ramp.elements[0].color = rgb(horizon); r.color_ramp.elements[1].color = rgb(color); r.color_ramp.elements[1].position = .5
        t.links.new(g.outputs['Generated'], x.inputs[0]); t.links.new(x.outputs[2], r.inputs[0]); t.links.new(r.outputs[0], b.inputs[0])


def camera(name, at, aim, lens=24, level=True):
    """A named view. level keeps vertical lines upright, as in architecture photos."""
    c = bpy.data.cameras.new(name); c.lens = lens; c.clip_start = .03; o = bpy.data.objects.new(name, c)
    a, b = Vector(at), Vector(aim); d = b - a; flat = Vector((d.x, d.y, 0))
    if level and flat.length > .3 * d.length:
        o.rotation_euler = flat.to_track_quat('-Z', 'Y').to_euler(); c.shift_y = d.z / flat.length * lens / 36
    else:
        o.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    o.location = a; bpy.context.scene.collection.objects.link(o)
    return o


def look(exposure=0., contrast='AgX - Medium High Contrast', white=6500):
    """Brightness in stops, and the light temperature (K) that should come out neutral: about 3500 to 5000 for lamp light."""
    v = bpy.context.scene.view_settings; v.exposure = exposure
    try:
        v.look = contrast
    except TypeError:
        v.look = 'None'
    v.use_white_balance = True; v.white_balance_temperature = white


def hide(*prefixes):
    """Keeps parts whose names start with these out of the render, such as the ceiling in a view from above."""
    for o in bpy.context.scene.objects:
        if o.name.startswith(prefixes):
            o.hide_render = True


__all__ = [n for n, v in list(globals().items()) if not n.startswith('_') and getattr(v, '__module__', None) == __name__] + ['math', 'random', 'np', 'PRESETS']
