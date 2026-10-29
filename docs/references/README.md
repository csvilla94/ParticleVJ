# Reference visuals

Owner-provided references. Claude can't watch videos: notes here record only what the owner
said and what a page's text states. Add 6–10 screenshots or short clips per reference, with
a note on what you like in each (density, motion, color, depth, camera), before look tuning.

## 1. "Image & Video to 3D PointCloud in Touchdesigner Tutorial"
- Link: https://www.youtube.com/watch?v=3xNk2FgFKiM
- Added 2026-10-28. Owner: "This is what I'm going for": videos/images → 3D particle
  system using parallax.
- From the page text: only the title above (description not retrievable).
- Owner supplied the transcript (2026-10-28). Technique as described there (TouchDesigner):
  1. Fit the image/video to a grid (300×300 in the tutorial, ~90k points), "fit best" or
     "fill outside".
  2. Optional soft mask: a softened brightness threshold multiplied with the image to drop a
     busy background and keep the subject.
  3. Color per point from the image.
  4. **Depth = image (red channel) composited with an animated noise texture**, remapped to a
     small range (0–0.3) and used as Z. Animating the noise over time makes depth "pulse back
     and forth" in waves (noise period ~2–3, slow speed).
  5. Each point instanced as a tiny flat square (scaled ~0.03), Phong material, light, camera,
     black background; rotating the camera shows the 3D relief (the parallax).
  6. Styling: bloom (16-bit), optional "TV" look: pixelate, RGB delay (chromatic
     aberration), noise overlay composited with screen.
- No AI depth model is used: depth comes from brightness + noise.
- Visuals still not seen by Claude. Screenshots would still help for density, point size and
  camera motion.
