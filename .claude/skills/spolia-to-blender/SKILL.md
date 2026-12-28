---
name: spolia-to-blender
description: Turns a recording from Spolia, the iPhone LiDAR scanner app, into a clean 3D Blender model and photorealistic renders. Use it whenever someone wants to model, rebuild, visualize or render a room, apartment, facade, statue, monument or other place they scanned with Spolia or an iPhone, or points at a recording folder that holds odometry.csv, rgb.mp4 and depth/, even if they only say "render my scan", "make this scan look nice" or "turn this into 3D" and never mention Blender. Also use it to change, fix or re-render a model made this way, and to measure such a scan or make floor plans, elevations, point clouds or straightened wall and floor pictures from it.
compatibility: Needs Blender (developed and tested with 5.3 on macOS, other versions untested) and FFmpeg. Nothing else has to be installed.
---

# Spolia scan to Blender

A scan is noisy, has holes, and is colored by whatever light was on. So do not turn it into a mesh and call it done.
**Find out what every single thing is, measure where it stands, and rebuild each one as its own object, with its real
label or pattern from the photos.** That gives sharp edges, real materials and light that can be changed, and a model
whose owner can click on a bottle, a box or a shelf and delete it, with whatever is behind it still there. The aim is a
picture the owner recognizes at once. A few centimeters do not matter, a missing sofa does.

Rooms are what this was developed and tested on. Facades and monuments use the same tools but are untested: read
`references/facades-monuments.md` first, and tell the person so.

## Tools

Everything runs through one script, which starts Blender in the background with the right options:

```
S=<this skill's folder>/scripts/run.sh
$S prepare RECORDING WORK     recording -> point cloud, camera poses, numbered pictures, drift report
$S view WORK ...              measured plans and elevations
$S photo WORK 12 ...          a picture upright with a ruler; where things in it are; cuts out labels and flat fronts
$S color WORK X Y Z R         the scan's color at a place
$S texture WORK NAME ...      straightened picture of a flat surface, from the photos
$S build WORK ...             runs WORK/scene.py, saves WORK/model.blend, renders
$S things WORK                every object in the model, what hangs in the air, what has a useless name
$S compare WORK               how well the model fits the scan, what is missing, what is misplaced
$S test                       the skill's own tests (needs no scan)
```

`-h` after a tool shows all its options. WORK is a folder you choose. Put it outside any Git repository or make sure it
is ignored, because scans show the inside of someone's home and may hold its location. Never change the recording.
On a Mac, put `caffeinate -i` in front of long runs, since a sleeping Mac stops them. A laptop with its screen off may
get too hot and sleep anyway (`pmset -g log | grep Thermal` shows it), so render one picture at a time with pauses.

## Steps

### 1. Prepare

If the person did not say which recording, take the newest folder with an `odometry.csv` in their Downloads and say
which one you took. Unpack a zip into WORK. Then run `prepare` and read its report:

- **JUMP / SUGGESTION**: the phone lost its position. Everything after a jump may be shifted, so walls would appear
  twice. Check with `view WORK drift --look down --z 1 2 --by-time`: one wall as two parallel lines in different colors
  is drift, one clean line is fine. If it is real, run `prepare` again with `--skip` and compare the views. Do not skip
  just because it is suggested, since every skipped second is something not seen.
- **Flat surfaces**: floor is z = 0. The list gives walls, ceiling, table tops and fronts to the centimeter.

Look at `sheet.jpg` to learn what the place is. Scene coordinates: x right, y away, z up, meters. The largest wall is at
the back and faces −y.

### 2. List every thing

Go through the pictures one area at a time with `photo WORK 12` (and `--crop` for a closer look) and write down each
separate thing: what it is, what it is made of, its colors, what is printed on it, what it stands on, and the picture
that shows it best. Include what is inside open shelves, crates and glass doors, and on top of cupboards. "Red box" is
not enough: is it a gift box, a toy chest, a pizza carton? **Knowing what a thing is tells you the shape of the parts the
scan did not see**, and it is the difference between a room and a pile of blocks. If you cannot tell, look at another
picture before you guess.

This list is the plan for the model, and its names become the names of the objects. A full room can have several
hundred. Work through it area by area, so that there is always something to show.

### 3. Measure

Run `view WORK` for the standard set, and look at every picture. Then draw closer slices of each group of furniture,
because one plan never shows it all:

```
$S view WORK table-top --look down --x 0.5 2.5 --y 1 2.5 --z 0.6 1.2 --scale 400
$S view WORK back-wall --look north --y 2.5 4
```

There is a line every 0.5 m. For small things, `photo WORK 12 --at U,V U,V ...` gives the position of any pixel. Write down
x, y and z ranges for every thing on the list before modelling. What takes most time later is what was not measured here.

### 4. Labels, prints and patterns

