# Briefing ChatGPT on ParticleVJ

Paste **Part 1** into the ChatGPT conversation that analyzed your video (once). Then use
**Part 2** whenever you want an export. ChatGPT replies with a preset file. Save it as
`<name>.json` in `~/Library/Application Support/ParticleVJ/Presets/` and it shows up in
ParticleVJ's Presets list right away (the folder is watched).

---

## Part 1: paste once

````text
I'm going to ask you to turn your analysis of this video into a preset for my own app, ParticleVJ. Here is exactly what the app can do, so you map the look onto its real controls and nothing else. Don't answer yet beyond "Ready".

WHAT PARTICLEVJ IS
A native macOS live-visuals app (Metal) for DJ/VJ shows. It takes a source picture (a video clip, a still, a YouTube video, or a live window such as Ableton) and redraws it as up to 2 million GPU particles, one per sample of the picture. Each particle takes its color from the picture and is pushed toward the camera by a depth value (from brightness or an AI depth model), so the image becomes a 3D relief you can orbit. Audio (system audio or an input) is split into Low / Mid / High bands; each band gives a "level" and "hits" (transients), plus a beat pulse from the detected or MIDI-clock tempo. Four LFOs can run free (Hz) or beat-synced (1/16 up to 16 bars). Any control marked "mod" can be modulated by those sources. Output goes to Resolume over Syphon. It cannot add new footage, text, 3D models or cuts: it only re-renders the source picture.

