"""Prints the color of the scan around points, for choosing materials.

color WORK X Y Z [RADIUS] [X Y Z RADIUS ...]     (RADIUS is needed when there are several)

Colors include the light of the place: under warm lamps a white wall reads as beige.
"""
import argparse, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spolia


def around(points, colors, center, radius):
    c = colors[np.linalg.norm(points - center, axis=1) < radius]
    return (None, 0) if not len(c) else (np.percentile(c, [20, 50, 80], 0).round().astype(int), len(c))


def main():
    ap = argparse.ArgumentParser(prog='color', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('work'); ap.add_argument('numbers', nargs='+', type=float)
    a = spolia.arguments(ap); v = a.numbers
    if len(v) == 3:
        v = v + [.1]
    if len(v) % 4:
        ap.error('give X Y Z RADIUS for each point')
    p, c, _, _ = spolia.Work(a.work).cloud()
    for x, y, z, r in np.reshape(v, (-1, 4)):
        q, n = around(p, c, [x, y, z], r)
        print(f'{x:g} {y:g} {z:g}: ' + ('no points' if q is None else f'rgb{tuple(q[1].tolist())}, dark {tuple(q[0].tolist())}, light {tuple(q[2].tolist())}, {n} points'))


if __name__ == '__main__':
    main()
