"""Lists the things in WORK/model.blend and finds those that would look wrong when others are deleted.

things WORK [--find TEXT]

Prints every thing by area with its size and place, then: things that touch nothing (they hang in the air) and
names that say nothing. Each entry is one object in Blender.
"""
import argparse, os, re, sys
import bpy
import numpy as np
from mathutils.bvhtree import BVHTree
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia


def mesh_of(o):
    v = np.empty(len(o.data.vertices) * 3, np.float32); o.data.vertices.foreach_get('co', v)
    M = np.array(o.matrix_world); return v.reshape(-1, 3) @ M[:3, :3].T + M[:3, 3]


def hanging(objects, near=.012):
    """Names of the things that are further than this from everything else."""
    P = {o.name: mesh_of(o) for o in objects}; lo = {n: p.min(0) for n, p in P.items()}; hi = {n: p.max(0) for n, p in P.items()}
    trees, out = {}, []
    def tree(o):
        if o.name not in trees:
            trees[o.name] = BVHTree.FromPolygons(P[o.name].tolist(), [list(f.vertices) for f in o.data.polygons])
        return trees[o.name]
    for o in objects:
        others = [q for q in objects if q is not o and (lo[q.name] < hi[o.name] + near).all() and (hi[q.name] > lo[o.name] - near).all()]
        p = P[o.name]; low = p[np.argsort(p[:, 2])[:60]]; some = np.concatenate([low, p[::max(1, len(p) // 250)]])
        def touches(q):
            if tree(o).overlap(tree(q)):
                return True
            t = tree(q); r = P[q.name][::max(1, len(P[q.name]) // 250)]
            return any(t.find_nearest(v.tolist(), near)[0] for v in some) or any(tree(o).find_nearest(v.tolist(), near)[0] for v in r)
        if not any(touches(q) for q in others):
            out.append(o.name)
    return out


def vague(name):
    """Names that would not tell the owner what the thing is."""
    return bool(re.fullmatch(r'(thing|object|part|box|item|stuff|cube|cylinder|mesh|picture|card)s?( \d+)?', name.strip(), re.I))


def main():
    ap = argparse.ArgumentParser(prog='things', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('--find', default='')
    a = spolia.arguments(ap); w = spolia.Work(a.work)
    if not os.path.exists(w.file('model.blend')):
        raise SystemExit('There is no model.blend. Run build first.')
    bpy.ops.wm.open_mainfile(filepath=w.file('model.blend'))
    objects = [o for o in bpy.context.scene.objects if o.type == 'MESH' and len(o.data.polygons)]
    groups = {}
    for o in objects:
        groups.setdefault(o.users_collection[0].name, []).append(o)
    print(f'{len(objects)} things in {len(groups)} areas')
    for g, os_ in groups.items():
        shown = [o for o in os_ if a.find.lower() in o.name.lower()]
        if shown:
            print(f'{g} ({len(os_)})')
        for o in sorted(shown, key=lambda o: o.name):
            p = mesh_of(o); lo, hi = p.min(0), p.max(0)
            print(f'  {o.name:34s} ' + '  '.join(f'{k} {x:.2f} to {y:.2f}' for k, x, y in zip('xyz', lo, hi)))
    if (h := hanging(objects)):
        print(f'Touch nothing, so they hang in the air ({len(h)}): ' + ', '.join(h))
    if (v := [o.name for o in objects if vague(o.name)]):
        print(f'Names that say nothing ({len(v)}): ' + ', '.join(v))


if __name__ == '__main__':
    main()
