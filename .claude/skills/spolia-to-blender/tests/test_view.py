import os, unittest
import numpy as np
import color, spolia, synthetic, view
from synthetic import expected, run

ALL = [(-np.inf, np.inf)] * 3
FAR = np.array([[-2.8] * 3, [2.8] * 3])                          # makes the picture large enough that no label hides a point


class View(unittest.TestCase):
    def draw(self, points, look, colors=None, limits=ALL):
        p = np.array(points, float); c = np.full((len(p), 3), 200.) if colors is None else np.array(colors, float)
        return view.draw(p, c, look, limits, 100)

    def test_up_and_right_in_each_direction(self):
        for look, right, up in (('down', 1, 2), ('north', 1, 3), ('south', -1, 3), ('east', -2, 3), ('west', 2, 3)):
            a, b = abs(right) - 1, up - 1; p = np.zeros((2, 3)); p[1, a] = np.sign(right) * 1; p[1, b] = 1; p = np.concatenate([p + .25, FAR])
            im = self.draw(p, look, [[0, 0, 200], [200, 0, 0]] + [[90, 90, 90]] * 2)
            red = np.argwhere((im[..., 0] > 200) & (im[..., 1] < 100)).mean(0); blue = np.argwhere((im[..., 2] > 200) & (im[..., 1] < 100)).mean(0)
            self.assertLess(red[0], blue[0], look); self.assertGreater(red[1], blue[1], look)

    def test_nearer_points_cover_farther_ones(self):
        for look, near in (('down', [0, 0, 2]), ('up', [0, 0, -2]), ('north', [0, -2, 0]), ('south', [0, 2, 0]), ('east', [-2, 0, 0]), ('west', [2, 0, 0])):
            for order in (1, -1):
                im = self.draw(np.concatenate([np.array([[0, 0, 0], near])[::order] + .25, FAR]), look, [[200, 0, 0], [0, 200, 0]][::order] + [[90, 90, 90]] * 2); self.assertTrue(((im[..., 1] > 200) & (im[..., 0] < 100)).any(), look)
                self.assertFalse(((im[..., 0] > 200) & (im[..., 1] < 100)).any(), look)

    def test_limits(self):
        with self.assertRaisesRegex(SystemExit, 'no points'):
            self.draw([[0, 0, 0]], 'down', limits=[(1, 2), ALL[0], ALL[0]])

    def test_time_colors(self):
        c = view.time_colors(np.array([0, 10.]), 10); self.assertGreater(c[0, 0], c[0, 2]); self.assertGreater(c[1, 2], 200)

    def test_standard_set_and_a_slice(self):
        work = synthetic.shared_work()[0]; out = run(view, work); self.assertEqual(len(out.splitlines()), 7)
        run(view, work, 'mine', '--look', 'north', '--y', '0', '9', '--by-time'); self.assertGreater(spolia.read_image(os.path.join(work, 'views', 'mine.png')).shape[1], 300)


class Color(unittest.TestCase):
    def test_colors_around_points(self):
        p, c = np.array([[0, 0, 0], [.05, 0, 0], [3, 0, 0]]), np.array([[10, 20, 30], [10, 20, 30], [99, 99, 99]])
        q, n = color.around(p, c, [0, 0, 0], .1); self.assertEqual((q[1].tolist(), n), ([10, 20, 30], 2)); self.assertEqual(color.around(p, c, [9, 9, 9], .1), (None, 0))

    def test_tool(self):
        x, y, z = expected([1.75, 3, 1.45]); out = run(color, synthetic.shared_work()[0], x, y, z, .1, 50, 50, 50, .1).splitlines()
        r, g, b = [int(v) for v in out[0].split('rgb(')[1].split(')')[0].split(',')]; np.testing.assert_allclose([r, g, b], synthetic.RED, atol=25); self.assertIn('no points', out[1])