These make things recognizable, so take them from the photos: labels, prints on cartons, box fronts, stickers, signs,
book covers, displays, papers, rugs, boards. Plain walls, wood, metal and cloth look better as materials, because photos
carry shadows and seams.

```
$S photo WORK 25 --cut wine-label --corners 1000,800 1400,810 1390,1300 1010,1290 --shape .08 .10
$S texture WORK rug --corners 1,3,0 3,3,0 1,1.5,0
```

`photo --cut` straightens four corners in one picture and is sharp enough to read. `texture` combines many pictures by
position, which suits walls, floors and large fronts. Look at each result.

**Never use one flat picture for several things**, such as the contents of a shelf or of a fridge, or a wall with things
on it. It looks flat from every other side, and nobody can remove one bottle from it. Model those things one by one.
A picture may show only what belongs to that one thing. If something stands in front of it or hangs on it:

- `photo WORK board.png --cut board-clean --erase U,V,U,V,...` paints it out of a straightened picture. So notes and
  postcards on a pinboard become things, and the board behind them is whole.
- Crop a clean repeat and tile it, with `picture(..., repeat=)`, or `image_material(..., size=(w, h))` for whole walls.
- With `texture`, lower `--tolerance` if things in front leak in, raise it if too much is left out, and choose pictures
  with `--images` if they disagree.

### 5. Build

Write `WORK/scene.py` with the parts in `references/scene-kit.md` (read it now). For more than about a hundred things,
keep one file per area and join them before each build. Work from large to small: room, large furniture, everything on
and in it, then lights where the real ones are, then two or three cameras at eye height (about 1.6 m), 18 to 28 mm,
standing where a person could stand.

- **One real thing, one `with thing(name, ...)` block**, however many parts it has. The bottle is one, the crate it stands
  in another, the shelf a third. Group them by place with `area()`. A row of twelve bottles is twelve things.
- **Name it as its owner would**: "Blue table lamp", not "cylinder 3". They will search Blender's list for it.
- **Build what is behind and below, too.** The wall behind the cupboard, the shelf under the box, the inside of the
  fridge: all of it shows once something is deleted.
- **Give each thing the parts it really has**: caps, lids, handles, hinges, feet, seams, gaps, cables, wheels. Vary the
  angle and the height of things a little. Nothing in a lived-in room stands in line.

**Show the person a render early**, at 48 samples, as soon as the first area stands. It tells you whether you are on the
right path.

Then run `things WORK`. It lists what touches nothing, which usually means that a height is wrong by a centimeter.

### 6. Compare with the photos

```
$S build WORK --camera photo:12 photo:40 --size 900 675 --samples 32
$S compare WORK
```

`photo:12` renders from exactly where picture 12 was taken and writes both side by side to `renders/compare-12.jpg`.
Nothing finds mistakes faster. Choose pictures that together show the whole place, list what differs, fix it, repeat.
Usually two or three rounds are enough. Look for: missing objects, wrong proportions, wrong color or shine, light that
comes from the wrong side, things that float or sink in.

`compare` finds what the eye misses. About 85% or more within 5 cm is good for a furnished room. Read its lists as hints:
glass, mirrors, black and shiny things scan badly, so a part with "nothing scanned near" it may still be right.

### 7. Final renders

`$S build WORK --camera all --size 2100 1400 --samples 256`. Look at each picture at full size before giving it to the
person. Before that, delete a few things from a copy of the model and render it once: there must be no hole, no black
patch, and nothing else may be gone. Hand over the pictures and `model.blend`, which has its textures packed inside, and
say how to use it: click on a thing in Blender and press Delete, or right-click an area in the list at the upper right to
hide or delete it with everything in it. Things that stood on a deleted table stay in the air, so delete those too.

Say plainly what is measured, what is a simplified stand-in and what you made up because the scan did not show it.

## When it does not look real

- **Flat or gray**: too much fill light. Weaken it, let the real lamps do the work, and raise `look(exposure)` instead.
- **Yellow or blue**: set `white` in `look()`, about 3500 to 5000 for lamps, 6500 for daylight.
- **Like plastic**: `rough` is too low, or a large surface has no variation. Use wood, stone or fabric kinds.
- **Like a pile of blocks**: a box stands in for something that has a shape. Go back to the photo and give it its parts.
- **Toy-like**: edges too round (`bevel`), or colors too strong. Real objects are duller than you remember, so use `color`.
- **Rays or specks**: more samples. For a filled bottle use `fill` in `bottle`, `jar` or `vessel`.
- **Straight lines lean**: keep `level=True` in `camera()`.

## Other questions

- How the files of a recording are laid out, and what their versions changed: `references/recording-format.md`
- Everything `scene.py` can use, with a complete example: `references/scene-kit.md`
- Buildings and statues: `references/facades-monuments.md`
