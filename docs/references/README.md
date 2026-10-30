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

## 2. TouchDesigner tutorial: image/video mapped onto a GPU particle cloud ("Memory Crisis" December special)
- Added 2026-10-29: the owner pasted the transcript (no link or title given). Techniques as the transcript describes them; the visuals haven't been seen.
- The presenter asks viewers to interpret the technique rather than copy their personal artwork. We take techniques only, not the look.
- Technique (TouchDesigner, Particles GPU):
  1. Source image fit to a square (1000×1000), ideally a transparent cutout (or chroma-keyed) so only the subject becomes particles.
  2. Birth positions from a UV grid (two ramps → R, G), with **blue = height from the image**, through a Level whose "high B" sets the depth amount (0.2 used: "a cool middle ground" between flat 2D and strong relief).
  3. Particles GPU born on that map: **~20,000 born per frame, life 4 s ± 4**, point material, size 0.05–0.2, no gravity, no bounce. **Color sampled from the image** at birth.
  4. **Turbulence** makes the cloud drift and shimmer: magnitude 0.075, per-axis 0.05, a **small period (0.05) = fine, fuzzy motion** (bigger = broad swirls). Particles keep dying and being reborn on the image, so it stays recognizable while alive.
  5. Interactive camera in the viewer: left-drag rotates, **right-drag moves (pans)**, **middle-button drag left/right zooms**.
  6. Post / artwork stage:
     - **Feedback trails**: composite over a feedback loop with blur (filter 2, step 0.8) and a level at opacity 0.995 (long fading trails). The render was switched to 32-bit float "to have better colors".
     - **The original image composited back** through an animated noise matte (luminance; period 2, offset 0.995, amplitude 0.75, slow time), so patches of the solid image appear through the particles.
     - Two noises (mono and color) composited for abstract color; a solid **background color** under it (bright orange in the example).
  7. Runs at 4K 60 fps in the tutorial.

## 3. TouchDesigner tutorial: image instancing (2D texture → 3D grid of boxes)
- Added 2026-10-29: the owner pasted the transcript (no link or title given). Techniques only; the visuals haven't been seen.
- Technique (TouchDesigner, TOP-driven instancing):
  1. A grid of **instanced boxes** (500×500, scale 0.015), positions from two ramps remapped to −5…5 (32-bit float textures).
  2. **Height (Y) from the image**, strength ~0.2. **Scale from luminance** was tried (it gets slow with big boxes). **Color per instance from the image.**
  3. **Phong + a cone light** with a soft roll-off so the grid's edges fall into darkness ("looks like it's infinite"). The whole grid **slowly rotates** (time × 0.05).
  4. Render 1080², anti-aliasing 16× (32× on a strong GPU); low AA shows moiré.
  5. **Tilt-shift**: luma blur driven by a vertical ramp (sharp band in the middle).
  6. **Reaction-diffusion** sketch (noise → feedback → blurs / subtract / level → displace by its own slope) as an animated height and color source. **Emboss** to fake shadowed relief. Composited onto the image with *difference*.
  7. **Film grain** over the result.

## 4. "SHADES (Alix Perez x EPROM) - Digital Mirage" (Proximity)
- Link: https://www.youtube.com/watch?v=QmSDSMmjaHA (a 52-minute DJ-set livestream recording, 2020; the page carries an epilepsy warning).
- Added 2026-10-30. Owner: "I love the lighting, texture, and atmosphere of this."
- **What was actually looked at:** 11 still frames, sampled in the built-in browser at 2:00, 7:00, 10:00, 13:00, 19:00, 25:00, 28:00, 31:00, 37:00, 43:00 and 49:00 (low-resolution stream). Motion, cut timing and how the visuals follow the music were **not** observed.
- Seen in those frames:
  - **Overall:** very low-key and almost monochrome. Most of the frame sits near black, with neutral or cold grey mid-tones and only small areas of bright white.
  - **Lighting:** hard, single-source side light on the performers. Faces and arms are lit, and the rest falls into deep shadow (25:00, 28:00).
  - **Glowing white elements on black:** a thin glowing ring like an eclipse over dark terrain (2:00); thin bright white outline strokes over a dark scratched surface (10:00); a wispy, smoke-like white edge at the frame side (7:00).
  - **Texture:** grainy, rough near-black surfaces like rock, smoke or the moon (19:00, 37:00). Visible film grain, scratches and specks; an analog film look (37:00).
  - **Particles:** fine pale dust or ash specks floating over a soft dark smoky shape (43:00), and small orange ember sparks (31:00).
  - **Colour accents:** in one frame (31:00), a desaturated cool blue-grey figure with **red-orange glowing, burning edges**. Otherwise colour is almost absent.
  - **Graphics:** fragmented white typography (13:00) and white occult sigil symbols at the frame edges (37:00).
  - **Blackout:** at least one fully black frame (49:00).
- Mapped onto ParticleVJ: the "Shades (ref 4)" preset and the list of missing pieces in `docs/ARCHITECTURE.md` (Phase 3 notes).
