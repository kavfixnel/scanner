# Scene kit

`scene.py` starts with `from kit import *`, which also gives `math`, `random` and `np`. Use `import bpy` for anything the
kit lacks. Meters, degrees, colors 0 to 255. x right, y away, z up. Names may repeat. Every part returns its Blender object.

Contents: Example, Things and areas, Parts, Ready-made things, Materials, Light and cameras, Tips

## Example

```python
from kit import *
H = 2.5
material('paint', 'plain', color=(214, 208, 196), rough=.9)
material('sofa', 'fabric', color=(96, 104, 98))

# room: walls listed counterclockwise, so the room is on their left
box('Floor', (0, 4), (0, 3), (-.1, 0), 'parquet', bevel=0)
box('Ceiling', (0, 4), (0, 3), (H, H + .1), 'ceiling', bevel=0)
wall('South wall', (0, 0), (4, 0), (0, H), .1, 'paint')
wall('East wall', (4, 0), (4, 3), (0, H), .3, 'paint', [(1, 2.2, .9, 2.1)])      # window: from, to, bottom, top
wall('North wall', (4, 3), (0, 3), (0, H), .1, 'paint')
wall('West wall', (0, 3), (0, 0), (0, H), .1, 'paint')

with area('Dining table'):
    with thing('Oak table', 2, 1.2, turn=20):                       # five parts, one object
        box('top', (-.6, .6), (-.4, .4), (.72, .75), 'oak', bevel=.006)
        for x in (-.55, .55):
            for y in (-.35, .35):
                box('leg', (x - .025, x + .025), (y - .025, y + .025), (0, .72), 'oak')
    for i in range(3):                                               # three objects: Water bottle, Water bottle 2, ...
        with thing('Water bottle', 1.8 + i * .09, 1.2, turn=i * 40, z=.75):
            bottle('b', .27, .035, 'glass', cap='steel')
    with thing('Wine bottle lying down', 2.2, 1.35, turn=15, z=.75 + .037, lean=90):
        bottle('b', .30, .037, 'green_glass', image='wine-label.png')
with thing('Sofa seat'):
    cushion('seat', (.4, 2.2), (2.1, 2.9), (.25, .45), 'sofa')

light('Window', (3.9, 1.6, 1.5), 120, 'AREA', (225, 235, 255), (1.2, 1.2), aim=(0, 1.6, 1))
light('Lamp', (1, 2.6, 1.6), 25)
sky((190, 205, 225), 1)
camera('view', (.4, .3, 1.6), (2.6, 2.2, .9), 22)
look(.5, white=5500)
```

## Things and areas

- `with thing(name, x=0, y=0, turn=0, z=0, tilt=0, lean=0):` All parts made inside become one object, whose origin is the
  middle of its bottom. Coordinates inside are relative to (x, y, z), so model a thing around (0, 0, 0) with its front
  towards −y. `turn=90` then makes it face +x, `180` +y, `-90` −x. `lean=90` lays an upright thing down along +x, and
  `tilt=-8` lets it lean back. A thing cannot be inside another thing: end the crate before you begin the bottle.
- `with area(name):` A collection in Blender's list. Can be nested, and opened again later under the same name.
- Parts outside of any thing become things of their own, which is right for floors and walls.
- `with frame(x, y, turn=0, z=0, tilt=0, lean=0):` Only moves the coordinates. Use it inside a thing for a part at an
  angle, or around several things that stand on a turned table.

Write a function for things that repeat, such as `def chair(name, x, y, turn): with thing(name, x, y, turn): ...`.

## Parts

| Call | What it makes |
| --- | --- |
| `box(name, (x0, x1), (y0, y1), (z0, z1), mat, bevel=.003, tilt=0, lean=0, faces=None)` | A block. `tilt` turns it about x, `lean` about y. Wood grain follows the longest side. `faces={'front': 'file.png', 'top': ...}` puts pictures on its sides (front, back, left, right, top) |
| `wall(name, a, b, (z0, z1), thickness, mat, openings)` | A wall from a to b. The line is the visible face, the thickness goes to its right |
| `cylinder(name, x, y, (z0, z1), r, mat, top=None)` | Upright. `top` is another radius at the top |
| `lathe(name, x, y, [(r, z), ...], mat)` | Anything round: bottles, pots, vases, lamps. For open vessels go up the outside and down the inside |
| `loft(name, x, y, [(w, d, corner radius, z), ...], mat)` | A body with rounded corners through these outlines, bottom to top: canisters, toolboxes, appliances. For open ones go up the outside and down the inside |
| `ball(name, (x, y, z), r, mat, squash=1)` | |
| `rod(name, a, b, r, mat)` | Round bar between two points |
| `tube(name, points, r, mat, closed=False)` | Cable, hose, bent handle |
| `ring(name, center, R, r, mat, axis='z')` | Rim, hoop |
| `prism(name, [(x, y), ...], (z0, z1), mat)` | Upright solid with any outline |
| `molding(name, a, b, z, [(out, up), ...], mat)` | A profile along a line, standing out to the left of a to b |
| `picture(name, tl, tr, bl, 'file.png', repeat=(1, 1), rough=.6)` | `textures/file.png` as a card. Use the corners given to `texture`, but a few mm in front of the wall |
| `disc(name, center, r, 'file.png', facing=(0, -1, 0))` | A round picture: sticker, coaster, dial |
| `label(name, x, y, (z0, z1), r, 'file.png', toward=-90, around=180, top=None)` | A picture bent around a round thing. Its middle faces `toward` (degrees from +x, −90 is the front) |
| `sheet(name, tl, tr, bl, 'file.png', curl=.02)` | A paper held at its upper edge |
| `cushion(name, x, y, z, mat, crown=.12, tilt=0, lean=0)` | Soft block for seats, backs and mattresses |
| `pillow(name, center, (w, h, thick), mat, turn=0, tilt=-20)` | Throw pillow |
| `curtain(name, a, b, (z0, z1), mat, folds=6, tied=None)` | |
| `drape(name, (x, y), (w, l), mat, over, turn=0, hang=.4)` | Cloth laid over the parts whose names start with one of the list `over`. They must exist already |
| `conifer(name, x, y, z, height, radius)`, `bush(name, center, size, leaves=6000)` | Plants |
| `scanned(name, x, y, z, detail=.02, mat=None)` | The scan itself as a surface within these limits, for shapes that no block describes |
| `hide('Ceiling')` | Leaves these parts out of the render, for views from above |

