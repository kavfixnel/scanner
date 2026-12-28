import math, os, unittest
import bpy
import numpy as np
from mathutils import Vector
import build, kit, spolia, synthetic, things
from synthetic import run
from test_kit import Scene, bounds


def picture_file(folder, name='print.png'):
    os.makedirs(os.path.join(folder, 'textures'), exist_ok=True); im = np.zeros((40, 80, 3)); im[:20, :40] = (250, 10, 10); im[:20, 40:] = (10, 250, 10); im[20:, :40] = (10, 10, 250); im[20:, 40:] = (250, 250, 10)
    spolia.write_image(os.path.join(folder, 'textures', name), im)


def shown(o, target, mat):
    """The picture coordinates (u, v) at the corner of o that is nearest to the target, on faces with this material."""
    uv = o.data.uv_layers['UVMap'].data; slot = [m.name for m in o.data.materials].index(mat); best = None
    for p in o.data.polygons:
        if p.material_index == slot:
            for l in p.loop_indices:
                d = (o.matrix_world @ o.data.vertices[o.data.loops[l].vertex_index].co - Vector(target)).length
                if best is None or d < best[0]: best = d, tuple(uv[l].uv)
    return best[1]


class Things(Scene):
    def test_parts_become_one_object(self):
        with kit.thing('Lamp', 1, 2, 90, .5):
            kit.box('foot', (0, .4), (0, .2), (0, .1), 'black'); kit.tube('cable', [(0, 0, 0), (0, 0, 1)], .01, 'white'); kit.ball('bulb', (0, 0, 1), .1, 'chrome')
        self.assertEqual([o.name for o in bpy.data.objects], ['Lamp']); o = bpy.data.objects['Lamp']; self.assertEqual({m.name for m in o.data.materials}, {'black', 'white', 'chrome'}); self.assertFalse(o.modifiers)
        self.spans((.8, 1.9, .5), (1.1, 2.4, 1.6), o); lo, hi = bounds(o); at = o.matrix_world.translation; np.testing.assert_allclose(at, (*((lo + hi) / 2)[:2], lo[2]), atol=1e-3)       # its origin is the middle of its bottom

    def test_same_names_are_counted(self):
        for i in range(3):
            with kit.thing('Bottle', i): kit.cylinder('b', 0, 0, (0, .2), .04, 'white')
        self.assertEqual(sorted(o.name for o in bpy.data.objects), ['Bottle', 'Bottle 2', 'Bottle 3'])

    def test_deleting_one_leaves_everything_else(self):
        kit.box('Shelf', (0, 1), (0, .3), (0, .02), 'white')
        with kit.area('Books'):
            for i in range(4):
                with kit.thing('Book', .1 + i * .1, .1, 0, .02): kit.box('cover', (0, .03), (0, .15), (0, .2), 'black'); kit.box('pages', (.004, .026), (-.002, .14), (.004, .196), 'paper')
        kit.finish(); bpy.context.view_layer.update(); rest = [o for o in bpy.data.objects if o.name != 'Book 2']; self.assertEqual(len(rest), 4)
        before = {o.name: [np.round(b, 6).tolist() for b in bounds(o)] + [len(o.data.polygons), [m.name for m in o.data.materials]] for o in rest}
        self.assertTrue(all(o.parent is None and not o.children and not o.modifiers and not o.constraints and o.data.users == 1 for o in bpy.data.objects))
        bpy.data.objects.remove(bpy.data.objects['Book 2']); bpy.context.view_layer.update()
        self.assertEqual(before, {o.name: [np.round(b, 6).tolist() for b in bounds(o)] + [len(o.data.polygons), [m.name for m in o.data.materials]] for o in bpy.data.objects})
        shelf = bpy.data.objects['Shelf']; M = shelf.matrix_world; self.assertAlmostEqual((M @ shelf.ray_cast(M.inverted() @ Vector((.215, .18, 1)), (0, 0, -1))[1]).z, .02, delta=2e-4)      # no hole below it

    def test_areas_nest_and_hold_their_things(self):
        with kit.area('Kitchen'):
            with kit.area('Sink'):
                with kit.thing('Tap'): kit.box('b', (0, 1), (0, 1), (0, 1), 'white')
            kit.box('Loose', (0, 1), (0, 1), (0, 1), 'white')
        with kit.area('Kitchen'):
            with kit.thing('Cup'): kit.box('b', (0, 1), (0, 1), (0, 1), 'white')
        kit.finish(); c = bpy.data.collections; self.assertEqual({o.name for o in c['Sink'].objects}, {'Tap'}); self.assertEqual({o.name for o in c['Kitchen'].objects}, {'Cup', 'Loose'}); self.assertEqual([k.name for k in c['Kitchen'].children], ['Sink'])

    def test_finish_makes_things_of_loose_parts(self):
        kit.box('Stone', (0, 1), (0, 1), (0, 1), 'white'); kit.box('Stone', (2, 3), (0, 1), (0, 1), 'white'); kit.tube('Hose', [(0, 0, 2), (1, 0, 2)], .02, 'black'); kit.finish()
        self.assertEqual(sorted(o.name for o in bpy.data.objects), ['Hose', 'Stone', 'Stone 2']); self.assertTrue(all(o.type == 'MESH' and o['thing'] for o in bpy.data.objects)); self.spans((2, 0, 0), (3, 1, 1), bpy.data.objects['Stone 2'], within=.005)

    def test_mistakes(self):
        with self.assertRaisesRegex(ValueError, 'inside another thing'):
            with kit.thing('a'):
                with kit.thing('b'): kit.box('x', (0, 1), (0, 1), (0, 1), 'white')
        self.assertFalse(kit._open)
        with self.assertRaisesRegex(ValueError, 'no parts'):
            with kit.thing('empty'): pass

    def test_pictures_survive_the_joining(self):
        picture_file(self.dir.name)
        with kit.thing('Box'):                                        # the first part has no picture
            kit.ball('knob', (0, 0, 2), .1, 'white'); kit.tube('cord', [(0, 0, 1), (0, 0, 2)], .01, 'white'); kit.box('box', (0, 2), (0, 1), (0, 1), 'cardboard', 0, faces=dict(front='print.png'))
        o = bpy.data.objects['Box']; self.assertEqual([l.name for l in o.data.uv_layers], ['UVMap'])
        for at, uv in (((0, 0, 0), (0, 0)), ((2, 0, 0), (1, 0)), ((0, 0, 1), (0, 1)), ((2, 0, 1), (1, 1))): np.testing.assert_allclose(shown(o, at, 'print'), uv, atol=1e-5)

    def test_grain_follows_each_part(self):
        with kit.thing('Table', 3, 4, 45):
            for x in (0, 1): kit.box('plank', (x, x + 1), (0, 1), (0, .1), 'oak', 0)
        o = bpy.data.objects['Table']; a = o.data.attributes['place'].data; p = np.array([d.vector for d in a]); v = np.array([q.co for q in o.data.vertices]); n = len(v) // 2
        for part in (slice(0, n), slice(n, None)): self.assertAlmostEqual(np.linalg.norm(p[part][0] - p[part][1]), np.linalg.norm(v[part][0] - v[part][1]), places=4)
        self.assertGreater(np.abs(p[:n].mean(0) - p[n:].mean(0)).max(), .05)

    def test_tilt_and_lean(self):
        with kit.thing('Bottle', 1, 2, 0, .5, lean=90): kit.box('b', (-.1, .1), (-.1, .1), (0, 1), 'white')
        self.spans((1, 1.9, .4), (2, 2.1, .6), bpy.data.objects['Bottle'])
        with kit.thing('Board', tilt=-90): kit.box('b', (0, 1), (0, .1), (0, 1), 'white')
        self.spans((0, 0, -.1), (1, 1, 0), bpy.data.objects['Board'])


