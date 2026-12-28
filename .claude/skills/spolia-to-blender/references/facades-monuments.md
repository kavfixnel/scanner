# Facades, statues and monuments

**None of this has been tried on a real recording yet.** The tools do not depend on it being a room, but expect to
adapt, and tell the person that this is new ground.

## What is different

- **Reach.** Depth ends at about 5 m, so the upper floors of a house are not in the point cloud. Raise `--reach` to 5 and
  use `--confidence 1` if there is little. The photos still show the rest: once the wall's plane is known from the ground
  floor, `texture` can straighten the photos on that plane much higher up. Read the heights of windows and cornices
  from that picture, since its scale is known (its size in pixels divided by the size you gave in meters).
- **Straightening.** Without a floor the lowest large surface may be a step or a ledge. Check the views, and set `--floor`
  or `--turn` if needed.
- **Moving things.** People, cars and leaves leave streaks. Ignore them, and pick photos without them with `--images`.
- **Sun.** Direct sun weakens the depth sensor. The shadows are in the photos too, so do not add a second set: either
  put `sun()` where it really stood or use soft light with `sky()`.

## Facades

1. `prepare`, then find the wall's plane in the list of flat surfaces.
2. `texture WORK front --corners ...` over the whole front, larger than you think, to see where everything is.
3. Build the wall with `wall(..., openings)`, with real depth in the reveals. Depth is what makes a front look real, a
   photo on a flat card does not. Use `molding` for cornices and sills, `prism` for gables, `box` for shutters.
4. Use materials for plaster, brick and stone. Keep the photo for signs, paintings and ornament.
5. Light with `sun(35, direction)` from the side and `sky(horizon=...)`, so that the relief throws shadows.
6. Give it a ground, and a simple neighbor on each side, or it looks like a stage set.

## Statues and monuments

1. Walk all the way around when recording. One pass at each of two heights works better than one long pass.
2. Build pedestal, steps and plaques from parts.
3. Use `scanned('Statue', x, y, z, detail=.015)` for the shape that no block describes. It turns the points into a
   surface with the scan's colors. Give it a material such as `limestone` if the colors are patchy. Fine detail like
   faces will be soft, because the depth sensor does not see it. Say so to the person rather than promising more.
4. For a finer cloud, run `prepare` with `--voxel 0.01` and `--rate 10`. Drift then matters more, so check `--by-time`.