## Ready-made things

They stand around (0, 0, 0), so use them inside `with thing(...)`.

| Call | What it makes |
| --- | --- |
| `bottle(name, h, r, mat, fill=None, level=.7, neck=.013, shoulder=.62, cap='white', image=None)` | With content and a label if wanted |
| `jar(name, h, r, lid='white', mat, fill=None, level=.8, image=None)` | `lid=None` leaves it open |
| `vessel(name, x, y, z, [(r, height), ...], mat, wall=.003, fill=None, level=0, lid=None)` | Any hollow round thing: give only the outside, bottom to rim |
| `tub(name, w, d, h, mat, taper=.85, corner=.03, ribs=0)` | Open plastic box or crate |
| `carton(name, w, d, h, mat, flaps=(110, 110, 110, 110), faces=None)` | Open cardboard box. Flaps front, back, left, right: 0 shut, 180 flat outward, 270 hanging down, None for none |
| `crumple(name, center, (w, d, h), mat, folds=5, seed=0)` | Bag, cloth or jacket in a heap. Few folds and `rough=.3` for thick plastic |

## Materials

Use a preset by name, or define your own with `material(name, kind, **options)`. Take colors from the `color` tool or a
photo, and remember that they include the color of the light.

Presets: white black gray wall ceiling, steel chrome iron brass copper, oak pine walnut parquet, glass frosted brown_glass
green_glass, linen cardboard paper wicker, concrete sandstone limestone granite marble brick asphalt grass, needles leaves bark

| Kind | Options besides `color` and `rough` |
| --- | --- |
| `plain` | `metal`, `worn` (scratches and smudges, 0 to 1), `bump`, `coat` (varnish), `glow` (makes it shine by itself), `alpha` |
| `wood` | `scale`, `bump`. `color` can be three shades, dark to light |
| `planks` | `width`, `length`, `turn`, `gap`, `contrast` |
| `tiles` | `size`, `height`, `gap`, `joint` (color), `bond=.5` for brick, `vary` |
| `fabric` | `weave`, `sheen`, `bump` |
| `checks` | `second` (color), `size`, `stripes=True` |
| `stone` | `scale`, `bump`, `vary` |
| `brushed` | metal with fine scratches: `scale`, `wear` |
| `glass` | `solid` (0 clear to 1 milky), `reflect` |
| `wicker`, `leafy` | |

`image_material('file.png', rough, brightness=1.2, saturation=.8)` adjusts a texture. Pass it to `picture(..., mat=...)`. With
`size=(w, h)` in meters it repeats over any surface, and with `name='old planks'` it can be used by that name.

## Light and cameras

- `light(name, at, watts, kind='POINT', color, size, aim)`. `AREA` lights take `size=(w, h)` and `aim`, and are invisible.
  Use them for windows and ceiling lamps, together with a visible lamp made of a `plain` material with `glow`.
  `SPOT` takes `aim` and `angle`. Common strengths: lamp 10 to 40, ceiling light 40 to 80, window 80 to 200.
- `sun(elevation, direction, strength=3)`, `sky(color, strength, horizon=None)`.
- `camera(name, at, aim, lens=24)`. 18 to 24 shows most of a small room, 35 and more is for details.
- `look(exposure=0, white=6500)`. Exposure in stops.

## Tips

- Leave 1 to 2 mm between a picture or sticker and what it is on.
- A door is a frame, a leaf set back by a few cm and a handle. A window is a frame in a deep reveal.
- Fronts of kitchens and cupboards need gaps of 3 to 5 mm between doors, plus handles. That sells them.
- Clear glass on a dark background looks dark, as in life. If it looks gray everywhere, lower `solid`.
- Loose cables: `tube` through points from `random.Random(1)`, so that every build gives the same.
- When a name is wrong or a size is off, fix it in `scene.py`, not in Blender, or the next build undoes it.
- Set `object['skip_compare'] = True` for made-up parts that `compare` should not judge.