class Parts(Scene):
    def test_box_faces_show_the_picture_from_every_side(self):
        picture_file(self.dir.name); sides = dict(front=((0, 0, 1), (2, 0, 1)), back=((2, 1, 1), (0, 1, 1)), left=((0, 1, 1), (0, 0, 1)), right=((2, 0, 1), (2, 1, 1)), top=((0, 1, 1), (2, 1, 1)))
        for side, (tl, tr) in sides.items():
            with kit.thing(side): kit.box('b', (0, 2), (0, 1), (0, 1), 'white', faces={side: 'print.png'})
            o = bpy.data.objects[side]; np.testing.assert_allclose([shown(o, tl, 'print'), shown(o, tr, 'print')], [(0, 1), (1, 1)], atol=.03, err_msg=side); self.spans((0, 0, 0), (2, 1, 1), o, within=.003)

    def test_boxes_never_share_a_surface(self):
        a, b = kit.box('a', (0, 1), (0, .1), (0, 1), 'white', 0), kit.box('b', (0, 1), (0, .1), (.5, 1), 'white', 0); d = np.abs(np.array(bounds(a)) - np.array(bounds(b)))
        self.assertTrue((d > 1e-7).all()); self.spans((0, 0, 0), (1, .1, 1), a, within=2e-4); self.assertTrue((bounds(a)[0] <= 0).all() and (bounds(a)[1][[0, 2]] >= 1).all())

    def test_loft_and_tub(self):
        o = kit.loft('l', 0, 0, [(1, 2, .1, 0), (2, 3, .2, 1)], 'white'); self.spans((-1, -1.5, 0), (1, 1.5, 1), o); self.assertGreater(self.volume(o), 0)
        o = kit.tub('t', .4, .6, .3, 'white', ribs=0); self.spans((-.212, -.312, 0), (.212, .312, .3), o); self.assertGreater(self.volume(o), 0); self.assertLess(self.volume(o), .25 * .4 * .6 * .3)
        self.assertLess(o.ray_cast(Vector((0, 0, 1)), Vector((0, 0, -1)))[1].z, .01)         # open: one can look down to its bottom

    def test_carton_is_open_and_its_flaps_fold_out(self):
        for flap, front, top in ((90, -.2, .5), (180, -.4, .3), (270, -.2, .3)):
            kit.reset(self.dir.name)
            with kit.thing('c'): kit.carton('c', .5, .4, .3, flaps=(flap, None, None, None), depth=.2)
            lo, hi = bounds(bpy.data.objects['c']); np.testing.assert_allclose(lo[1], front, atol=.006); np.testing.assert_allclose(hi[2], top, atol=.006)
        self.assertLess((o := bpy.data.objects['c']).ray_cast(o.matrix_world.inverted() @ Vector((0, 0, 1)), Vector((0, 0, -1)))[1].z, .01)

    def test_bottle_and_jar(self):
        picture_file(self.dir.name)
        with kit.thing('Bottle'): kit.bottle('b', .25, .03, fill='white', level=.5, image='print.png')
        o = bpy.data.objects['Bottle']; self.spans((-.03, -.0305, 0), (.03, .03, .264), o, within=.002); self.assertIn('print', [m.name for m in o.data.materials])
        with kit.thing('Jar'): kit.jar('j', .12, .04, 'black', image='print.png')
        self.spans((-.04, -.041, 0), (.04, .04, .123), bpy.data.objects['Jar'], within=.002)
        with kit.thing('Open'): kit.jar('j', .12, .04, None)
        self.assertEqual(len(bpy.data.objects['Open'].data.materials), 1)

    def test_vessel_is_hollow_and_filled_to_its_level(self):
        kit.vessel('v', 0, 0, 1, [(.1, 0), (.1, .4)], 'white', .01, 'black', .5); wall = next(o for o in bpy.data.objects if 'content' not in o.name); inside = next(o for o in bpy.data.objects if 'content' in o.name)
        self.assertAlmostEqual(self.volume(wall), math.pi * (.1 ** 2 * .4 - .09 ** 2 * .39), delta=3e-4); lo, hi = bounds(inside); self.assertAlmostEqual(hi[2], 1 + .01 + .39 * .5, places=3); self.assertGreater(lo[2], 1.009); self.assertLess(hi[0], .09)

    def test_label_reads_from_its_side(self):
        picture_file(self.dir.name); o = kit.label('l', 0, 0, (1, 2), .5, 'print.png', -90, 180); self.spans((-.5006, -.5006, 1), (.5006, 0, 2), o)
        o.data.uv_layers[0].name = 'UVMap'; np.testing.assert_allclose([shown(o, (-.5, 0, 2), 'print'), shown(o, (.5, 0, 1), 'print')], [(0, 1), (1, 0)], atol=1e-5); self.assertLess(o.data.polygons[15].normal.y, -.9)
        lo, hi = bounds(kit.label('cone', 0, 0, (0, 1), .5, 'print.png', 0, 90, top=1)); self.assertAlmostEqual(hi[0], 1, delta=.004)

    def test_disc_faces_the_viewer(self):
        picture_file(self.dir.name)
        for facing, left in (((0, -1, 0), (-1, 0, 0)), ((1, 0, 0), (0, -1, 0)), ((0, 0, 1), (-1, 0, 0))):
            o = kit.disc('d', (1, 2, 3), 1, 'print.png', facing); np.testing.assert_allclose(o.data.polygons[0].normal, facing, atol=1e-5); np.testing.assert_allclose(shown_first(o, Vector((1, 2, 3)) + Vector(left)), (0, .5), atol=.01)

    def test_sheet_curls_away_from_the_wall(self):
        picture_file(self.dir.name); o = kit.sheet('s', (0, 0, 1), (.2, 0, 1), (0, 0, .7), 'print.png', .03); lo, hi = bounds(o); self.assertAlmostEqual(hi[1], -.001, places=4); self.assertLess(lo[1], -.03); self.assertAlmostEqual(o.data.polygons[0].normal.y, -1, delta=.05)

    def test_crumple(self):
        a, b = kit.crumple('a', (1, 1, 0), (.4, .3, .1), 'white', seed=1), kit.crumple('b', (1, 1, 0), (.4, .3, .1), 'white', seed=2); lo, hi = bounds(a)
        self.assertGreaterEqual(lo[2], -.001); self.assertTrue((hi - lo < (.6, .5, .2)).all() and (hi - lo > (.3, .2, .02)).all()); self.assertGreater(np.abs(bounds(b)[1] - hi).max(), 1e-3)


