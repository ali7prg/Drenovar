# Version 2 — closer to the reference in everything (self-acceptance)

Owner's note on v1: the trailer must be like the reference in everything, voice and no voice included, all about the game.

## What changed against v1
| Area | Reference | v1 | v2 |
|---|---|---|---|
| Voice | no narrator: in-character battle barks at 7.80, 14.44, 20.54, 24.3, 27.54, 30.48, 36.90, 43.48, 47.02, 56.62, 71.86, 77.50, 81.32, 85.30 | calm narrator, 9 lines | in-character voices at the same moments (table below); no narrator |
| Speech-free | 0–7.8, 32–36.9, 38.7–43.5, 50.5–56.6, 59.8–71.9, 75.4–77.5 | partly | the same stretches are silent |
| Title cards | 6: 12.05 / 19.18 / 31.94 / 54.03 / 61.49 / 70.80 | 4 | 6: 12.09 / 19.07 / 32.09 / 54.02 / 61.47 / 70.77, each with its hit and riser |
| Picture | — | as captured | finishing grade on every game clip: contrast 1.05, saturation 1.10, warm highlights, light sharpening against the 0.77 render scale, soft vignette |

## Voice track (`audio/vo.json`)
Who speaks is the game's own cast: Ostap, the settlement's leader, whose story lines in the build are Kokoro `bm_lewis`
(matched by spectral DTW against `c2_ost_show` and `l08_ost_many`); Danko and the orc warden are the build's own voice files;
the soldiers' war cries are the build's `sfx/voice/war_cry_*`.

| Ref TC | Ref function | Ours TC | Who | Line | Over |
|---|---|---|---|---|---|
| 07.80 | hero's call to arms over the menus | 07.85 | Ostap | To arms! | the hunt window |
| 09.7– | | 10.15 | Ostap | We hunt the Velkor! | the column leaves the gate |
| 14.44 | order in the first clash | 14.45 | Ostap | Spears! Hold your ground! | Tenerys at the crossing, Velkor's antlers on the spears |
| 20.54 | | 20.55 | Ostap | Knights, ride! | lands on the cut to the knights riding in |
| 22.70 | | 22.45 | Ostap | Archers... loose! | the volley and its hits |
| 24.32 | shout of the troops | 24.35 | soldiers | war cry | the hits on Tenerys |
| 27.54 | | 27.55 | Ostap | Bring it down! | Tenerys / Velkor |
| 30.48 | | 30.50 | soldiers | war cry | the charge into the Forebear's lane |
| 36.90 | | 36.90 | Ostap | Every blade counts. | Army window → Swordsman card |
| 43.48 | | 43.50 | Ostap | Send them all. Bring them home. | «All available» → the squad meets the beast |
| 47.02 | calm line over rest | 47.05 | Danko (game) | They moved the prisoners at dusk. I know which trail they took. | the settlement, the glide out to the forest |
| 56.62 | villain's line | 56.65 | warden (game) | Walk the edge till dusk. Nobody leaves. | the guardian at the cage |
| 71.86 | rally over the last title | 71.90 / 73.55 | Ostap | Raise the banners! / Stand with me! | «FACE THE FOREBEAR», the rush |
| 77.50 | villain's threat before the pause | 77.55 | warden (game) | Nobody leaves. | the rush, ends on the black |
| 81.32 | hero's cry in the climax | 81.30 | Ostap | For Drenovar! | the Forebear's lunge, before its fall |
| 85.30 | last voice on the end card | 85.30 | soldiers | war cry (victory) | the DRENOVAR card |

Checks on the final mix: phone-speaker simulation + Whisper 14/14 lines heard (the two below 100 % are homophones:
«two arms», «night's ride»); the names are said right («Velkor», «Drenovar», phonemes set by hand). Voice 7–15 dB over the
music and the game sound on every line. −14.0 LUFS, −1.0 dBTP, LRA 3.4 LU.

## Titles
«CHOOSE YOUR HUNT» · «HOLD THE LINE» · «BUILD YOUR ARMY» · «ENTER THE / FOREST OF THE LOST» · «SOMETHING OLD / IS WAKING» ·
«FACE THE FOREBEAR»; Noto Serif (the game's title face) with the glitch-in; read at full resolution, no errors.
The roar under «SOMETHING OLD IS WAKING» keeps its level (−3 dB instead of −8 dB under the other cards).

## Unchanged and still true
Same cut (54 shots on the reference's grid), same takes from the Windows build `desktop-v0.6.0-b1032-pc4`, 2600 frames,
30 fps, no dropped frames; game sound in sync by construction. Not done: 60 fps and the High preset (CPU rendering under
Wine, see `CAPTURE.md`).
