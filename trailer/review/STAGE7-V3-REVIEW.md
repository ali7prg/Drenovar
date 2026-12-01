# Version 3 — film-trailer voice and a battle sound layer (self-acceptance)

Owner's note on v2: the voice must be cinematic — clear, epic, like a film; where the game's own battle sounds are not
enough, add sounds of the fight: warriors' attacks, the beasts' voices.

Picture and cut are v2's (same EDL, titles and grade); only the sound changed.

## Voice (`audio/vo.json`, `audio/cb_tts.py`)
- Engine: Chatterbox (Resemble AI, MIT) through ONNX Runtime, with its emotion-exaggeration control (0.8–1.0 on the battle
  calls, 0.5–0.7 on the spoken lines). Each speaker is cloned from his own lines in the published build
  (`audio/refs/`: Ostap = `c2_ost_show` + `l08_ost_many`, Danko = `c2_dan_dusk` + `l06_dan_cage`, the warden =
  `l01_orc_trail` + `l03_orc_edge`), so the characters keep their game voices but deliver like a film.
- Takes: 4 seeds per line, each transcribed and measured (loudness, pitch); chosen per line for a full transcript with
  no extra syllables and the strongest delivery. «Drenovar» needed a spelling the model says right («Drenovahr»).
- Film chain on every line: chest (+2.5 dB 140 Hz), boxiness out (−2.5 dB 420 Hz), diction (+3.5 dB 3 kHz), air, drive,
  4:1 compression, level on the speech itself; battle calls doubled (two detuned copies left/right); a large hall and a
  140 ms battlefield slap behind every voice; the warden one semitone lower with an octave-down undertone.
- Timing (reference voice moments kept): «Knights… ride!» starts at 19.98 so «Ride!» lands on the cut to the riding
  knights (20.93); «Archers… loose!» at 21.80 so «Loose!» lands on the cut to the volley (22.85) and the bowstrings follow;
  «For Drenovar!» moved to 79.55, right after the black, so the squad's volley answers it and the Forebear's roar (81.0)
  and fall stay clear.
- Check on the final mix (phone-speaker simulation + Whisper): 14/14 lines; only «To arms» is written «Two arms» (homophone).

## Battle sound layer (`audio/sfx_design.py`, `audio/sfx.json`)
Sources: the build's own CC0 sound files and 180 CC0 sounds from Freesound (`audio/sfx_sources.json`, 66 in use):
blade clashes, shield blocks, hits, swings, bow releases, arrows in flight and striking, warriors' grunts and war cries,
hooves and horses, a war horn, roars and growls (dragon/dinosaur layers for the Forebear, a bellow for Velkor, lion/wolf
snarls for Tenerys), giant stomps, debris, a heavy body fall.

1. Reinforcement in sync: the game sound of every battle clip is searched for the game's own events (template matching
   of its clash/flesh/bow/arrow/creature files, ±4 % pitch); each found event gets a heavier layer of its kind.
2. Hand-placed cues, from 4–6 fps frame strips of the clips:

| TC | What is seen | Sound |
|---|---|---|
| 00.00–02.56 | five cold-open blows | roar / snarl / bellow of each beast, blades, hits, a war cry |
| 09.80 | the column leaves the gate | war horn, hooves |
| 13.96 | the squad lands on Tenerys | war cry, blade clashes, Tenerys' roar |
| 15.12 | Velkor's antler sweep | Velkor's bellow, clashes and blocks on the flash frames |
| 20.93 | knights ride in | gallop, neigh |
| 22.95–24.2 | the volley | four bowstrings, arrows in flight, impacts, the beast's cry |
| 30.40 / 61.47 | the Forebear | its roar (dragon layers, pitched down), stomps, debris |
| 37.45 | Swordsman card | a blade drawn |
| 64.75 / 66.60 / 68.60 | stomp-wave rings | stomps with debris on each ring set, snarls, hits on the squad |
| 79.42–83.0 | climax | stomp on the ring telegraph, the squad's volley and war cries, the wind-up roar (81.0), the lunge whoosh (81.55), the body fall and dying breath (82.40–82.62) |
| 85.30 | end card | the squad's victory cry |

Around «Nobody… leaves.» (77.5) the layer steps back so the line stays clear.

## Mix
Battle layer +3 dB, score −2 dB against v2; music ducks 8 dB and the battle layer 7 dB under the voice. In the fights the
battle layer now sits at or above the score (cold open −14.6 vs −14.1 dB RMS, biggest fight −15.5 vs −17.8, climax −15.4
vs −19.3). −14.0 LUFS integrated, −1.0 dBTP, LRA 6.5 LU (reference 5.6).
