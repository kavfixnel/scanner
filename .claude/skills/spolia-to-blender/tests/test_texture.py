import os, unittest
import numpy as np
import spolia, synthetic, texture
from synthetic import expected, run


def text(p):
    return ','.join(f'{v:.4f}' for v in expected(p))


class Pieces(unittest.TestCase):
    def test_sampling_between_pixels(self):
        a = np.zeros((3, 3, 3)); a[1, 1] = 100
        np.testing.assert_allclose(texture.sample(a, np.array([1.5, 2., 1.5]), np.array([1.5, 1.5, 2.]))[:, 0], [100, 50, 50], atol=.2)

    def test_holes_are_filled_from_around(self):
        im = np.full((33, 20, 3), 80.); seen = np.ones((33, 20), bool); seen[10:20, 5:15] = False; im[~seen] = 0
        np.testing.assert_allclose(texture.fill_holes(im, seen), 80, atol=1); self.assertIs(texture.fill_holes(im, seen | True), im)

    def test_even_light_keeps_the_pattern(self):
        y, x = np.mgrid[0:120, 0:120]; pattern = 100 + 40 * ((x // 3 + y // 3) % 2); im = (pattern * (1 + x / 120.))[..., None].repeat(3, 2)
        out = texture.even_light(im); left, right = out[30:90, 15:45].mean(), out[30:90, 75:105].mean(); self.assertLess(abs(left / right - 1), .08); self.assertGreater(out[60, 30:60].std(), 12)

    def test_brightness_of_overlapping_pictures_is_matched(self):
        base = np.random.default_rng(0).uniform(60, 150, (10, 10, 3)); k = np.ones((10, 10), bool); g = texture.match_brightness([(k, base), (k, base * 1.5)])
        np.testing.assert_allclose(g[0] / g[1], 1.5, rtol=.02); np.testing.assert_allclose(texture.match_brightness([(k, base)]), 1)

    def test_pictures_without_overlap_are_left_alone(self):
        a = np.zeros((10, 10), bool); a[:5] = True; im = np.full((10, 10, 3), 90.); np.testing.assert_allclose(texture.match_brightness([(a, im), (~a, im * 2)]), 1, atol=1e-6)

    def test_what_stands_in_front_is_left_out(self):
        # camera 0 looks straight at the wall y = 0 but a pole hides the middle; camera 1 sees the middle from the side
        R = np.stack([[1, 0, 0], [0, 0, -1], [0, 1, 0]], 1).astype(float); cams = {i: spolia.Camera(R, [x, -2, 0], 200, 200, 160, 120, 320, 240) for i, x in ((0, 0), (1, .7))}
        pole = np.array([[x, -1, z] for x in np.arange(-.05, .06, .01) for z in np.arange(-1, 1, .01)]); pictures = {0: np.full((240, 320, 3), 100.), 1: np.full((240, 320, 3), 100.)}
        for i, c in cams.items():
            u, v, _ = c.project(pole); ok = (u > 0) & (v > 0) & (u < 320) & (v < 240); pictures[i][v[ok].astype(int), u[ok].astype(int)] = [255, 0, 0]
        corners = [(-.3, 0, .3), (.3, 0, .3), (-.3, 0, -.3)]
        im, seen, used = texture.rectify(corners, cams, pictures.get, pole, 60); self.assertEqual(used, [0, 1]); self.assertTrue(seen.all()); np.testing.assert_allclose(im, 100, atol=1)
        im, seen, _ = texture.rectify(corners, {0: cams[0]}, pictures.get, pole, 60); self.assertFalse(seen[30, 30]); self.assertTrue(seen[30, 3])

    def test_corners_must_be_a_rectangle(self):
        with self.assertRaisesRegex(SystemExit, 'right angle'):
            texture.rectify([(0, 0, 1), (1, 0, 1), (1, 0, 0)], {}, None, np.zeros((0, 3)))


class Tool(unittest.TestCase):
    def test_picture_on_the_wall(self):
        work = synthetic.shared_work()[0]; out = run(texture, work, 'art', '--corners', text((1.5, 3, 1.6)), text((2.5, 3, 1.6)), text((1.5, 3, 1.0)), '--size', '200')
        self.assertIn('100% seen', out); im = spolia.read_image(os.path.join(work, 'textures', 'art.png')).astype(float); self.assertEqual(im.shape, (120, 200, 3))
        for y, x, c in ((30, 50, synthetic.RED), (30, 150, synthetic.RED), (90, 50, synthetic.RED), (90, 150, synthetic.GREEN)):
            np.testing.assert_allclose(im[y - 10:y + 10, x - 20:x + 20].mean((0, 1)), c, atol=20)

    def test_a_surface_seen_from_behind(self):
        with self.assertRaisesRegex(SystemExit, 'No picture shows'):
            run(texture, synthetic.shared_work()[0], 'x', '--corners', text((2.5, 3, 1.6)), text((1.5, 3, 1.6)), text((2.5, 3, 1.0)))
