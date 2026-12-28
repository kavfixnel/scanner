import json, os, tempfile, unittest
import numpy as np
import prepare, spolia, synthetic
from synthetic import expected, run


class Drift(unittest.TestCase):
    def test_jumps(self):
        t = np.arange(40) / 10; p = np.stack([t * .8, 0 * t, 0 * t], 1); self.assertEqual(prepare.find_jumps(t, p), [])
        p[20:, 1] += .1; (at, by), = prepare.find_jumps(t, p)
        self.assertAlmostEqual(at, 2.0); self.assertAlmostEqual(by, .05, delta=.005)

    def test_a_dropped_frame_is_no_jump(self):
        t = np.delete(np.arange(40) / 10, [20, 21, 22]); self.assertEqual(prepare.find_jumps(t, np.stack([t, t, t], 1)), [])

    def test_skip(self):
        self.assertEqual(prepare.parse_spans('0-8,108.5-126'), [(0, 8), (108.5, 126)]); self.assertEqual(prepare.parse_spans(''), [])
        for bad in ('abc', '5', '9-3'):
            with self.assertRaises(SystemExit):
                prepare.parse_spans(bad)
        self.assertEqual(prepare.outside(np.array([0, 1, 2, 3.]), [(1, 2)]).tolist(), [True, False, False, True])

    def test_weighted_median(self):
        self.assertEqual(prepare.weighted_median([3, 1, 2], [1, 1, 1]), 2); self.assertEqual(prepare.weighted_median([3, 1, 2], [9, 1, 1]), 3)

    def blocks(self, bad=(), by=.1):
        m = np.full((8, 8), .01); n = np.full((8, 8), 5.)
        for b in bad:
            m[b, :] = m[:, b] = by
        return m, n

    def test_only_the_bad_block_is_suspicious(self):
        self.assertEqual(prepare.suspicious_blocks(*self.blocks()), []); self.assertEqual(prepare.suspicious_blocks(*self.blocks([3])), [3])
        self.assertEqual(prepare.suspicious_blocks(*self.blocks([3, 4])), [3, 4]); self.assertEqual(prepare.suspicious_blocks(*self.blocks([3], .03)), [])

    def test_little_evidence_is_not_enough(self):
        m, n = self.blocks([3]); n[3, :] = n[:, 3] = 0; n[3, 6] = n[6, 3] = 1; self.assertEqual(prepare.suspicious_blocks(m, n), [])
        self.assertEqual(prepare.suspicious_blocks(np.full((6, 6), np.nan), np.zeros((6, 6))), [])

    def test_frames_that_disagree(self):
        def frame(shift):
            c = spolia.Camera(np.eye(3), [0, 0, 0], 40, 40, 24, 18, 48, 36); p = spolia.rays(48, 36, 40, 40, 24, 18) * (2 + shift)
            n = spolia.depth_normals(p, .05); return c, p, n, np.abs(n).sum(-1) > 0
        self.assertAlmostEqual(float(np.median(prepare.compare_frames(frame(0), frame(.07)))), .07, places=5)
        m, n = prepare.disagreement([0, 1, 9, 10], [frame(0), frame(0), frame(.07), frame(.07)], 10, 5)
        self.assertAlmostEqual(m[0, 4], .07, places=5); self.assertAlmostEqual(m[0, 0], 0, places=5); self.assertEqual(n[0, 4], 4); self.assertTrue(np.isnan(m[1, 2]))


class Straightening(unittest.TestCase):
    def surface(self, axis, at, sign, size=(3, 2), start=(0, 0)):
        a, b = np.meshgrid(np.arange(0, size[0], .02) + start[0], np.arange(0, size[1], .02) + start[1]); p = np.empty((a.size, 3))
        o = [i for i in range(3) if i != axis]; p[:, axis] = at; p[:, o[0]] = a.ravel(); p[:, o[1]] = b.ravel(); n = np.zeros_like(p); n[:, axis] = sign
        return p, n

    def test_walls_are_turned_onto_the_axes(self):
        n = np.concatenate([self.surface(0, 0, 1)[1], self.surface(1, 0, 1)[1]])
        for angle in (0, 17, -30, 44):
            left = prepare.wall_turn(n @ spolia.turn_z(angle).T) + angle
            self.assertAlmostEqual((left + 45) % 90 - 45, 0, delta=.3)
        self.assertEqual(prepare.wall_turn(np.zeros((5, 3))), 0)

    def test_floor_is_the_lowest_large_surface(self):
        parts = [self.surface(2, -1.4, 1), self.surface(2, -.65, 1, (1.5, 1.4)), self.surface(2, -1.8, 1, (.2, .2))]
        self.assertAlmostEqual(prepare.floor_height(*map(np.concatenate, zip(*parts))), -1.4, places=3)

    def test_planes(self):
        parts = [self.surface(1, 2, -1), self.surface(1, 2.3, -1, (1, 1), (5, 0)), self.surface(0, 0, 1, (.3, .3))]
        a, b = prepare.find_planes(*map(np.concatenate, zip(*parts)), .02)
        self.assertEqual((a['axis'], a['faces'], a['at']), ('y', '-y', 2)); self.assertAlmostEqual(a['area'], 6, delta=.3); self.assertEqual(b['at'], 2.3); self.assertAlmostEqual(b['x'][0], 5, delta=.05)

    def test_fuser_averages_and_drops_what_was_hardly_seen(self):
        f = prepare.Fuser(.1)
        for i in range(70):
            f.add(np.array([[.05, .05, .02 + .02 * (i % 2)]]), np.array([[0, 0, 1.]]), np.array([[10. * (i % 2), 0, 0]]), i)
        f.add(np.array([[5., 5, -5]]), np.array([[0, 0, 1.]]), np.zeros((1, 3)), 0)
        p, n, c, t = f.result()
        np.testing.assert_allclose(p, [[.05, .05, .03]]); np.testing.assert_allclose(c, [[5, 0, 0]]); self.assertEqual(t.tolist(), [[0, 69]])
        with self.assertRaises(SystemExit):
            prepare.Fuser(.1).result()

    def test_ply(self):
        with tempfile.TemporaryDirectory() as d:
            prepare.write_ply(d + '/a.ply', np.ones((3, 3)), np.full((3, 3), 300)); b = open(d + '/a.ply', 'rb').read()
            self.assertIn(b'element vertex 3', b); self.assertEqual(len(b.split(b'end_header\n')[1]), 45); self.assertEqual(b[-1], 255)


