import os, tempfile, unittest
import numpy as np
from mathutils import Quaternion
import spolia, synthetic


class Geometry(unittest.TestCase):
    def test_quaternions_match_blender_and_need_no_unit_length(self):
        q = np.random.default_rng(1).normal(size=(5, 4))
        for (x, y, z, w), m in zip(q, spolia.quaternion_matrix(q)):
            np.testing.assert_allclose(m, np.array(Quaternion((w, x, y, z)).normalized().to_matrix()), atol=1e-6)

    def test_z_up(self):
        np.testing.assert_allclose(spolia.Z_UP @ [0, 1, 0], [0, 0, 1])
        self.assertAlmostEqual(np.linalg.det(spolia.Z_UP), 1)

    def test_rays_and_projection_are_inverse(self):
        R, t = synthetic.pose(30, -10, (1, 2, 1.5)); c = spolia.Camera(R, t, 50, 52, 33, 21, 64, 48)
        p = t + 2.5 * spolia.rays(64, 48, 50, 52, 33, 21) @ R.T
        u, v, z = c.project(p)
        np.testing.assert_allclose(z, 2.5); np.testing.assert_allclose(u[7], np.arange(64) + .5); np.testing.assert_allclose(v[:, 9], np.arange(48) + .5)

    def test_points_behind_the_camera_have_negative_depth(self):
        c = spolia.Camera(np.eye(3), [0, 0, 0], 50, 50, 32, 24, 64, 48)
        self.assertLess(c.project([[0, 0, -2.]])[2][0], 0)

    def test_scaled_camera_sees_the_same(self):
        c = spolia.Camera(np.eye(3), [0, 0, 0], 50, 50, 30, 24, 64, 48); p = np.array([.3, .2, 2])
        self.assertAlmostEqual(c.scaled(128, 96).project(p)[0], 2 * c.project(p)[0])

    def test_normals_face_the_camera_and_skip_edges(self):
        d = np.full((12, 12), 2.); d[:, 6:] = 3.
        n = spolia.depth_normals(spolia.rays(12, 12, 20, 20, 6, 6) * d[..., None], .05)
        np.testing.assert_allclose(n[5, 3], [0, 0, -1], atol=1e-9)
        self.assertFalse(n[5, 5:7].any()); self.assertFalse(n[0].any())

    def test_upright_turns(self):
        def turns(x, y):                                          # scene directions of the picture's right and down
            return spolia.Camera(np.stack([x, y, np.cross(x, y)], 1), [0, 0, 0], 1, 1, 0, 0, 2, 2).upright_turns()
        self.assertEqual(turns([1, 0, 0], [0, 0, -1]), 0)
        self.assertEqual(turns([-1, 0, 0], [0, 0, 1]), 2)
        for x, y in (([0, 0, -1], [-1, 0, 0]), ([0, 0, 1], [1, 0, 0])):
            k = turns(x, y); a = np.zeros((3, 3)); up = (1, 0) if x[2] < 0 else (1, 2); a[up] = 1    # the pixel towards the sky
            self.assertEqual(np.argwhere(np.rot90(a, k))[0].tolist(), [0, 1])


class Files(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(); self.addCleanup(self.dir.cleanup)

    def path(self, name, text=None):
        p = os.path.join(self.dir.name, name)
        if text is not None:
            open(p, 'w').write(text)
        return p

    def test_table_with_empty_fields_and_a_cut_off_last_line(self):
        t = spolia.read_table(self.path('a.csv', 'timestamp, x, y\n1, 2, \n3, 4, 5\n6, 7\n'))
        self.assertEqual(t['timestamp'].tolist(), [1, 3]); self.assertTrue(np.isnan(t['y'][0])); self.assertEqual(t['y'][1], 5)

    def test_table_without_rows(self):
        self.assertEqual(len(spolia.read_table(self.path('a.csv', 'timestamp, x\n'))['x']), 0)

    def test_a_folder_that_is_no_recording(self):
        with self.assertRaisesRegex(SystemExit, 'not a Spolia recording'):
            spolia.Recording(self.dir.name)

    def test_an_empty_recording(self):
        self.path('odometry.csv', 'timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy\n')
        with self.assertRaisesRegex(SystemExit, 'empty'):
            spolia.Recording(self.dir.name)

    def test_recording_without_metadata_is_version_1(self):
        self.path('odometry.csv', 'timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy\n' + ''.join(f'{i}, {i:06d}, 0, 0, 0, 0, 0, 0, 1, 9, 9, 5, 5\n' for i in (7, 8)))
        r = spolia.Recording(self.dir.name)
        self.assertEqual((r.version, r.photos, len(r), r.time.tolist()), (1, None, 2, [0, 1])); self.assertFalse(r.has_depth(0))

    def test_video_offset(self):
        self.assertEqual([spolia.video_offset(10, n) for n in (10, 9, 8)], [0, 1, 0])

    def test_image_round_trip(self):
        a = np.random.default_rng(0).integers(0, 255, (9, 7, 3), np.uint8); p = self.path('new/a.png')
        spolia.write_image(p, a); np.testing.assert_array_equal(spolia.read_image(p), a)
        with self.assertRaises(OSError):
            spolia.read_image(self.path('none.png'))

    def test_depth_is_read_in_meters(self):
        p = self.path('d.png'); synthetic.write_png16(p, np.full((4, 4), 4321))
        self.assertEqual(spolia.read_image(p, 'uint16')[0, 0, 0], 4321)

    def test_shrink_averages(self):
        a = np.zeros((4, 4, 3)); a[:2, :2] = [[[4], [8]], [[0], [0]]]
        np.testing.assert_allclose(spolia.shrink(a, 2)[0, 0], 3); self.assertEqual(spolia.shrink(a, 2).shape, (2, 2, 3))

    def test_text_and_sheet(self):
        im = np.zeros((40, 60, 3)); spolia.draw_text(im, 55, 35, '-1.5'); self.assertEqual(im.max(), 255)
        s = spolia.contact_sheet([np.full((60, 80, 3), 200.)] * 3, ['0', '1', '2'], columns=2, cell=40)
        self.assertEqual(s.shape, (80, 80, 3))

    def test_work_folder_must_be_prepared(self):
        with self.assertRaisesRegex(SystemExit, 'Run prepare first'):
            spolia.Work(self.dir.name)