def shown_first(o, target):
    p = o.data.polygons[0]; l = min(p.loop_indices, key=lambda l: (o.matrix_world @ o.data.vertices[o.data.loops[l].vertex_index].co - target).length); return tuple(o.data.uv_layers[0].data[l].uv)


class Looks(Scene):
    def render(self, at, aim, size=(40, 40)):
        s = bpy.context.scene; s.camera = kit.camera('c', at, aim, 50); s.render.engine = 'CYCLES'; s.cycles.samples = 16; s.cycles.device = 'CPU'; s.render.resolution_x, s.render.resolution_y = size; s.cycles.transparent_max_bounces = 64
        s.view_settings.view_transform = 'Standard'; s.view_settings.look = 'None'; f = os.path.join(self.dir.name, 'r.png'); s.render.filepath = f; bpy.ops.render.render(write_still=True); return spolia.read_image(f).astype(float)

    def test_glass_does_not_turn_black(self):
        kit.sky((200, 200, 200), 1.); wall = kit.box('wall', (-3, 3), (1, 1.1), (-2, 3), 'white'); clear = self.render((0, -1, .15), (0, 0, .12)).mean()
        with kit.thing('Bottle'): kit.vessel('b', 0, 0, 0, [(.2, 0), (.2, .5)], 'glass', .004)
        self.assertGreater(self.render((0, -1, .15), (0, 0, .12))[10:30, 14:26].mean(), .7 * clear)

    def test_tiled_picture_has_the_right_size(self):
        picture_file(self.dir.name); m = kit.image_material('print.png', size=(1., .5), name='planks 2'); self.assertIs(kit.material_of('planks 2'), m); self.assertIsNot(kit.image_material('print.png'), m); self.assertIs(kit.image_material('print.png', size=(1., .5), name='planks 2'), m)
        kit.sky((255, 255, 255), 1.); kit.box('wall', (0, 4), (0, .1), (0, 4), 'planks 2', 0); kit.finish()
        im = self.render((2, -4, 2), (2, 0, 2), (92, 92))              # 32 pixels per meter, so it repeats every 32 across and 16 down
        off = lambda axis, n: np.abs(im - np.roll(im, n, axis))[24:, 40:].mean(); self.assertLess(off(1, 32), .35 * off(1, 16)); self.assertLess(off(0, 16), .35 * off(0, 8))

    def test_missing_picture(self):
        with self.assertRaisesRegex(FileNotFoundError, 'missing'): kit.image_material('nothing.png')


    def test_overlapping_boxes_have_no_black_patch(self):
        kit.sky((255, 255, 255), 1.); kit.box('a', (-1, .5), (0, .1), (0, 1), 'white', 0); kit.box('b', (-.5, 1), (0, .1), (0, 1), 'white', 0); im = self.render((0, -1, .5), (0, 0, .5)); self.assertGreater(im.min(), .6 * im.max())