class WholeRecording(unittest.TestCase):
    def check_room(self, work, within=.025):
        p, c, n, _ = spolia.Work(work).cloud(); room = p - expected([0, 0, 0])
        d = np.min(np.concatenate([np.abs(room), np.abs(room - synthetic.ROOM), np.abs(room - synthetic.CABINET[0]), np.abs(room - synthetic.CABINET[1])], 1), 1)
        self.assertGreater(len(p), 20000); self.assertLess(np.percentile(d, 95), within)
        self.assertLess(np.abs(np.percentile(room, 2, 0) - 0).max(), .06); self.assertLess(np.abs(np.percentile(room, 98, 0) - synthetic.ROOM).max(), .06)
        return room, c

    def test_room_is_straight_and_true_to_size(self):
        work, report, _ = synthetic.shared_work(); room, c = self.check_room(work)
        self.assertNotIn('JUMP', report); self.assertNotIn('SUGGESTION', report); self.assertNotIn('WARNING', report)
        x, z = np.mean(synthetic.PICTURE['x']) - .25, 1.45
        red = c[(np.abs(room - [x, 3, z]) < [.15, .05, .1]).all(1)].mean(0); np.testing.assert_allclose(red, synthetic.RED, atol=25)
        first = json.load(open(os.path.join(work, 'scan.json')))['planes']; walls = [p for p in first if p['axis'] != 'z']
        self.assertEqual(walls[0]['faces'], '-y'); self.assertAlmostEqual(walls[0]['at'], expected([0, 3, 0])[1], delta=.02)
        for f in ('cloud.ply', 'sheet.jpg'):
            self.assertTrue(os.path.exists(os.path.join(work, f)))

    def test_pictures_are_posed_in_the_scene(self):
        w = spolia.Work(synthetic.shared_work()[0]); self.assertEqual(len(w.images), 40)
        middle = expected([1.75, 3, 1.45]); seen = 0
        for i in range(len(w.images)):
            u, v, z = w.camera(i).project(middle)
            if z > 0 and 10 < u < 630 and 10 < v < 470:
                np.testing.assert_allclose(w.picture(i)[int(v), int(u)], synthetic.RED, atol=25); seen += 1
        self.assertGreater(seen, 2); self.assertEqual({w.camera(i).upright_turns() for i in range(40)}, {w.camera(0).upright_turns()})

    def test_version_1_without_photos(self):
        with tempfile.TemporaryDirectory() as d:
            report = run(prepare, synthetic.make(d + '/r', version=1, photos=False), d + '/w'); room, c = self.check_room(d + '/w')
            self.assertIn('format version 1', report); self.assertNotIn('WARNING', report); w = spolia.Work(d + '/w'); self.assertGreater(len(w.images), 3)
            seen = 0
            for i in range(len(w.images)):                       # a shifted video would miss the picture's edge
                for x, color in ((1.6, synthetic.RED), (1.4, synthetic.WALL)):
                    u, v, z = w.camera(i).project(expected([x, 3, 1.3]))
                    if z > 0 and 10 < u < 630 and 10 < v < 470:
                        np.testing.assert_allclose(w.picture(i)[int(v), int(u)], color, atol=40); seen += 1
            self.assertGreater(seen, 0)

    def test_a_shifted_stretch_is_reported_and_can_be_skipped(self):
        with tempfile.TemporaryDirectory() as d:
            r = synthetic.make(d + '/r', photos=False, jump=(6, 8, .25)); report = run(prepare, r, d + '/w', '--skip', '5.95-8.05')
            self.assertRegex(report, r'JUMP: .* at 6\.0 s'); self.assertRegex(report, r'JUMP: .* at 8\.0 s'); self.check_room(d + '/w')
            w = spolia.Work(d + '/w'); self.assertEqual({m['skipped'] for m in w.images if 6 <= m['time'] < 8}, {True}); self.assertFalse(w.images[0]['skipped'])

    def test_floor_and_turn_can_be_given(self):
        with tempfile.TemporaryDirectory() as d:
            run(prepare, synthetic.shared_work()[2], d, '--turn', '0', '--floor', '-1'); info = json.load(open(d + '/scan.json'))
            self.assertEqual((info['turn'], info['floor']), (0, -1)); self.assertAlmostEqual(np.percentile(spolia.Work(d).cloud()[0][:, 2], 1), -.4, delta=.02)
