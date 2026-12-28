import os, subprocess, unittest
import bpy
import numpy as np
from mathutils import Vector
import build, compare, kit, spolia, synthetic
from synthetic import expected, run

O = expected([0, 0, 0])
SCENE = f'''from kit import *
with frame({O[0]:.4f}, {O[1]:.4f}):
    box('Floor', (0, 4), (0, 3), (-.1, 0), 'oak')
    box('Ceiling', (0, 4), (0, 3), (2.4, 2.5), 'ceiling')
    for a, b in (((0, 0), (4, 0)), ((4, 0), (4, 3)), ((4, 3), (0, 3)), ((0, 3), (0, 0))):
        wall('Wall', a, b, (0, 2.4), .1, 'wall')
    CABINET
    material('red', 'plain', color=(200, 40, 40))
    box('Picture', (1.5, 2.5), (2.99, 3), (1, 1.6), 'red')
light('Lamp', ({O[0] + 2:.4f}, {O[1] + 1.5:.4f}, 2.2), 60, size=.3)
camera('view', ({O[0] + 2:.4f}, {O[1] + .8:.4f}, 1.4), ({O[0] + 2:.4f}, {O[1] + 3:.4f}, 1.2), 18)
'''
CABINET = "box('Cabinet', (1, 3), (0, .6), (0, 1), 'walnut')"


def scene(cabinet=CABINET, name='scene.py'):
    work = synthetic.shared_work()[0]; open(os.path.join(work, name), 'w').write(SCENE.replace('CABINET', cabinet)); return work


class Build(unittest.TestCase):
    def test_photo_camera_sees_what_the_photo_saw(self):
        from bpy_extras.object_utils import world_to_camera_view as see
        kit.reset('.'); R, t = synthetic.pose(100, -12, (1, 2, 1.5)); c = spolia.Camera(R, t, 440, 440, 330, 230, 640, 480); o = build.photo_camera(c, 'p'); bpy.context.view_layer.update()
        s = bpy.context.scene; s.render.resolution_x, s.render.resolution_y = 640, 480
        for q in ([.3, .2, 2], [-.5, .4, 3], [0, 0, 1]):
            p = R @ q + t; u, v, z = c.project(p); a = see(s, o, Vector(p)); np.testing.assert_allclose([a.x * 640, (1 - a.y) * 480, a.z], [u, v, z], atol=.02)

    def test_render_matches_the_photo(self):
        work = scene(); w = spolia.Work(work); wall = expected([2, 3, 1.3])
        i = next(i for i in range(len(w.images)) if (lambda u, v, z: z > 0 and 200 < u < 440 and 150 < v < 330)(*w.camera(i).project(wall)))
        out = run(build, work, '--camera', 'view', f'photo:{i}', '--size', '160', '120', '--samples', '4'); self.assertIn('Built', out); self.assertTrue(os.path.exists(os.path.join(work, 'model.blend')))
        self.assertEqual(spolia.read_image(os.path.join(work, 'renders', 'view.png')).shape[:2], (120, 160)); im = spolia.read_image(os.path.join(work, 'renders', f'compare-{i}.jpg')).astype(float)
        self.assertGreater(im.shape[0], 150); self.assertEqual(im.shape[1], 2 * 120 + 8); red = im[..., 0] - im[..., 2] > 70; photo, render = np.argwhere(red[:, :120]), np.argwhere(red[:, 128:])
        self.assertGreater(len(render), 100); np.testing.assert_allclose(render.mean(0)[1], photo.mean(0)[1], atol=9)

    def test_mistakes_name_the_line(self):
        work = scene("box('Cabinet', (1, 3), (0, .6), (0, 1), 'nonsense')", 'bad.py')
        with self.assertRaisesRegex(SystemExit, r'bad\.py, line 7: .*nonsense(.|\n)*There is no material'):
            run(build, work, '--scene', 'bad.py')

    def test_unknown_cameras(self):
        work = scene()
        for name, message in (('nowhere', 'There is no camera'), ('photo:999', 'There is no picture 999')):
            with self.assertRaisesRegex(SystemExit, message):
                run(build, work, '--camera', name, '--samples', '1')


class Compare(unittest.TestCase):
    def test_a_true_model_fits(self):
        work = scene(); run(build, work); out = run(compare, work); self.assertGreaterEqual(int(out.split('%')[0]), 98); self.assertNotIn('nothing scanned', out)

    def test_missing_and_misplaced_parts_are_named(self):
        work = scene("box('Tower', (1.8, 2.2), (1.3, 1.7), (.8, 1.9), 'walnut')"); run(build, work); out = run(compare, work); self.assertIn('Scanned but not modelled', out)
        x, y, z = [float(v) for v in out.split('(x, y, z):\n')[1].split()[:3]] ; x, y, z = np.array([x, y, z]) - O; self.assertTrue(.9 < x < 3.1 and y < .75 and z < 1.1, (x, y, z)); self.assertRegex(out, r'nothing scanned near them \(1\): Tower')

    def test_parts_can_be_left_out(self):
        kit.reset('.'); kit.box('a', (0, 1), (0, 1), (0, 1), 'white'); kit.box('b', (0, 1), (0, 1), (0, 1), 'white')['skip_compare'] = True; self.assertEqual(set(compare.model_mesh()[2]), {'a'})

    def test_no_model(self):
        import tempfile, shutil
        with tempfile.TemporaryDirectory() as d:
            shutil.copy(os.path.join(synthetic.shared_work()[0], 'scan.json'), d)
            with self.assertRaisesRegex(SystemExit, 'Run build first'):
                run(compare, d)


class Wrapper(unittest.TestCase):
    run_sh = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'scripts', 'run.sh')

    def test_unknown_tool_shows_the_usage(self):
        r = subprocess.run(['bash', self.run_sh, 'nonsense'], capture_output=True, text=True); self.assertEqual(r.returncode, 2); self.assertIn('Usage', r.stdout)

    def test_errors_give_a_failing_exit_code(self):
        r = subprocess.run(['bash', self.run_sh, 'view', '/nonexistent'], capture_output=True, text=True, env={**os.environ, 'BLENDER': bpy.app.binary_path}); self.assertNotEqual(r.returncode, 0); self.assertIn('Run prepare first', r.stdout + r.stderr)
