import math, os, tempfile, unittest
import bpy
import numpy as np
import kit, spolia, synthetic


def bounds(*objects):
    dg = bpy.context.evaluated_depsgraph_get(); p = []
    for o in objects:
        e = o.evaluated_get(dg); p += [e.matrix_world @ v.co for v in e.to_mesh().vertices]
    return np.min(p, 0), np.max(p, 0)


class Scene(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(); self.addCleanup(self.dir.cleanup); kit.reset(self.dir.name)

    def spans(self, lo, hi, *objects, within=1e-3):
        a, b = bounds(*objects); np.testing.assert_allclose(a, lo, atol=within); np.testing.assert_allclose(b, hi, atol=within)

    def volume(self, o):
        import bmesh
        bm = bmesh.new(); bm.from_mesh(o.data); v = bm.calc_volume(signed=True); bm.free(); return v


class Parts(Scene):
    def test_box(self):
        for size in ((3, 1, 1), (1, 3, 1), (1, 1, 3)):            # whichever side is the longest
            o = kit.box('b', (1, 1 + size[0]), (2 + size[1], 2), (0, size[2]), 'white'); self.spans((1, 2, 0), (1 + size[0], 2 + size[1], size[2]), o); self.assertGreater(self.volume(o), 0)

    def test_frame_turns_and_nests(self):
        with kit.frame(1, 2, 90):
            self.spans((0, 2, 0), (1, 4, 1), kit.box('b', (0, 2), (0, 1), (0, 1), 'white'))
            with kit.frame(1, 0, z=.5):
                self.spans((0, 3, .5), (1, 4, 1), kit.box('b', (0, 1), (0, 1), (0, .5), 'white'))
        self.assertEqual(len(kit._frames), 1)

    def test_frame_is_left_after_an_error(self):
        with self.assertRaises(ZeroDivisionError):
            with kit.frame(1):
                1 / 0
        self.assertEqual(len(kit._frames), 1)

    def test_wall_stands_behind_its_line_and_has_openings(self):
        parts = kit.wall('w', (0, 0), (0, 4), (0, 2.5), .2, 'wall', [(1, 2, 0, 2), (3, 3.5, 1, 2)])
        self.spans((0, 0, 0), (.2, 4, 2.5), *parts); area = sum(np.prod(b[1:] - a[1:]) for a, b in (bounds(o) for o in parts)); self.assertAlmostEqual(area, 10 - 2 - .5, delta=.005)
        room = kit.wall('w', (0, 0), (3, 0), (0, 2), .1, 'wall'); self.spans((0, -.1, 0), (3, 0, 2), *room)

    def test_round_parts(self):
        self.spans((.5, 1.5, 0), (1.5, 2.5, 1), kit.cylinder('c', 1, 2, (0, 1), .5, 'steel')); self.spans((0, 0, 0), (2, 2, 2), kit.ball('b', (1, 1, 1), 1, 'red' if 'red' in kit.PRESETS else 'white'))
        self.spans((-.6, -.6, .9), (.6, .6, 1.1), kit.ring('r', (0, 0, 1), .5, .1, 'chrome')); self.spans((-.1, -.6, .4), (.1, .6, 1.6), kit.ring('r', (0, 0, 1), .5, .1, 'chrome', 'x'))
        o = kit.lathe('l', 0, 0, [(0, 0), (1, 0), (1, 1), (0, 1)], 'white'); self.assertAlmostEqual(self.volume(o), math.pi, delta=.02)

    def test_bars_and_hoses(self):
        self.spans((0, -.1, .9), (2, .1, 1.1), kit.rod('r', (0, 0, 1), (2, 0, 1), .1, 'steel')); a, b = bounds(kit.tube('t', [(0, 0, 0), (0, 0, 1), (1, 0, 1)], .02, 'black'))
        self.assertAlmostEqual(a[2], 0, delta=.02); self.assertAlmostEqual(b[0], 1, delta=.02)

    def test_prism_either_way_round(self):
        for outline in ([(0, 0), (1, 0), (0, 1)], [(0, 1), (1, 0), (0, 0)]):
            o = kit.prism('p', outline, (0, 2), 'stone' if 'stone' in kit.PRESETS else 'concrete'); self.assertAlmostEqual(self.volume(o), 1, places=4)

    def test_molding_stands_out_to_the_left(self):
        o = kit.molding('m', (0, 0), (2, 0), 1, [(0, 0), (.1, 0), (.1, .2), (0, .2)], 'white'); self.spans((0, 0, 1), (2, .1, 1.2), o); self.assertAlmostEqual(self.volume(o), .04, places=5)

    def test_soft_parts(self):
        a, b = bounds(kit.cushion('c', (0, 1), (0, .8), (.3, .5), 'linen')); self.assertTrue((abs(a - [0, 0, .3]) < .06).all() and (abs(b - [1, .8, .5]) < .06).all())
        a, b = bounds(kit.pillow('p', (0, 0, 1), (.5, .5, .15), 'linen')); self.assertLess((b - a).max(), .6); a, b = bounds(kit.curtain('c', (0, 0), (2, 0), (0, 2), 'linen', tied=1)); self.assertAlmostEqual(b[2] - a[2], 2, places=3)

    def test_cloth_lies_on_the_table_and_hangs_only_so_far(self):
        kit.box('Table', (0, 1), (0, 1), (.7, .75), 'oak'); a, b = bounds(kit.drape('cloth', (.5, .5), (1.4, 1.4), 'linen', ['Table'], hang=.2))
        self.assertGreater(b[2], .75); self.assertLess(b[2], .8); self.assertAlmostEqual(a[2], .55, delta=.05)
        with self.assertRaisesRegex(ValueError, 'no part named'):
            kit.drape('cloth', (0, 0), (1, 1), 'linen', ['Bed'])

    def test_hem_is_even_on_a_round_thing(self):
        kit.cylinder('Pot', 0, 0, (0, 1), .2, 'steel'); o = kit.drape('cloth', (0, 0), (.6, .6), 'linen', ['Pot'], hang=.2); uses = {}
        for f in o.data.polygons:
            for e in f.edge_keys:
                uses[e] = uses.get(e, 0) + 1
        hem = [o.data.vertices[v].co.z for e, n in uses.items() if n == 1 for v in e]; self.assertLess(max(hem) - min(hem), .05); self.assertAlmostEqual(np.mean(hem), .8, delta=.04)

    def test_plants(self):
        kit.conifer('Fir', 0, 0, 0, 2, .5); o = kit.bush('Bush', (3, 0, 1), (1, 1, 1), leaves=300); self.assertTrue(all(q.get('skip_compare') for q in bpy.data.objects)); a, b = bounds(o); self.assertLess((b - a).max(), 1.4)

    def test_picture_faces_the_viewer_the_right_way_up(self):
        im = np.zeros((4, 4, 3)); spolia.write_image(os.path.join(self.dir.name, 'textures', 'a.png'), im)
        o = kit.picture('a', (0, 0, 1), (2, 0, 1), (0, 0, 0), 'a.png', repeat=(2, 1)); front = o.data.polygons[0]; self.assertLess(front.normal.y, -.99); uv = o.data.uv_layers[0].data
        corner = {tuple(round(c, 3) for c in o.data.vertices[o.data.loops[i].vertex_index].co): tuple(uv[i].uv) for i in front.loop_indices}
        self.assertEqual(corner[(0, 0, 1)], (0, 1)); self.assertEqual(corner[(2, 0, 0)], (2, 0)); self.assertAlmostEqual(bounds(o)[1][1], .004, places=4)
        with self.assertRaisesRegex(FileNotFoundError, 'texture tool'):
            kit.picture('b', (0, 0, 1), (2, 0, 1), (0, 0, 0), 'none.png')

    def test_scan_as_a_surface(self):
        kit.reset(synthetic.shared_work()[0]); lo, hi = map(synthetic.expected, synthetic.CABINET); o = kit.scanned('Cabinet', (lo[0] - .1, hi[0] + .1), (hi[1] - .1, hi[1] + .1), (.1, 1.1), detail=.03)
        a, b = bounds(o); self.assertAlmostEqual(b[2], 1, delta=.05); self.assertAlmostEqual(b[1], hi[1], delta=.05); c = np.array([v.color[:3] for v in o.data.color_attributes['scan'].data]).mean(0); np.testing.assert_allclose(c, kit.rgb(synthetic.WOOD)[:3], atol=.06)
        with self.assertRaisesRegex(ValueError, 'scanned points'):
            kit.scanned('Nothing', (50, 51), (0, 1), (0, 1))


class Looks(Scene):
    def test_colors_are_linear(self):
        np.testing.assert_allclose(kit.rgb((0, 255, 188)), (0, 1, .5029, 1), atol=.001)

    def test_every_preset_and_kind_can_be_made(self):
        for m in kit.PRESETS:
            self.assertEqual(kit.material_of(m).name, m)
        self.assertEqual({k for k, _ in kit.PRESETS.values()} | {'checks'}, set(kit.KINDS)); kit.material('cloth', 'checks', color=(200, 0, 0)); kit.material('lamp', 'plain', color=(255, 255, 255), glow=5.)

    def test_mistakes_are_explained(self):
        with self.assertRaisesRegex(KeyError, 'There is no material'):
            kit.box('b', (0, 1), (0, 1), (0, 1), 'marbel')
        with self.assertRaisesRegex(ValueError, 'choose from'):
            kit.material('x', 'marbel')

    def test_reset_empties_everything(self):
        kit.box('b', (0, 1), (0, 1), (0, 1), 'white'); kit.reset(self.dir.name); self.assertEqual((len(bpy.data.objects), len(kit._materials)), (0, 0))

    def test_lights(self):
        o = kit.light('l', (0, 0, 2), 40, 'AREA', size=(1, .2), aim=(0, 0, 0)); bpy.context.view_layer.update(); self.assertAlmostEqual((o.matrix_world.to_3x3() @ __import__('mathutils').Vector((0, 0, -1))).z, -1, places=4)
        s = kit.sun(30, 90); bpy.context.view_layer.update(); d = s.matrix_world.to_3x3() @ __import__('mathutils').Vector((0, 0, -1)); self.assertLess(d.y, -.8); self.assertAlmostEqual(d.z, -.5, places=3)
        kit.light('p', (0, 0, 2), 40); kit.light('s', (0, 0, 2), 40, 'SPOT', aim=(1, 0, 0)); kit.sky((100, 150, 220), 1, horizon=(230, 230, 230)); kit.look(1, white=4000)

    def test_camera_keeps_verticals_upright(self):
        from bpy_extras.object_utils import world_to_camera_view as see
        from mathutils import Vector
        s = bpy.context.scene; s.render.resolution_x, s.render.resolution_y = 1200, 800
        for level in (True, False):
            o = kit.camera('c', (0, -4, 2.5), (.5, 0, 1), 24, level); bpy.context.view_layer.update(); p = see(s, o, Vector((.5, 0, 1))); self.assertAlmostEqual(p.x, .5, places=3); self.assertAlmostEqual(p.y, .5, places=3)
        o = kit.camera('c', (0, -4, 2.5), (0, 0, 1), 24); bpy.context.view_layer.update(); self.assertAlmostEqual(see(s, o, Vector((1, 0, 0))).x, see(s, o, Vector((1, 0, 2))).x, places=4)

    def test_hide(self):
        a, b = kit.box('Ceiling', (0, 1), (0, 1), (0, 1), 'white'), kit.box('Floor', (0, 1), (0, 1), (0, 1), 'white'); kit.hide('Ceil'); self.assertEqual((a.hide_render, b.hide_render), (True, False))