class Tool(unittest.TestCase):
    def test_finds_what_hangs_and_what_says_nothing(self):
        kit.reset('.'); kit.box('Table', (0, 1), (0, 1), (0, .7), 'white')
        for n, z in (('Cup', .7), ('Ghost', 1.2), ('object 3', .705)):
            with kit.thing(n, .3 if n == 'Cup' else .7, .5, 0, z): kit.cylinder('c', 0, 0, (0, .1), .04, 'white')
        kit.finish(); bpy.context.view_layer.update(); o = list(bpy.context.scene.objects); self.assertEqual(things.hanging(o), ['Ghost'])
        self.assertEqual([n for n in ('Box 2', 'thing', 'Part', 'Red box', 'Boxing glove', 'object 3') if things.vague(n)], ['Box 2', 'thing', 'Part', 'object 3'])

    def test_list(self):
        work = synthetic.shared_work()[0]
        open(os.path.join(work, 'things.py'), 'w').write("from kit import *\nbox('Floor', (0, 4), (0, 3), (-.1, 0), 'oak')\nwith area('Desk'):\n    with thing('Mug', 1, 1): jar('m', .1, .04, None)\n    with thing('Lost mug', 2, 1, 0, 1): jar('m', .1, .04, None)\ncamera('v', (0, -1, 1), (0, 1, 1))\n")
        self.assertIn('3 things', run(build, work, '--scene', 'things.py')); out = run(things, work); self.assertRegex(out, r'3 things in \d areas'); self.assertRegex(out, r'Desk \(2\)\n  Lost mug .*z 1\.00 to 1\.10\n  Mug '); self.assertIn('hang in the air (1): Lost mug', out)
        self.assertNotIn('Floor  ', run(things, work, '--find', 'mug'))
