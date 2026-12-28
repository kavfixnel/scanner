"""Measures how well WORK/model.blend fits the scan.

compare WORK [--within 0.05] [--x A B] [--y A B] [--z A B]

Prints how much of the scan lies near the model, where scanned things are missing in the model, and which parts of
the model have nothing scanned near them, which usually means that they are in the wrong place. Parts that the scan
could not see (behind furniture, glass, dark or shiny things) show up there too, so check with a photo first.
"""
import argparse, math, os, sys
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia


def model_mesh():
    """Vertices, faces and the part name of every face of everything that is rendered."""
    dg = bpy.context.evaluated_depsgraph_get(); vs, fs, owner = [], [], []
    for o in bpy.context.scene.objects:
        if o.type not in ('MESH', 'CURVE') or o.get('skip_compare'):
            continue
        e = o.evaluated_get(dg); me = e.to_mesh(); n = len(vs)
        vs += [e.matrix_world @ v.co for v in me.vertices]; fs += [[n + i for i in p.vertices] for p in me.polygons]; owner += [o.name] * len(me.polygons)
        e.to_mesh_clear()
    return vs, fs, owner


def missing(points, distance, near, cell=.4, most=12):
    """The places with the most scanned points that are far from the model: center, count and typical distance."""
    p, d = points[distance > near], distance[distance > near]
    if not len(p):
        return []
    g = np.floor(p / cell).astype(int); _, where, n = np.unique(g, axis=0, return_inverse=True, return_counts=True); where = where.ravel()
    return [(np.median(p[where == i], 0), int(n[i]), float(np.median(d[where == i]))) for i in np.argsort(-n)[:most] if n[i] > 3]


def floating(vs, fs, owner, points, near=.12):
    """Parts whose surface has hardly any scanned point nearby, with the share that has."""
    t = KDTree(len(points))
    for i, p in enumerate(points):
        t.insert(p, i)
    t.balance(); parts = {}
    for f, o in zip(fs, owner):
        parts.setdefault(o, []).append(f)
    out = []; rng = np.random.default_rng(0)
    for name, faces in parts.items():
        tri = np.array([[vs[f[0]], vs[f[i]], vs[f[i + 1]]] for f in faces for i in range(1, len(f) - 1)], float)
        area = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1)
        if not area.sum():
            continue
        k = tri[rng.choice(len(tri), 80, p=area / area.sum())]; u, v = rng.uniform(size=(2, 80, 1))
        u, v = np.where(u + v > 1, 1 - u, u), np.where(u + v > 1, 1 - v, v)
        c = k[:, 0] + u * (k[:, 1] - k[:, 0]) + v * (k[:, 2] - k[:, 0])
        share = np.mean([t.find(q)[2] < near for q in c])
        if share < .1:
            out.append((name, float(share)))
    return out


def main():
    ap = argparse.ArgumentParser(prog='compare', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('--within', type=float, default=.05)
    for a in 'xyz':
        ap.add_argument('--' + a, nargs=2, type=float, metavar=('A', 'B'), default=(-math.inf, math.inf))
    a = spolia.arguments(ap); w = spolia.Work(a.work)
    if not os.path.exists(w.file('model.blend')):
        raise SystemExit('There is no model.blend. Run build first.')
    bpy.ops.wm.open_mainfile(filepath=w.file('model.blend'))
    p = w.cloud()[0]
    p = p[np.all([(p[:, i] >= l[0]) & (p[:, i] <= l[1]) for i, l in enumerate((a.x, a.y, a.z))], 0)]
    if not len(p):
        raise SystemExit('There are no points within these limits')
    q = p[np.random.default_rng(0).permutation(len(p))[:40000]]
    vs, fs, owner = model_mesh()
    if not fs:
        raise SystemExit('The model has no parts')
    tree = BVHTree.FromPolygons(vs, fs); d = np.array([tree.find_nearest(v)[3] for v in q])
    print(f'{(d < a.within).mean() * 100:.0f}% of the scan lies within {a.within * 100:.0f} cm of the model (median {np.median(d) * 100:.1f} cm, 90% within {np.percentile(d, 90) * 100:.0f} cm)')
    gaps = missing(q, d, max(.08, a.within))
    if gaps:
        print('Scanned but not modelled, largest first (x, y, z):')
        for c, n, far in gaps:
            print(f'  {c[0]:6.2f} {c[1]:6.2f} {c[2]:6.2f}  {n / len(q) * 100:4.1f}% of the scan, {far * 100:.0f} cm away')
    odd = floating(vs, fs, owner, p[np.random.default_rng(1).permutation(len(p))[:200000]])
    if odd:
        print(f'Parts with nothing scanned near them ({len(odd)}): ' + ', '.join(n for n, _ in odd[:40]))


if __name__ == '__main__':
    main()
