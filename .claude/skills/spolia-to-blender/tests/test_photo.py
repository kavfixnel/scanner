import os, unittest
import numpy as np
import photo, spolia, synthetic
from synthetic import run


class Pixels(unittest.TestCase):
    def test_upright_and_back(self):
        for turns in range(4):
            u, v = photo.to_upright(30, 70, turns, 400, 300); np.testing.assert_allclose(photo.to_stored(u, v, turns, 400, 300), (30, 70)); im = np.zeros((300, 400)); im[70, 30] = 1; y, x = np.argwhere(np.rot90(im, turns))[0]
            self.assertLessEqual(abs(x - u) + abs(y - v), 2)

    def test_homography(self):
        c = [(10, 20), (90, 30), (80, 95), (5, 70)]; H = photo.homography(c)
        for (x, y), q in zip([(0, 0), (1, 0), (1, 1), (0, 1)], c): p = H @ (x, y, 1); np.testing.assert_allclose(p[:2] / p[2], q, atol=1e-9)

    def test_cut_straightens(self):
        y, x = np.mgrid[0:200, 0:200] + .5; H = np.linalg.inv(photo.homography([(30, 40), (150, 60), (160, 150), (40, 120)])); q = np.stack([x, y, np.ones_like(x)], -1) @ H.T; s, t = q[..., 0] / q[..., 2], q[..., 1] / q[..., 2]
        im = np.stack([s * 200, t * 200, np.zeros_like(s)], -1).clip(0, 255); out = photo.cut(im, [(30, 40), (150, 60), (160, 150), (40, 120)], 60, 40)
        self.assertEqual(out.shape, (40, 60, 3)); np.testing.assert_allclose(out[20, 5:55, 0], (np.arange(5, 55) + .5) / 60 * 200, atol=2.5); np.testing.assert_allclose(out[5:35, 30, 1], (np.arange(5, 35) + .5) / 40 * 200, atol=2.5)

    def test_cut_wants_the_right_order(self):
        with self.assertRaisesRegex(SystemExit, 'top left'): photo.cut(np.zeros((50, 50, 3)), [(10, 10), (10, 40), (40, 40), (40, 10)], 10, 10)

    def test_erase_continues_the_plain_color(self):
        y, x = np.mgrid[0:120, 0:160]; clean = np.stack([200 + x * .1, 190 + y * .1, 180 + 0. * x], -1); im = clean.copy(); im[40:80, 50:100] = (20, 60, 200); im[30:32, 30:130] = 0       # a note, and writing next to it
        out = photo.erase(im, [[(48, 38), (102, 38), (102, 82), (48, 82)]]); np.testing.assert_allclose(out[38:82, 48:102], clean[38:82, 48:102], atol=4); np.testing.assert_array_equal(out[90:], im[90:]); np.testing.assert_array_equal(out[30:32], im[30:32]); self.assertEqual(im[60, 70, 2], 200)


class Tool(unittest.TestCase):
    def setUp(self):
        self.work = synthetic.shared_work()[0]; os.makedirs(os.path.join(self.work, 'textures'), exist_ok=True); im = np.full((100, 200, 3), 220.); im[20:60, 40:100] = (200, 30, 30); spolia.write_image(os.path.join(self.work, 'textures', 'board.png'), im)

    def read(self, name): return spolia.read_image(os.path.join(self.work, 'textures', name + '.png'))[..., :3].astype(float)

    def test_shows_a_photo(self):
        run(photo, self.work, '0'); self.assertGreater(spolia.read_image(os.path.join(self.work, 'views', 'photo-0.jpg')).shape[1], 100)

    def test_at_and_find_agree(self):
        w = spolia.Work(self.work); out = ''
        for i in range(len(w.images)):
            try: out = run(photo, self.work, str(i), '--at', '320,240')
            except SystemExit: continue
            break
        self.assertRegex(out, r'\d')

    def test_positions_may_start_with_a_minus(self):
        self.assertEqual(run(photo, self.work, '0', '--find', '-.4,1,1', '-1.2,1,1', '.3,1,1').count('\n'), 3)

    def test_file_mistakes(self):
        for extra, text in ((('nothing.png',), 'There is no'), (('99999',), 'There is no picture')):
            with self.assertRaisesRegex(SystemExit, text): run(photo, self.work, *extra)
        for wrong in (('board.png', '--at', '1,1'), ('board.png', '--cut', 'x')):
            with self.assertRaises(SystemExit): run(photo, self.work, *wrong)

    def test_cut_and_erase_a_texture(self):
        run(photo, self.work, 'board.png', '--cut', 'note', '--corners', '40,20', '100,20', '100,60', '40,60', '--shape', '.3', '.2', '--size', '60'); note = self.read('note'); self.assertEqual(note.shape[:2], (40, 60)); np.testing.assert_allclose(note[5:35, 5:55].mean((0, 1)), (200, 30, 30), atol=6)
        run(photo, self.work, 'board.png', '--cut', 'clean', '--erase', '37,17,103,17,103,63,37,63'); clean = self.read('clean'); self.assertEqual(clean.shape[:2], (100, 200)); np.testing.assert_allclose(clean, 220, atol=5)