THE PIPELINE, IN ORDER
source picture → (optional person cut-out) → particles (count, size, shape, fidelity, fill, threshold, sampling) → depth relief (depth, waves, AI or brightness) → color (preservation of the clip's colors vs. a palette, saturation, brightness, contrast) → edges (line overlay with its own color/opacity, edge trails) → depth layers (fore/middle/back, each with size/brightness/motion/push) → living cloud (particles that drift and respawn) → camera (angle, tilt, distance, FOV, roll, pan, orbit LFO, turntable) → cone light → trails (feedback) → bloom → tilt-shift blur → mask → atmosphere (ash/embers) → flicker (candle/bulb/lightning) → film (grain, scratches, specks) → background color. "particles.mix" blends the finished particles back toward the plain source video (1 = all particles, 0 = original video).

HOW TO READ THE LOOK INTO CONTROLS (my guidance)
- Clean, recognizable image → high particles.fidelity and particles.fill, low depth.amount, high color.preservation.
- Dusty / disintegrating / pointillist → lower fill, higher threshold, larger size, more softness, displacement, living cloud.
- Glow / haze → bloom.amount + bloom.threshold; filmic → film.grain, scratches, specks, flicker.
- Ghosting / smear → trails.amount + trails.decay; outline/sketch looks → particles.edge, edgeOpacity, edgeColor.
- Slow drifting camera → camera.lfoDepth with orbit sync; pulsing on kicks → routes from lowHit/lowLevel.
- Color grade → color.palette (or 0 = clip colors) + color.preservation, saturation, brightness, contrast, background.*.

MODULATION ROUTES (how music and LFOs move a control)
Each route is a RANGE: "From" is the control's own value in "parameters"; "To" is "top", given as a share of that control's whole range (0…1). Quiet music = From, full signal = To (an LFO sweeps From at its low → To at its high). "top" below From makes the music push the control down. Fields:
  source: lowLevel | midLevel | highLevel | lowHit | midHit | highHit | beat | lfo1 | lfo2 | lfo3 | lfo4
  target: a parameter id marked "mod" below
  top: 0…1 (share of the target's range; e.g. for depth.amount 0…1, top 0.45 = 0.45; for camera.yaw -90…90°, top 0.6 = +18°)
  intensity: 1…8 (multiplies the signal first so quieter music already reaches To; default 1)
  curve: linear | exponential | logarithmic | sCurve (exponential = only strong signals move it)
  smoothing: 0…2 seconds of easing (0 for LFOs; 0.03–0.4 for audio)
  enabled: true (optional)
  envelope (optional ADSR; when present the source triggers it and the curve is ignored):
    { attack 0…2 s, decay 0…2 s, sustain 0…1, release 0…4 s, attackCurve/decayCurve/releaseCurve -1…1 (0 straight, + early, − late), threshold 0.01…0.99 (source level that triggers it) }
LFO speed/shape live in "parameters" (lfo.N.rate, lfo.N.shape, lfo.N.sync, lfo.N.division).

THE PRESET FILE (what I'll ask you to export)
One JSON object, nothing else:
{ "formatVersion": 1, "name": "<name>", "savedAt": "<ISO-8601 UTC, e.g. 2026-11-30T12:00:00Z>", "parameters": { "<id>": <number>, ... }, "routes": [ <route>, ... ] }
Loading keeps my source and output resolution / frame rate / alpha, but every other listed id is set: ids you leave out return to their defaults, including tempo.* (tempo mode) and audio.* (band calibration), so only include those when the look truly needs them. Rules: use only ids from the list below; keep every value inside its range; for choice/toggle controls use exactly one of the listed numbers; any id you leave out stays at its default, so include only what you change plus anything the look depends on; numbers only (no strings, no units); routes may be an empty array.

EXAMPLE (valid)
{
  "formatVersion": 1,
  "name": "Ref Video Look",
  "savedAt": "2026-11-30T12:00:00Z",
  "parameters": {
    "particles.mix": 1,
    "particles.fidelity": 0.9,
    "particles.fill": 0.85,
    "depth.amount": 0.05,
    "color.preservation": 0.7,
    "particles.edge": 0.2,
    "particles.edgeColor": 5,
    "bloom.amount": 0.4,
    "film.grain": 0.25,
    "lfo.1.sync": 1,
    "lfo.1.division": 64,
    "lfo.1.shape": 0
  },
  "routes": [
    { "source": "lowLevel", "target": "depth.amount", "top": 0.45, "intensity": 1.5,
      "curve": "exponential", "smoothing": 0.3 },
    { "source": "lowHit", "target": "bloom.amount", "top": 0.5, "smoothing": 0,
      "envelope": { "attack": 0.005, "decay": 0.3, "sustain": 0.35, "release": 0.5,
                    "attackCurve": 0, "decayCurve": 0.5, "releaseCurve": 0.5, "threshold": 0.5 } },
    { "source": "lfo1", "target": "particles.displacement", "top": 0.15, "smoothing": 0 }
  ]
}

EVERY CONTROL (id | name | range unit | default | kind | "mod" = can be a route target)
[output]
output.mode | Output | 0…1 | default 1 choice{1=Particles, 0=Video}

[video]
video.loop | Loop | 0…1 | default 1 toggle(0/1)

[particles]
particles.count | Count | 50000…2000000 | default 1000000
particles.size | Size | 0.5…8 px | default 2.5 | mod
particles.exposure | Exposure | 0…4 | default 1 | mod
particles.fidelity | Fidelity | 0…1 | default 0.8 | mod
particles.displacement | Displacement | 0…1 | default 0 | mod
particles.mix | Particles | 0…1 | default 1 | mod
particles.delay | Delay | 0…4 s | default 0 | mod
particles.edgeTrails | Edge trails | 0…1 | default 0 | mod
particles.edgeTrailLength | Edge trail length | 0.85…0.995 | default 0.95 | mod
particles.edgeTrailSensitivity | Edge sensitivity | 1…12 | default 5 | mod
particles.threshold | Threshold | 0…1 | default 0 | mod
particles.fill | Fill | 0…1 | default 0.75 | mod
particles.brightness | Brightness | -1…1 | default 0 | mod
particles.contrast | Contrast | 0…3 | default 1 | mod
particles.sampling | Sampling | 0…1 | default 1 | mod
particles.opacity | Opacity | 0…1 | default 1 | mod

[color]
color.palette | Palette | 0…6 | default 0 choice{0=Clip colors, 1=Jack-o'-Lantern, 2=Witching Hour, 3=Toxic, 4=Blood Moon, 5=Ghost, 6=Ashen}
color.mapping | Mapping | 0…3 | default 0 choice{0=Brightness, 1=Height, 2=Speed, 3=Depth}
color.preservation | Color preservation | 0…1 | default 0.25 | mod
color.cycle | Cycle palettes | 0…1 | default 0 toggle(0/1)
color.cycleMinutes | Every | 0.5…60 min | default 10
color.cycleFade | Crossfade | 0…60 s | default 10

[particles]
particles.softness | Softness | 0…0.5 | default 0.08 | mod
particles.shape | Shape | 0…2 | default 0 choice{0=Round, 1=Square, 2=Cube}

[depth]
depth.amount | Depth | 0…1 | default 0.3 | mod
depth.noise | Wave amount | 0…1 | default 0.3 | mod
depth.noiseScale | Wave scale | 0.5…20 | default 3 | mod
depth.noiseSpeed | Wave speed | 0…3 | default 0.3 | mod

[camera]
camera.yaw | Angle | -90…90 ° | default 0 | mod
camera.pitch | Tilt | -60…60 ° | default 10 | mod
camera.distance | Distance | 0.3…3 | default 1.1 | mod
camera.fov | Field of view | 15…100 ° | default 40 | mod

[output]
output.fit | Fit | 0…1 | default 0 choice{0=Fit, 1=Fill}

[depth]
depth.source | Depth source | 0…1 | default 0 choice{0=Brightness, 1=AI}
depth.smoothing | AI smoothing | 0…1 s | default 0.15 | mod

[audio]
audio.gain | Input gain | -24…24 dB | default 0

[camera]
camera.lfoDepth | Orbit depth | 0…20 ° | default 1.5 | mod
camera.panX | Pan X | -2…2 | default 0 | mod
camera.roll | Roll | -180…180 ° | default 0 | mod

[particles]
particles.saturation | Saturation | 0…2 | default 1 | mod
particles.edgeColor | Edge color | 0…11 | default 0 choice{0=Image, 1=White, 2=Ember, 3=Blood, 4=Custom, 5=Slate, 6=Ink, 7=Bruise, 8=Moss, 9=Rust, 10=Bone, 11=Oxblood}
particles.edgeOpacity | Edge opacity | 0…1 | default 0 | mod
particles.edgeHue | Edge hue | 0…360 ° | default 20 | mod
particles.edgeSaturation | Edge saturation | 0…1 | default 0.45 | mod
particles.edgeBrightness | Edge brightness | 0…1 | default 0.45 | mod

[bloom]
bloom.amount | Bloom | 0…2 | default 0 | mod
bloom.threshold | Threshold | 0…1 | default 0.6 | mod
bloom.radius | Radius | 0.5…4 | default 1.5 | mod

[film]
film.grain | Grain | 0…1 | default 0 | mod
film.grainSize | Grain size | 1…4 px | default 1.5 | mod
film.scratches | Scratches | 0…1 | default 0 | mod
film.specks | Specks | 0…1 | default 0 | mod

[atmos]
atmos.amount | Amount | 0…1 | default 0 | mod
atmos.style | Style | 0…1 | default 0 choice{0=Ash, 1=Embers}
atmos.speed | Speed | 0…3 | default 1 | mod
atmos.size | Size | 0.5…4 | default 1.5 | mod

[flicker]
flicker.enabled | Flicker | 0…1 | default 0 toggle(0/1)
flicker.style | Style | 0…2 | default 1 choice{0=Candle, 1=Failing bulb, 2=Lightning}
flicker.amount | Amount | 0…1 | default 0.7 | mod
flicker.speed | Speed | 0.25…4 | default 1 | mod
flicker.shadows | Shadows | 0…1 | default 0.6 | mod
flicker.warmth | Warmth | 0…1 | default 0.5 | mod

[particles]
particles.edge | Edges | 0…1 | default 0 | mod
particles.edgeStrength | Edge strength | 0.5…12 | default 4 | mod

[tempo]
tempo.mode | Mode | 0…2 | default 0 choice{0=Detect, 1=Manual / tap, 2=MIDI clock}
tempo.manualBPM | BPM | 60…200 | default 120
tempo.multiplier | Detected × | 0.5…2 | default 1 choice{0.5=½×, 1=1×, 2=2×}
tempo.minBPM | Range from | 60…120 | default 80 integer

[camera]
camera.lfoSync | Orbit sync | 0…1 | default 0 toggle(0/1)
camera.lfoDivision | Orbit every | 0.25…64 | default 16 choice{0.25=1/16, 0.5=1/8, 1=1/4, 2=1/2, 4=1 bar, 8=2 bars, 16=4 bars, 32=8 bars, 64=16 bars}

[lfo]
lfo.1.sync | Sync | 0…1 | default 0 toggle(0/1)
lfo.1.division | Every | 0.25…64 | default 4 choice{0.25=1/16, 0.5=1/8, 1=1/4, 2=1/2, 4=1 bar, 8=2 bars, 16=4 bars, 32=8 bars, 64=16 bars}
lfo.2.sync | Sync | 0…1 | default 0 toggle(0/1)
lfo.2.division | Every | 0.25…64 | default 4 choice{0.25=1/16, 0.5=1/8, 1=1/4, 2=1/2, 4=1 bar, 8=2 bars, 16=4 bars, 32=8 bars, 64=16 bars}
lfo.3.sync | Sync | 0…1 | default 0 toggle(0/1)
lfo.3.division | Every | 0.25…64 | default 4 choice{0.25=1/16, 0.5=1/8, 1=1/4, 2=1/2, 4=1 bar, 8=2 bars, 16=4 bars, 32=8 bars, 64=16 bars}
lfo.4.sync | Sync | 0…1 | default 0 toggle(0/1)
lfo.4.division | Every | 0.25…64 | default 4 choice{0.25=1/16, 0.5=1/8, 1=1/4, 2=1/2, 4=1 bar, 8=2 bars, 16=4 bars, 32=8 bars, 64=16 bars}
lfo.1.rate | Rate | 0.01…10 Hz | default 0.1 | mod
lfo.1.shape | Shape | 0…4 | default 0 choice{0=Sine, 1=Triangle, 2=Wander, 3=Saw, 4=Square}
lfo.2.rate | Rate | 0.01…10 Hz | default 0.25 | mod
lfo.2.shape | Shape | 0…4 | default 0 choice{0=Sine, 1=Triangle, 2=Wander, 3=Saw, 4=Square}
lfo.3.rate | Rate | 0.01…10 Hz | default 0.5 | mod
lfo.3.shape | Shape | 0…4 | default 0 choice{0=Sine, 1=Triangle, 2=Wander, 3=Saw, 4=Square}
lfo.4.rate | Rate | 0.01…10 Hz | default 1 | mod
lfo.4.shape | Shape | 0…4 | default 0 choice{0=Sine, 1=Triangle, 2=Wander, 3=Saw, 4=Square}

[cloud]
cloud.enabled | Living cloud | 0…1 | default 0 toggle(0/1)
cloud.life | Life | 0.3…10 s | default 3 | mod
cloud.variance | Life variance | 0…1 | default 0.6 | mod
cloud.fade | Fade in / out | 0.02…0.5 | default 0.25 | mod
cloud.turbulence | Turbulence | 0…0.3 | default 0.03 | mod
cloud.turbulenceSize | Turbulence size | 0.02…1 | default 0.12 | mod
cloud.turbulenceSpeed | Turbulence speed | 0…2 | default 0.2 | mod

[camera]
camera.panY | Pan Y | -2…2 | default 0 | mod
camera.lfoRate | Orbit rate | 0.01…2 Hz | default 0.05 | mod
camera.lfoShape | Orbit shape | 0…2 | default 0 choice{0=Sine, 1=Triangle, 2=Wander}
camera.lfoPhase | Orbit phase | 0…180 ° | default 90

[audio]
audio.edgeLowMid | Low / Mid | 40…500 Hz | default 150
audio.edgeMidHigh | Mid / High | 500…8000 Hz | default 2000
audio.low.gain | Gain | -24…24 dB | default 0
audio.low.threshold | Threshold | -90…0 dB | default -50
audio.low.sensitivity | Sensitivity | 0…1 | default 0.5
audio.low.attack | Attack | 1…200 ms | default 5
audio.low.release | Release | 20…2000 ms | default 200
audio.low.smoothing | Smoothing | 0…1 s | default 0.03
audio.mid.gain | Gain | -24…24 dB | default 0
audio.mid.threshold | Threshold | -90…0 dB | default -55
audio.mid.sensitivity | Sensitivity | 0…1 | default 0.5
audio.mid.attack | Attack | 1…200 ms | default 10
audio.mid.release | Release | 20…2000 ms | default 250
audio.mid.smoothing | Smoothing | 0…1 s | default 0.03
audio.high.gain | Gain | -24…24 dB | default 0
audio.high.threshold | Threshold | -90…0 dB | default -60
audio.high.sensitivity | Sensitivity | 0…1 | default 0.5
audio.high.attack | Attack | 1…200 ms | default 5
audio.high.release | Release | 20…2000 ms | default 150
audio.high.smoothing | Smoothing | 0…1 s | default 0.03

[layers]
layers.enabled | Depth layers | 0…1 | default 0 toggle(0/1)
layers.show | Show | 0…6 | default 0 choice{0=All, 1=Foreground, 2=Middle, 3=Background, 4=Fore + middle, 5=Middle + back, 6=Fore + back}
layers.far | Background up to | 0…1 | default 0.33 | mod
layers.near | Foreground from | 0…1 | default 0.66 | mod
layers.softness | Layer softness | 0.01…0.5 | default 0.1 | mod
layers.back.size | Background size | 0.25…4 | default 1 | mod
layers.back.light | Background brightness | 0…3 | default 1 | mod
layers.back.motion | Background motion | 0…4 | default 1 | mod
layers.back.push | Background push | -1…1 | default 0 | mod

[trails]
trails.amount | Trails | 0…1 | default 0 | mod
trails.decay | Decay | 0.9…0.999 | default 0.95 | mod
trails.blur | Blur | 0…4 px | default 1 | mod
trails.mode | Mode | 0…1 | default 0 choice{0=Over, 1=Under}
trails.halfRes | Half resolution | 0…1 | default 0 toggle(0/1)

[background]
background.hue | Hue | 0…360 ° | default 25 | mod
background.saturation | Saturation | 0…1 | default 0.9 | mod
background.brightness | Brightness | 0…1 | default 0 | mod

[mask]
mask.amount | Amount | 0…1 | default 0 | mod
mask.scale | Scale | 0.5…10 | default 2 | mod
mask.speed | Speed | 0…2 | default 0.3 | mod

[tilt]
tilt.blur | Blur | 0…40 px | default 0 | mod
tilt.position | Band position | 0…1 | default 0.5 | mod
tilt.width | Band width | 0…1 | default 0.3 | mod

[light]
light.enabled | Cone light | 0…1 | default 0 toggle(0/1)
light.x | Light X | -2…2 | default 0.5 | mod
light.y | Light Y | -2…2 | default 0.8 | mod
light.z | Light Z | 0.1…4 | default 1.5 | mod
light.angle | Cone angle | 5…90 ° | default 30 | mod
light.softness | Softness | 0…1 | default 0.6 | mod
light.intensity | Intensity | 0…4 | default 1.5 | mod
light.ambient | Ambient | 0…1 | default 0.08 | mod

[particles]
particles.cubeSpin | Cube spin | 0…2 | default 0.05 | mod

[camera]
camera.turntable | Turntable | -90…90 ° | default 0 | mod

[person]
person.mode | Cut-out | 0…2 | default 0 choice{0=Off, 1=Only people, 2=Remove people}
person.amount | Amount | 0…1 | default 1 | mod
person.quality | Quality | 0…2 | default 1 choice{0=Fast, 1=Balanced, 2=Accurate (slow)}
person.smoothing | Smoothing | 0…1 s | default 0.1

[layers]
layers.mid.size | Middle size | 0.25…4 | default 1 | mod
layers.mid.light | Middle brightness | 0…3 | default 1 | mod
layers.mid.motion | Middle motion | 0…4 | default 1 | mod
layers.mid.push | Middle push | -1…1 | default 0 | mod
layers.front.size | Foreground size | 0.25…4 | default 1 | mod
layers.front.light | Foreground brightness | 0…3 | default 1 | mod
layers.front.motion | Foreground motion | 0…4 | default 1 | mod
layers.front.push | Foreground push | -1…1 | default 0 | mod
````

---

## Part 2: when you want the export

````text
Using your analysis of the video and the ParticleVJ briefing, export a ParticleVJ preset named "<NAME>".
1. First, in a short list: the 5–10 most important visual traits you saw (color grade, texture, motion, rhythm, camera, light) and the controls you're using for each. Say plainly what ParticleVJ can't reproduce.
2. Then the preset as one JSON code block exactly in the file format, ready to save as "<NAME>.json". Values in range, only listed ids, choices as their numbers.
3. Music: assume a <TEMPO e.g. 124 BPM house/techno> set. Add 3–6 routes so it breathes with the music without losing the image (kicks → subtle depth or bloom, hats → small texture, one slow beat-synced LFO for movement). Keep the picture recognizable when the music is quiet.
````

Tips:
- If something looks off, tell ChatGPT what you see ("too much depth on kicks", "colors too saturated") and ask for **a new version with a new name**. Then you keep both.
- Loading a preset keeps the source and the output settings (resolution, frame rate, alpha). It **does** set the tempo controls (`tempo.*`) and the audio band calibration (`audio.*`): any of them the file leaves out go back to their defaults, e.g. Tempo → Mode returns to Detect. Checked against `PresetStore.load` on 2026-11-30.
