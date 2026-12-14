#!/usr/bin/env python3
"""DRENOVAR build 1024 — audio mastering pipeline (music, stingers, SFX, ambience).

Reads the licensed source downloads (see godot/project/assets/audio/CREDITS.md for every
source URL and licence) from SOURCES (a directory with one sub-directory per download, the
layout the sourcing step left in the scratchpad), and writes the game's OGG Vorbis files
into godot/project/assets/audio/ together with audio_manifest.json (per file: source,
licence key, loop offset, duration, loudness).

  python3 -I godot/tools/audio/audio_master.py SOURCES [--only PREFIX]

Mastering rules (task 1024):
- music: seamless loop (loopfind.py), -16 LUFS integrated, true peak <= -1 dBTP,
  44.1 kHz stereo, Vorbis q5; the game loops it from `loop_offset`.
- stingers: -16 LUFS, <= -1 dBTP, stereo q5, short fade-out.
- SFX: mono (spatial) unless marked stereo, leading silence cut to <= 2 ms, tail fade,
  sample peak -3 dBFS (true peak checked <= -1 dBTP after encoding), Vorbis q4.
- ambience beds: seamless crossfaded loop, -20 LUFS, Vorbis q3 (stereo).
- build 1035 creature voices (CREATURE, sfx/creature/<species>/<role>_<i>.ogg): layered designs (animal
  vocal or wood/earth, the same vocal pitched down at the same timing (ffmpeg rubberband) for the chest,
  recorded thuds and booms for the low end, a transient), soft saturation, compression and transient
  limiting, then mastered like the SFX (mono, peak -3 dBFS, true peak <= -1 dBTP, Vorbis q4).
  Rebuild them alone with  --only sfx/creature/
Only ffmpeg and numpy are used; nothing from the downloads is executed.
"""
import json
import os
import re
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import loopfind  # noqa: E402

SR = 44100
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "project", "assets", "audio"))

# ----------------------------------------------------------------------------- recipes
# src paths are relative to SOURCES. "lic" is a key of LICENSES in credits.py.
MUSIC = [
    # City / base: calm-heroic. Two pieces alternate (the director rotates after one loop).
    {"out": "music/city_irelands_coast.ogg", "src": "ireland_live/Ireland%27s%20Coast%20%28Video%20Game%20Soundtrack%20-Live%29_0.mp3",
     "lic": "mp_ireland_live", "start": (95, 125), "end": (180, 200), "len": (70, 95)},
    {"out": "music/city_woodland_fantasy.ogg", "src": "woodland_fantasy/Woodland%20Fantasy_0.mp3",
     "lic": "mp_woodland", "start": (20, 45), "end": (105, 140), "len": (80, 110)},
    # World map: heroic, adventurous (choir and strings; the main section repeats almost exactly).
    {"out": "music/world_heroic_demise.ogg", "src": "heroic_demise/Heroic%20Demise%20%28New%29_0.mp3",
     "lic": "mp_heroic_demise", "start": (45, 75), "end": (190, 230), "len": (140, 170)},
    # Forest adventure: mysterious, tense.
    {"out": "music/forest_mystery_forest.ogg", "src": "mystery_forest/Mystery%20Forest.ogg",
     "lic": "az_mystery_forest", "start": (30, 60), "end": (90, 125), "len": (55, 75)},
    # Battle / fight: epic, driving (the action section of a film cue; the quiet opening is cut).
    {"out": "music/battle_defying_commodus.ogg", "src": "defying_commodus/Defying%20Commodus_0.mp3",
     "lic": "mp_commodus", "trim": 15.0, "start": (20, 75), "end": (60, 124), "len": (40, 56)},
]

STINGERS = [
    {"out": "stingers/victory.ogg", "src": "lively_meadow/x/Lively Meadow Collection/Lively Meadow Victory Fanfare.wav", "lic": "mp_lively_meadow",
     "seg": (0.0, 7.5), "fade": 0.6},
    {"out": "stingers/defeat.ogg", "src": "brother_live/Tropic%20Strike%20-%201M2%20-%20_You%20Were%20My%20Brother__0.mp3",
     "lic": "mp_brother_live", "seg": (2.0, 7.0), "fade": 2.5},
    {"out": "stingers/construction_done.ogg", "src": "fs_350428/350428_4557960-hq.ogg", "lic": "fs_350428",
     "seg": (0.0, 6.6), "fade": 1.0},
    {"out": "stingers/reward.ogg", "src": "fs_610703/610703_7772719-hq.ogg", "lic": "fs_610703",
     "seg": (0.0, 3.2), "fade": 1.0},
]

AMBIENT = [
    {"out": "ambient/city_birds.ogg", "src": "fs_274175/274175_1196472-hq.ogg", "lic": "fs_274175", "seg": (2.0, 46.0)},
    {"out": "ambient/city_market.ogg", "src": "fs_424790/424790_2927958-hq.ogg", "lic": "fs_424790", "seg": (0.0, 8.6), "xfade": 1.0},
    {"out": "ambient/world_wind.ogg", "src": "fs_117611/117611_854782-hq.ogg", "lic": "fs_117611", "seg": (1.0, 33.0)},
    {"out": "ambient/forest_birds.ogg", "src": "fs_385280/385280_2341984-hq.ogg", "lic": "fs_385280", "seg": (10.0, 58.0)},
    {"out": "ambient/battle_din.ogg", "src": "fs_563011/563011_6253486-hq.ogg", "lic": "fs_563011", "seg": (1.0, 16.0),
     "af": "highpass=f=120,lowpass=f=5200", "xfade": 1.5},
]


def S(src, lic, **kw):
    d = {"src": src, "lic": lic}
    d.update(kw)
    return d


K_INT = "k_interface/x/Audio/"
K_RPG = "k_rpg/x/OGG/"
RD_RPG = "rd_rpg/x/"
RD_MW = "rd_metalwood/x/"
RD_CR = "rd_creature/x/"
RD_BR = "rd_break/x/"
MS_I = "ms_impacts/x/"
MS_I2 = "ms_impacts2/x/"
MS_T = "ms_textures/x/"

# event file stem -> list of variants. A variant is one source (optionally a segment, an
# automatic pick among the hits of a multi-take file, a pitch shift) and optional layers.
SFX = {
    # ---------------------------------------------------------------- UI (bus UI, 2D)
    "ui/press": [S(K_RPG + "bookPlace1.ogg", "kenney_rpg", layers=[S(K_INT + "click_003.ogg", "kenney_interface", gain=-14)], maxlen=0.22),
                 S(K_RPG + "bookPlace2.ogg", "kenney_rpg", layers=[S(K_INT + "click_002.ogg", "kenney_interface", gain=-14)], maxlen=0.22),
                 S(K_RPG + "bookPlace3.ogg", "kenney_rpg", layers=[S(K_INT + "click_003.ogg", "kenney_interface", gain=-14)], maxlen=0.22)],
    "ui/toggle": [S(K_RPG + "metalLatch.ogg", "kenney_rpg", maxlen=0.25), S(RD_RPG + "lock_02.ogg", "rd_rpg", maxlen=0.25)],
    "ui/tab": [S("fs_397548/397548_6142149-hq.ogg", "fs_397548", maxlen=0.45), S(K_RPG + "bookFlip2.ogg", "kenney_rpg", maxlen=0.4),
               S(K_RPG + "bookFlip3.ogg", "kenney_rpg", maxlen=0.3)],
    "ui/open": [S(RD_RPG + "book_01.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.5, fade=0.15), S(RD_RPG + "book_03.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.5, fade=0.15)],
    "ui/close": [S(K_RPG + "bookClose.ogg", "kenney_rpg", maxlen=0.3)],
    "ui/error": [S(RD_RPG + "wood_03.ogg", "rd_rpg", maxlen=0.3, semitones=-3, layers=[S(K_INT + "error_008.ogg", "kenney_interface", gain=-9)]),
                 S(K_RPG + "dropLeather.ogg", "kenney_rpg", maxlen=0.3, layers=[S(K_INT + "error_008.ogg", "kenney_interface", gain=-9)])],
    "ui/purchase": [S(K_RPG + "handleCoins.ogg", "kenney_rpg", keep=True, soft=True, maxlen=0.8), S(K_RPG + "handleCoins2.ogg", "kenney_rpg", keep=True, soft=True, maxlen=0.5),
                    S(RD_RPG + "item_coins_01.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.5)],
    "ui/collect": [S(RD_RPG + "item_coins_02.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.7), S(RD_RPG + "item_coins_03.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.6),
                   S("fs_338260/338260_4136102-hq.ogg", "fs_338260", keep=True, soft=True, maxlen=1.2)],
    "ui/reward": [S(RD_RPG + "item_gem_04.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.7), S(RD_RPG + "item_gem_01.ogg", "rd_rpg", keep=True, soft=True, maxlen=0.4)],
    "ui/slider": [S(K_INT + "tick_002.ogg", "kenney_interface", maxlen=0.06)],
    "ui/puzzle_right": [S(RD_RPG + "item_gem_01.ogg", "rd_rpg", maxlen=0.4, layers=[S(K_RPG + "metalLatch.ogg", "kenney_rpg", gain=-8)])],
    "ui/puzzle_wrong": [S(RD_RPG + "wood_03.ogg", "rd_rpg", maxlen=0.35, semitones=-5, layers=[S(K_RPG + "creak3.ogg", "kenney_rpg", gain=-8)])],
    "ui/train": [S(K_RPG + "drawKnife3.ogg", "kenney_rpg", maxlen=0.45), S(K_RPG + "drawKnife2.ogg", "kenney_rpg", maxlen=0.45)],
    "ui/speedup": [S("swishes/x/swishes/swish-7.wav", "ad_swishes", maxlen=0.5), S("swishes/x/swishes/swish-9.wav", "ad_swishes", maxlen=0.5)],
    "ui/build_start": [S(RD_MW + "wood_hammer_01.ogg", "rd_metalwood", keep=True, soft=True, maxlen=0.9), S(RD_MW + "wood_hammer_02.ogg", "rd_metalwood", keep=True, soft=True, maxlen=0.9)],
    "ui/building_tap": [S(RD_RPG + "wood_03.ogg", "rd_rpg", maxlen=0.25), S(RD_RPG + "wood_05.ogg", "rd_rpg", maxlen=0.25)],
    "ui/march": [S("fs_392180/392180_4478330-hq.ogg", "fs_392180", keep=True, soft=True, maxlen=3.6, fade=0.9, stereo=True),
                 S("fs_402753/402753_4701691-hq.ogg", "fs_402753", keep=True, soft=True, maxlen=3.6, fade=0.9, stereo=True)],
    # ---------------------------------------------------------------- city works (spatial)
    "city/hammer": [S("fs_204946/204946_850742-hq.ogg", "fs_204946", pick=0, maxlen=0.45),
                    S("fs_204946/204946_850742-hq.ogg", "fs_204946", pick=1, maxlen=0.45),
                    S("fs_540139/540139_10965608-hq.ogg", "fs_540139", pick=0, maxlen=0.45),
                    S(RD_MW + "hammer_02.ogg", "rd_metalwood", maxlen=0.45)],
    "city/axe": [S("fs_421928/421928_8090574-hq.ogg", "fs_421928", maxlen=0.5), S("fs_421929/421929_8090574-hq.ogg", "fs_421929", maxlen=0.5),
                 S("fs_419928/419928_8373708-hq.ogg", "fs_419928", pick=0, maxlen=0.6)],
    "city/tree_fall": [S("fs_494071/494071_2247456-hq.ogg", "fs_494071", keep=True, soft=True, seg=(3.3, 3.6), fade=0.8)],
    "city/build_done": [S(RD_RPG + "item_gem_04.ogg", "rd_rpg", maxlen=0.7, layers=[S(RD_MW + "wood_slam_01.ogg", "rd_metalwood", gain=-6)])],
    # ---------------------------------------------------------------- combat (spatial)
    "combat/clash": [S("sn_clash/x/sword_clash.%d.ogg" % i, "sn_clash", maxlen=0.7) for i in (1, 3, 5, 7)]
                    + [S(MS_I + "Sabre Norse Sword Blade on Blade.wav", "ms_impacts", pick=0, maxlen=0.8),
                       S(MS_I2 + "Spear Norse Sword Blade on Blade.wav", "ms_impacts", pick=1, maxlen=0.8)],
    "combat/swing": [S("sn_sword/x/sword - StarNinjas/sword.%d.ogg" % i, "sn_sword", maxlen=0.5) for i in (1, 4, 7)],
    "combat/shield": [S("sn_shield/x/impact.%d.ogg" % i, "sn_shield", maxlen=0.6) for i in (1, 4, 8)],
    "combat/flesh": [S("fs_259542/259542_2316086-hq.ogg", "fs_259542", pick=i, maxlen=0.45) for i in (0, 1, 2)]
                    + [S(K_RPG + "knifeSlice2.ogg", "kenney_rpg", maxlen=0.4)],
    "combat/armor": [S(MS_I + "Mace Norse Sword Blade.wav", "ms_impacts", pick=0, maxlen=0.7),
                     S(MS_I + "Mace Sabre Blade.wav", "ms_impacts", pick=0, maxlen=0.7),
                     S(RD_MW + "metal_hit_02.ogg", "rd_metalwood", maxlen=0.6)],
    "combat/wood": [S("sn_shield/x/impact.%d.ogg" % i, "sn_shield", maxlen=0.6) for i in (2, 6)]
                   + [S(MS_I + "Axe Spear Haft on Haft.wav", "ms_impacts", pick=0, maxlen=0.6)],
    "combat/bow": [S("fs_394179/394179_7280678-hq.ogg", "fs_394179", maxlen=0.6), S(MS_T + "English Longbow Shoot.wav", "ms_textures", pick=0, maxlen=0.7),
                   S(MS_T + "Scythian Recurve Shoot.wav", "ms_textures", pick=0, maxlen=0.7)],
    "combat/crossbow": [S(MS_T + "Crossbow Shoot.wav", "ms_textures", pick=0, maxlen=0.8), S("fs_163453/163453_2263027-hq.ogg", "fs_163453", maxlen=0.5)],
    "combat/arrow_hit": [S("fs_205938/205938_3842302-hq.ogg", "fs_205938", maxlen=0.5), S("fs_521552/521552_11543986-hq.ogg", "fs_521552", maxlen=0.4),
                         S("fs_708223/708223_14777969-hq.ogg", "fs_708223", maxlen=0.7)],
    "combat/javelin": [S("swishes/x/swishes/swish-%d.wav" % i, "ad_swishes", maxlen=0.45) for i in (3, 5)],
    "combat/foot": [S(K_RPG + "footstep0%d.ogg" % i, "kenney_rpg", maxlen=0.25) for i in (1, 4, 7)],
    "combat/hoof": [S("horse_gallop_cb/x/ground.mp3", "cb_gallop", maxlen=0.35), S("horse_gallop_cb/x/grass.mp3", "cb_gallop", maxlen=0.35),
                    S("horse_gallop_cb/x/muffled.mp3", "cb_gallop", maxlen=0.35)],
    "combat/fall": [S(K_RPG + "dropLeather.ogg", "kenney_rpg", maxlen=0.6, keep=True, layers=[S(RD_MW + "metal_falling_01.ogg", "rd_metalwood", gain=-9, keep=True)]),
                    S(K_RPG + "dropLeather.ogg", "kenney_rpg", maxlen=0.6, semitones=-2, keep=True, layers=[S(K_RPG + "beltHandle1.ogg", "kenney_rpg", gain=-10)])],
    "combat/creature_hurt": [S(RD_CR + "hurt_0%d.ogg" % i, "rd_creature", soft=True, maxlen=0.9) for i in (1, 3, 5)],
    "combat/creature_roar": [S("troll/troll-roars_0.ogg", "dar_troll", pick=0, soft=True, maxlen=2.4, fade=0.4),
                             S("bear/x/ogg/bear_01.ogg", "antum_bear", soft=True, maxlen=1.2), S("troll/troll-roars_0.ogg", "dar_troll", pick=1, soft=True, maxlen=2.4, fade=0.4)],
    "combat/creature_death": [S("fs_734841/734841_14713973-hq.ogg", "fs_734841", soft=True, maxlen=3.0, fade=0.8), S(RD_CR + "scream_02.ogg", "rd_creature", soft=True, maxlen=1.6, fade=0.4)],
    "combat/horn": [S("fs_539956/539956_4366671-hq.ogg", "fs_539956", keep=True, soft=True, maxlen=4.0, fade=1.0)],
    # ---------------------------------------------------------------- voices (bus Voice, spatial)
    "voice/war_cry": [S("fs_521830/521830_3718141-hq.ogg", "fs_521830", keep=True, soft=True, maxlen=1.9), S("fs_521831/521831_3718141-hq.ogg", "fs_521831", keep=True, soft=True, maxlen=2.7),
                      S("fs_521832/521832_3718141-hq.ogg", "fs_521832", keep=True, soft=True, maxlen=1.2)],
    "voice/soldier_death": [S("grunts/death%20pain%20grunts.wav", "bard_grunts", pick=i, soft=True, maxlen=1.2, fade=0.25) for i in (0, 2, 4)],
    "voice/soldier_hurt": [S("fs_610998/610998_1038806-hq.ogg", "fs_610998", pick=i, soft=True, maxlen=0.8, fade=0.15) for i in (0, 3)]
                          + [S("fs_547209/547209_129727-hq.ogg", "fs_547209", soft=True, maxlen=0.4)],
    # ---------------------------------------------------------------- forest adventure
    "forest/horse_neigh": [S("fs_149024/149024_2581089-hq.ogg", "fs_149024", soft=True, maxlen=2.4, fade=0.5),
                           S("fs_437110/437110_2524442-hq.ogg", "fs_437110", pick=0, soft=True, maxlen=2.4, fade=0.5)],
    "forest/horse_snort": [S("fs_437111/437111_2524442-hq.ogg", "fs_437111", pick=i, soft=True, maxlen=1.0, fade=0.2) for i in (0, 1, 2)]
                          + [S("fs_538697/538697_11519060-hq.ogg", "fs_538697", pick=0, soft=True, maxlen=1.0, fade=0.2)],
    "forest/horse_fear": [S("fs_479674/479674_2524442-hq.ogg", "fs_479674", pick=i, soft=True, maxlen=2.2, fade=0.4) for i in (0, 1)],
    "forest/roar": [S("fs_85568/85568_1206321-hq.ogg", "fs_85568", soft=True, maxlen=2.4, fade=0.5),
                    S("deep_roar/monster_roar.wav", "trazzz_roar", soft=True, maxlen=4.0, fade=0.8)],
    "forest/growl": [S("snarls/monster-snarls_0.ogg", "dar_snarls", pick=i, soft=True, maxlen=1.8, fade=0.35) for i in (0, 1)]
                    + [S("snarls/monster-snarl-attack.ogg", "dar_snarls", pick=0, soft=True, maxlen=1.6, fade=0.3)],
    "forest/fog_reveal": [S("fs_715784/715784_7943867-hq.ogg", "fs_715784", keep=True, soft=True, maxlen=0.9, fade=0.3),
                          S("fs_403003/403003_84709-hq.ogg", "fs_403003", keep=True, soft=True, seg=(1.5, 3.0), fade=1.0)],
    "forest/howl": [S("fs_398430/398430_3862281-hq.ogg", "fs_398430", keep=True, soft=True, maxlen=6.5, fade=1.2), S("fs_380156/380156_2940947-hq.ogg", "fs_380156", keep=True, soft=True, seg=(2.4, 7.0), fade=2.0)],
    "forest/owl": [S("fs_465697/465697_9159316-hq.ogg", "fs_465697", keep=True, soft=True, maxlen=2.5, fade=0.6)],
}


# ----------------------------------------------------------------------------- creature voices (build 1035)
# Each hunted creature has its own voice, driven by its animation (src/combat_audio.gd creature_clip):
# a layered design per file, as AAA mobile games do it: the recorded animal (or, for Kornelom, wood and
# earth) on top, the same vocal pitched down at the same timing (`pst` semitones with ffmpeg rubberband,
# low-passed by `paf`) for the chest, recorded thuds and booms for the low end (round 2: no synthesised
# sine thumps; SUB stays available but unused), and a transient. Layers meet at a common presence (see
# creature_mix), are placed at `at` seconds with `gain` dB, summed, softly saturated (`drive`), compressed
# and transient-limited for density, then mastered like the other SFX (mono, peak -3 dBFS, true peak
# <= -1 dBTP after Vorbis q4). Freesound user ids of the HQ previews used:
FS_UID = {"122183": "71257", "139952": "2337290", "157285": "2123163", "157804": "1868848", "163280": "2183018",
          "183450": "418644", "183452": "418644", "183453": "418644", "192146": "2969885", "199803": "3491501",
          "210867": "1901640", "222521": "255863", "233148": "4056007", "233149": "4056007", "233151": "4056007",
          "233152": "4056007", "233153": "4056007", "233155": "4056007", "233158": "4056007", "234547": "4238641",
          "338674": "4067257", "365574": "5463915", "385966": "4705955", "407631": "3216899", "408141": "6512973",
          "437111": "2524442", "438343": "2524442", "439280": "954919", "456814": "9159316", "475135": "2927958",
          "479722": "2524442", "479825": "2524442", "481936": "2524442", "483190": "6150892", "486263": "2524442",
          "500646": "339183", "501302": "10865671", "501303": "10865671", "504626": "4437257", "506665": "4921277",
          "512243": "7704891", "515313": "3205651", "521675": "3248005", "547368": "10912485", "547369": "10912485",
          "584891": "13194852", "612995": "1661766", "620080": "13582756", "630594": "8207611", "675728": "2524442",
          "675969": "2524442", "707535": "14747739", "726217": "14889307", "754421": "726853", "757773": "7455632",
          "776204": "14006003", "779805": "15956618", "784768": "10842165", "826543": "71257", "827111": "15895934",
          "827539": "71257", "827541": "71257", "830093": "6775466", "842313": "15895934", "867549": "15895934",
          "869103": "11162537", "877977": "19512113", "879263": "19512113"}


def F(fid, t=0.0, dur=None, **kw):
    """A layer from a freesound HQ preview: segment [t, t + dur) seconds of the source."""
    d = {"src": "fs_%s/%s_%s-hq.ogg" % (fid, fid, FS_UID[fid]), "lic": "fs_" + fid, "t": t, "dur": dur}
    d.update(kw)
    return d


def SUB(f0, f1, dur, at=0.0, gain=0.0):
    """Synthesised sub thump: a sine gliding f0 -> f1 Hz with a fast attack and exponential decay."""
    return {"sub": (f0, f1, dur), "at": at, "gain": gain}


def D(*layers, maxlen=1.0, fade=0.06, drive=1.6, comp=(-16.0, 3.0), limit=4.0):
    return {"layers": list(layers), "maxlen": maxlen, "fade": fade, "drive": drive, "comp": comp, "limit": limit}


# Recorded low layers used across the designs (round 2: no synthesised sine thumps any more):
# RAM = the battering-ram thumps of craigsmith S35-06 (most energy 80-300 Hz, a drum-like body that phone
# speakers still reproduce); BOOM = a designed deep impact (zazz, CC0) for the sub under a roar.
RAM_HITS = (0.67, 2.2, 3.77, 5.34, 6.88, 9.84)


def RAM(k, st=-3, gain=0.0, at=0.0):
    return F("675969", RAM_HITS[k], 0.45, st=st, gain=gain, at=at)


def BOOM(gain=-7.0, at=0.0, dur=1.6):
    return F("754421", 0.0, dur, gain=gain, at=at, norm="peak", af="highpass=f=35")


def DEEP(fid, t, dur, pst=-7, lp=600, gain=-2.0, **kw):
    """The same vocal pst semitones lower at the same timing, low-passed: the chest under the voice."""
    return F(fid, t, dur, pst=pst, paf="lowpass=f=%d" % lp, gain=gain, **kw)


HEAVY = dict(drive=2.5, comp=(-22.0, 4.0), limit=7.0)
VOCAL = dict(drive=1.8, comp=(-20.0, 3.5))

CREATURE = {
    # ================================================================ Тенерис — the twilight dire wolf
    # howl clip (fight opener; its «sound» event at 0.6 s), ≤ 2.5 s
    "creature/tenerys/roar": [
        D(F("338674", 0.0, 2.45), F("547368", 0.14, 0.95, st=-3, gain=-2), DEEP("338674", 0.0, 2.45, pst=-10, lp=450, gain=-1),
          DEEP("547368", 0.14, 0.95, st=-3, pst=-21, lp=150, gain=-4),
          DEEP("547368", 0.14, 0.95, st=-3, pst=-10, lp=450, gain=-3),
          F("439280", 23.32, 1.7, st=-2, gain=-4, af="lowpass=f=1800"), BOOM(0),
          F("199803", 4.4, 2.3, gain=-5, norm="peak", af="highpass=f=35"), F("584891", 3.89, 0.6, gain=-3, norm="peak"),
          maxlen=2.45, fade=0.7, **VOCAL),
        D(F("547369", 0.17, 0.5, st=-3), F("500646", 1.84, 1.8, st=-3, at=0.3, gain=-1, fout=0.6),
          F("338674", 0.6, 1.8, st=-2, at=0.25, gain=-3), DEEP("338674", 0.6, 1.8, st=-2, pst=-10, lp=450, at=0.25, gain=-2),
          DEEP("547369", 0.17, 0.5, st=-3, pst=-10, lp=450, gain=-2),
          DEEP("500646", 1.84, 1.8, st=-3, pst=-24, lp=150, at=0.3, gain=-4),
          F("439280", 33.84, 1.6, st=-3, at=0.1, gain=-4, af="lowpass=f=1500"), BOOM(0),
          F("199803", 4.4, 2.3, gain=-5, norm="peak", af="highpass=f=35"),
          F("584891", 7.28, 0.6, gain=-3, norm="peak"),
          maxlen=2.45, fade=0.8, **VOCAL),
        D(F("547368", 0.14, 0.95, st=-2), F("483190", 0.42, 0.95, st=-5, at=0.7, gain=-2, fout=0.4),
          DEEP("547368", 0.14, 0.95, st=-2, pst=-10, lp=450, gain=-1), DEEP("547368", 0.14, 0.95, st=-2, pst=-21, lp=150, gain=-4),
          DEEP("483190", 0.42, 0.95, st=-5, pst=-10, lp=450, at=0.7, gain=-3),
          F("439280", 11.06, 1.6, st=-2, gain=-3, af="lowpass=f=2000"), BOOM(0),
          F("199803", 4.4, 2.3, gain=-5, norm="peak", af="highpass=f=35"), F("584891", 11.05, 0.6, gain=-3, norm="peak"),
          maxlen=2.3, fade=0.6, **VOCAL),
    ],
    # attack_bite / attack_claw windup (contact 0.33-0.43 s): a short vicious snarl with a chest under it
    "creature/tenerys/attack": [
        D(F("547368", 0.14, 0.62, st=-2), DEEP("547368", 0.14, 0.62, st=-2, pst=-12, lp=350, gain=-2),
          DEEP("547368", 0.14, 0.62, st=-2, pst=-21, lp=150, gain=-6),
          F("122183", 5.40, 0.62, st=-4, gain=-3), DEEP("122183", 5.40, 0.62, st=-4, pst=-5, lp=300, gain=-4),
          F("439280", 15.52, 0.6, st=-3, gain=-5, af="lowpass=f=1600"), F("338674", 0.3, 0.62, gain=-3),
          maxlen=0.62, fade=0.14, **VOCAL),
        D(F("547369", 0.17, 0.6, st=-2), DEEP("547369", 0.17, 0.6, st=-2, pst=-12, lp=350, gain=-2),
          DEEP("547369", 0.17, 0.6, st=-2, pst=-21, lp=150, gain=-6),
          F("122183", 23.97, 0.6, st=-4, gain=-3), DEEP("122183", 23.97, 0.6, st=-4, pst=-5, lp=300, gain=-4),
          F("439280", 26.19, 0.6, st=-3, gain=-5, af="lowpass=f=1500"), F("338674", 1.0, 0.6, gain=-3),
          maxlen=0.6, fade=0.14, **VOCAL),
        D(F("483190", 0.42, 0.62, st=-4), F("547369", 0.17, 0.3, st=-3, gain=-3),
          DEEP("483190", 0.42, 0.62, st=-4, pst=-12, lp=350, gain=-2), DEEP("483190", 0.42, 0.62, st=-4, pst=-20, lp=150, gain=-6),
          F("122183", 9.75, 0.6, st=-4, gain=-3), DEEP("122183", 9.75, 0.6, st=-4, pst=-5, lp=300, gain=-4),
          maxlen=0.62, fade=0.14, **VOCAL),
    ],
    # bite contact: jaw snap + bone crunch + a real heavy thud + the snarl an octave down, all on the contact
    "creature/tenerys/bite": [
        D(F("830093", 2.33, 0.12), F("784768", 0.0, 0.44, at=0.008, gain=-1), RAM(0, st=-3), F("385966", 0.22, 0.4, gain=-2),
          F("584891", 3.89, 0.45, gain=4, norm="peak"), DEEP("547369", 0.17, 0.35, st=-3, pst=-12, lp=350, gain=-3),
          BOOM(-1, dur=0.5),
          maxlen=0.5, fade=0.12, **HEAVY),
        D(F("830093", 9.07, 0.12), F("192146", 0.11, 0.42, at=0.01, gain=-1), RAM(4, st=-3), F("365574", 4.96, 0.3, st=-2, gain=-2),
          F("584891", 7.28, 0.45, gain=4, norm="peak"), DEEP("547368", 0.14, 0.35, st=-3, pst=-12, lp=350, gain=-3),
          BOOM(-1, dur=0.5),
          maxlen=0.5, fade=0.12, **HEAVY),
        D(F("830093", 3.96, 0.12), F("630594", 0.0, 0.35, at=0.006, gain=-1), RAM(1, st=-3),
          F("512243", 4.05, 0.45, st=-2, gain=-2),
          F("584891", 11.05, 0.45, gain=4, norm="peak"), DEEP("547369", 0.17, 0.35, st=-3, pst=-12, lp=350, gain=-3),
          BOOM(-1, dur=0.5),
          maxlen=0.5, fade=0.12, **HEAVY),
    ],
    # whoosh (claw) / takeoff (pounce)
    "creature/tenerys/whoosh": [
        D(F("234547", 0.2, 0.5, st=1), maxlen=0.45, fade=0.12, drive=1.2),
        D(F("877977", 0.35, 0.6, st=2), maxlen=0.4, fade=0.1, drive=1.2),
    ],
    # attack_pounce windup (takeoff 0.5 s, contact 1.07 s): a long building snarl into the leap
    "creature/tenerys/special": [
        D(F("338674", 0.2, 1.0), F("547368", 0.14, 0.9, st=-3, at=0.35), DEEP("338674", 0.2, 1.0, pst=-12, lp=350, gain=-1),
          DEEP("547368", 0.14, 0.9, st=-3, pst=-21, lp=150, at=0.35, gain=-5),
          F("122183", 5.40, 1.0, st=-4, gain=-3), DEEP("122183", 5.40, 1.0, st=-4, pst=-5, lp=300, gain=-4),
          F("439280", 18.78, 1.2, st=-3, gain=-5, af="lowpass=f=1600"),
          maxlen=1.1, fade=0.25, **VOCAL),
        D(F("483190", 0.42, 0.95, st=-4), F("547369", 0.17, 0.6, st=-3, at=0.45),
          DEEP("483190", 0.42, 0.95, st=-4, pst=-12, lp=350, gain=-1),
          DEEP("547369", 0.17, 0.6, st=-3, pst=-21, lp=150, at=0.45, gain=-5),
          F("122183", 19.40, 1.0, st=-4, gain=-3), DEEP("122183", 19.40, 1.0, st=-4, pst=-5, lp=300, gain=-4),
          F("439280", 44.34, 1.1, st=-3, gain=-5, af="lowpass=f=1500"), F("338674", 1.2, 1.1, gain=-2),
          maxlen=1.1, fade=0.25, **VOCAL),
    ],
    # hit: a pained yelp of a big dog with a groan and a growl under it
    "creature/tenerys/hurt": [
        D(F("157285", 45.93, 0.5, st=-5), F("122183", 9.75, 0.45, st=-4, gain=-4),
          F("157285", 45.93, 0.5, st=-11, gain=-8, af="lowpass=f=800"),
          maxlen=0.5, fade=0.15),
        D(F("163280", 0.04, 0.5, st=-4), F("826543", 15.67, 0.45, st=-3, gain=-2),
          DEEP("163280", 0.04, 0.5, st=-4, pst=-12, lp=350, gain=-4),
          F("122183", 9.75, 0.45, st=-4, gain=-4), maxlen=0.5, fade=0.15),
        D(F("827541", 29.18, 0.45, st=-4), F("826543", 22.45, 0.45, st=-3, gain=-2),
          DEEP("827541", 29.18, 0.45, st=-4, pst=-12, lp=350, gain=-4),
          F("439280", 59.36, 0.45, st=-3, gain=-4, af="lowpass=f=1500"), maxlen=0.5, fade=0.15),
    ],
    # death (from the killing blow): a dying cry falling into a whimper over a last growl
    "creature/tenerys/death": [
        D(F("547369", 0.17, 0.35, st=-3), F("157285", 131.98, 0.95, st=-6, at=0.2, gain=-1, af="highpass=f=150"),
          F("439280", 59.36, 1.2, st=-4, gain=-4, af="lowpass=f=1200"), DEEP("338674", 1.0, 1.4, pst=-10, lp=450, at=0.1, gain=-3),
          F("826543", 8.51, 0.6, st=-4, at=0.5, gain=-4), maxlen=1.7, fade=0.6, **VOCAL),
        D(F("547368", 0.14, 0.4, st=-3), F("827539", 0.3, 2.1, st=-6, at=0.25, gain=-2, af="highpass=f=150"),
          F("122183", 45.42, 0.9, st=-4, gain=-4), DEEP("338674", 0.8, 1.6, pst=-10, lp=450, at=0.3, gain=-3),
          maxlen=2.6, fade=0.9, **VOCAL),
    ],
    # ground_contact of the death clip: the body hits the ground
    "creature/tenerys/fall": [
        D(F("504626", 0.1, 0.9, st=-3), RAM(2, st=-4, gain=-1), F("584891", 7.28, 0.5, gain=-1, norm="peak"),
          maxlen=0.9, fade=0.3, **HEAVY),
        D(F("210867", 0.72, 0.9), RAM(5, st=-4, gain=-1), F("365574", 16.25, 0.3, st=-2, gain=-2),
          F("584891", 3.89, 0.5, gain=-1, norm="peak"),
          BOOM(-3, dur=0.9), maxlen=0.9, fade=0.3, **HEAVY),
    ],
    # ================================================================ Камнеклык — the stone-plated boar
    "creature/kamneklyk/roar": [
        D(F("233155", 0.45, 1.75, st=-5), F("842313", 0.0, 1.66, st=-3, gain=-1),
          DEEP("233155", 0.45, 1.75, st=-5, pst=-12, lp=400, gain=-3),
          F("479825", 0.31, 1.8, st=-10, gain=-6, af="lowpass=f=600"), BOOM(-6), maxlen=2.4, fade=0.7, **VOCAL),
        D(F("620080", 0.5, 1.2, st=-4), F("233152", 0.29, 1.5, st=-6, at=0.35, fout=0.5),
          DEEP("233152", 0.29, 1.5, st=-6, pst=-12, lp=400, at=0.35, gain=-3),
          F("479825", 3.1, 2.0, st=-10, gain=-6, af="lowpass=f=600"),
          BOOM(-6), maxlen=2.4, fade=0.7, **VOCAL),
        D(F("612995", 41.92, 1.6, st=-4), F("842313", 0.0, 1.66, st=-4, gain=-1),
          DEEP("612995", 41.92, 1.6, st=-4, pst=-12, lp=400, gain=-3),
          F("233148", 0.11, 0.6, st=-3, gain=-4), BOOM(-6), maxlen=2.4, fade=0.7, **VOCAL),
    ],
    # attack_tusk windup (contact 0.5 s): snort and grunt
    "creature/kamneklyk/attack": [
        D(F("233148", 0.11, 0.6, st=-3), F("842313", 0.05, 0.6, st=-3, gain=-2), maxlen=0.62, fade=0.15),
        D(F("233148", 0.11, 0.5, st=-4), F("233151", 0.06, 0.5, st=-6, at=0.08, gain=-1),
          DEEP("233151", 0.06, 0.5, st=-6, pst=-12, lp=400, at=0.08, gain=-4), maxlen=0.62, fade=0.15),
        D(F("612995", 12.48, 0.6, st=-4), F("842313", 0.9, 0.6, st=-3, gain=-2), F("233158", 0.0, 0.6, st=-3, gain=-3),
          maxlen=0.62, fade=0.15),
    ],
    # tusk contact: gore + stone-plated thud
    "creature/kamneklyk/impact": [
        D(F("512243", 0.34, 0.4, st=-2), F("385966", 0.22, 0.45, st=-2, gain=-1), F("784768", 0.0, 0.44, at=0.005, gain=-1),
          RAM(3, st=-3, gain=-1), maxlen=0.55, fade=0.15, **HEAVY),
        D(F("512243", 2.64, 0.45, st=-2), F("365574", 4.96, 0.35, st=-3, gain=-1), F("192146", 0.11, 0.4, gain=-1),
          RAM(1, st=-3, gain=-1), maxlen=0.55, fade=0.15, **HEAVY),
        D(F("512243", 4.05, 0.45, st=-2), F("779805", 0.0, 0.3, st=-4, gain=-1), F("630594", 0.0, 0.35, gain=-1),
          RAM(5, st=-3, gain=-1), maxlen=0.55, fade=0.15, **HEAVY),
    ],
    "creature/kamneklyk/whoosh": [
        D(F("475135", 0.05, 0.5, st=-1), maxlen=0.45, fade=0.12, drive=1.2),
        D(F("234547", 0.2, 0.55, st=-2), maxlen=0.5, fade=0.12, drive=1.2),
    ],
    # special (tusk sweep / charge): a charging squeal over snorts and pounding hooves
    "creature/kamneklyk/special": [
        D(F("233151", 0.06, 0.9, st=-5), F("233148", 0.11, 0.6, st=-3, gain=-2), F("479722", 2.0, 1.2, st=-3, gain=-5),
          DEEP("233151", 0.06, 0.9, st=-5, pst=-12, lp=400, gain=-3), maxlen=1.2, fade=0.3, **VOCAL),
        D(F("233149", 0.0, 1.0, st=-5), F("867549", 0.0, 0.6, gain=-2), F("479722", 6.0, 1.2, st=-3, gain=-5),
          DEEP("233149", 0.0, 1.0, st=-5, pst=-12, lp=400, gain=-3), maxlen=1.2, fade=0.3, **VOCAL),
    ],
    # attack_charge scrape / brake: hoof paws the ground with a snort
    "creature/kamneklyk/scrape": [
        D(F("233148", 0.11, 0.6, st=-4), F("707535", 0.0, 0.6, st=-2, gain=-3, af="highpass=f=120"), maxlen=0.6, fade=0.15),
        D(F("210867", 0.72, 0.6, st=-2), F("233158", 0.0, 0.6, st=-4, gain=-1), maxlen=0.6, fade=0.15),
    ],
    "creature/kamneklyk/hurt": [
        D(F("233153", 0.0, 0.55, st=-5), F("842313", 0.9, 0.5, st=-3, gain=-4), maxlen=0.55, fade=0.15),
        D(F("233149", 0.0, 0.55, st=-6), F("233148", 0.11, 0.4, st=-4, gain=-4), maxlen=0.55, fade=0.15),
        D(F("612995", 15.91, 0.55, st=-4), F("620080", 3.1, 0.4, st=-4, gain=-4), maxlen=0.55, fade=0.15),
    ],
    "creature/kamneklyk/death": [
        D(F("233155", 0.45, 1.9, st=-6), F("842313", 0.6, 1.0, st=-5, at=0.9, gain=-2),
          DEEP("233155", 0.45, 1.9, st=-6, pst=-12, lp=400, gain=-4),
          F("479825", 6.91, 2.0, st=-10, gain=-7, af="lowpass=f=600"), maxlen=2.6, fade=1.0),
        D(F("233152", 0.29, 2.0, st=-6), F("620080", 3.0, 1.5, st=-5, at=1.0, gain=-2),
          DEEP("233152", 0.29, 2.0, st=-6, pst=-12, lp=400, gain=-4),
          maxlen=2.8, fade=1.0),
    ],
    "creature/kamneklyk/fall": [
        D(F("504626", 0.1, 0.8), F("584891", 3.89, 0.6, gain=-2, norm="peak"), F("512243", 6.47, 0.9, st=-3, at=0.04, gain=-4),
          RAM(2, st=-4, gain=-1), maxlen=1.0, fade=0.35, **HEAVY),
        D(F("210867", 0.72, 0.8), F("584891", 11.05, 0.6, gain=-2, norm="peak"), F("512243", 4.05, 0.6, st=-3, gain=-3),
          RAM(4, st=-4, gain=-1), maxlen=1.0, fade=0.35, **HEAVY),
    ],
    # ================================================================ Лесной Велькор — the antlered forest guardian
    # roar: the stag's roar, the same roar 5-6 semitones lower at the same timing (the chest), a bull's
    # bellow under it and the earth rumbling
    "creature/velkor/roar": [
        D(F("757773", 4.22, 2.2, st=-2), DEEP("757773", 4.22, 2.2, st=-2, pst=-7, lp=700, gain=-3),
          DEEP("757773", 4.22, 2.2, st=-2, pst=-12, lp=350, gain=0),
          F("827111", 0.9, 1.8, st=-4, at=0.15, gain=-5), DEEP("827111", 0.9, 1.8, st=-4, pst=-12, lp=300, at=0.15, gain=-3),
          F("199803", 4.4, 2.3, gain=-9, norm="peak", af="highpass=f=40"), BOOM(-7), maxlen=2.45, fade=0.7, **VOCAL),
        D(F("776204", 9.65, 2.1, st=-2), DEEP("776204", 9.65, 2.1, st=-2, pst=-7, lp=700, gain=-3),
          DEEP("776204", 9.65, 2.1, st=-2, pst=-12, lp=350, gain=0),
          F("827111", 0.9, 1.8, st=-5, at=0.1, gain=-5), DEEP("827111", 0.9, 1.8, st=-5, pst=-12, lp=300, at=0.1, gain=-3),
          F("199803", 4.4, 2.3, gain=-9, norm="peak", af="highpass=f=40"), BOOM(-7), maxlen=2.45, fade=0.7, **VOCAL),
        D(F("776204", 16.69, 2.2, st=-2), DEEP("776204", 16.69, 2.2, st=-2, pst=-7, lp=700, gain=-3),
          DEEP("776204", 16.69, 2.2, st=-2, pst=-12, lp=350, gain=0),
          F("757773", 61.10, 1.6, st=-4, gain=-4), DEEP("757773", 61.10, 1.6, st=-4, pst=-7, lp=700, gain=-3),
          DEEP("757773", 61.10, 1.6, st=-4, pst=-12, lp=350, gain=0),
          F("199803", 4.4, 2.3, gain=-9, norm="peak", af="highpass=f=40"), BOOM(-7), maxlen=2.45, fade=0.7, **VOCAL),
    ],
    # attack_antler_sweep windup (contact 0.73 s): a grunting bellow
    "creature/velkor/attack": [
        D(F("407631", 0.64, 0.56, st=-3), F("867549", 0.0, 0.5, gain=-4),
          DEEP("407631", 0.64, 0.56, st=-3, pst=-12, lp=350, gain=-3),
          maxlen=0.7, fade=0.15),
        D(F("407631", 11.46, 0.55, st=-3), F("437111", 0.0, 0.5, st=-3, gain=-4),
          DEEP("407631", 11.46, 0.55, st=-3, pst=-12, lp=350, gain=-3),
          maxlen=0.7, fade=0.15),
        D(F("407631", 1.47, 0.62, st=-3), F("867549", 0.0, 0.5, st=-2, gain=-4),
          DEEP("407631", 1.47, 0.62, st=-3, pst=-12, lp=350, gain=-3),
          maxlen=0.7, fade=0.15),
    ],
    # antler contact: a hard wooden crack on a heavy thump
    "creature/velkor/impact": [
        D(F("183452", 0.18, 0.15), RAM(0, st=-2), F("779805", 0.0, 0.3, st=-3, gain=-3),
          F("584891", 3.89, 0.5, gain=-5, norm="peak"),
          maxlen=0.55, fade=0.15, **HEAVY),
        D(F("183450", 0.09, 0.2), RAM(1, st=-2), F("521675", 3.13, 0.4, st=-3, gain=-2), F("365574", 4.96, 0.3, st=-3, gain=-3),
          F("584891", 7.28, 0.5, gain=-3, norm="peak"),
          maxlen=0.55, fade=0.15, **HEAVY),
        D(F("481936", 13.52, 0.35), RAM(3, st=-2), F("365574", 3.63, 0.3, st=-3, gain=-3),
          F("584891", 11.05, 0.5, gain=-3, norm="peak"), maxlen=0.55, fade=0.15, **HEAVY),
    ],
    "creature/velkor/whoosh": [
        D(F("234547", 0.2, 0.5, st=-1), maxlen=0.4, fade=0.1, drive=1.2),
        D(F("877977", 0.35, 0.6, st=1), maxlen=0.4, fade=0.1, drive=1.2),
    ],
    # attack_charge windup (launch 0.7 s, contact 1.13 s): the antler-ram bellow over pounding hooves
    "creature/velkor/special": [
        D(F("776204", 16.69, 1.1, st=-2), DEEP("776204", 16.69, 1.1, st=-2, pst=-7, lp=700, gain=-3),
          DEEP("776204", 16.69, 1.1, st=-2, pst=-12, lp=350, gain=0),
          F("479722", 2.0, 1.2, st=-2, at=0.3, gain=-4), F("827111", 1.0, 1.0, st=-5, gain=-6), maxlen=1.25, fade=0.3, **VOCAL),
        D(F("757773", 32.25, 1.1, st=-2), DEEP("757773", 32.25, 1.1, st=-2, pst=-7, lp=700, gain=-3),
          DEEP("757773", 32.25, 1.1, st=-2, pst=-12, lp=350, gain=0),
          F("479722", 6.0, 1.2, st=-2, at=0.3, gain=-4), F("827111", 1.0, 1.0, st=-5, gain=-6), maxlen=1.25, fade=0.3, **VOCAL),
    ],
    "creature/velkor/hurt": [
        D(F("407631", 2.91, 0.5, st=-2), F("867549", 0.0, 0.35, gain=-5),
          DEEP("407631", 2.91, 0.5, st=-2, pst=-12, lp=350, gain=-5),
          maxlen=0.5, fade=0.15),
        D(F("407631", 12.31, 0.55, st=-2), DEEP("407631", 12.31, 0.55, st=-2, pst=-12, lp=350, gain=-4), maxlen=0.5, fade=0.15),
        D(F("407631", 13.21, 0.45, st=-2), F("437111", 0.0, 0.4, st=-3, gain=-5),
          DEEP("407631", 13.21, 0.45, st=-2, pst=-12, lp=350, gain=-5),
          maxlen=0.5, fade=0.15),
    ],
    "creature/velkor/death": [
        D(F("757773", 32.25, 2.4, st=-4), DEEP("757773", 32.25, 2.4, st=-4, pst=-12, lp=350, gain=-1),
          F("827111", 1.0, 1.8, st=-7, at=0.2, gain=-4), maxlen=2.8, fade=1.1, **VOCAL),
        D(F("776204", 24.43, 2.4, st=-4), DEEP("776204", 24.43, 2.4, st=-4, pst=-12, lp=350, gain=-1),
          F("827111", 1.0, 1.8, st=-6, at=0.3, gain=-4), maxlen=2.8, fade=1.1, **VOCAL),
    ],
    "creature/velkor/fall": [
        D(F("504626", 0.1, 0.8, st=-2), RAM(2, st=-4, gain=-1), F("584891", 7.28, 0.6, gain=-3, norm="peak"),
          F("481936", 47.35, 0.4, gain=-6),
          maxlen=1.0, fade=0.35, **HEAVY),
        D(F("210867", 0.72, 0.8), RAM(5, st=-4, gain=-1), F("584891", 8.55, 0.6, gain=-1, norm="peak"), BOOM(-6, dur=1.0),
          maxlen=1.0, fade=0.35, **HEAVY),
    ],
    # ================================================================ Древний Корнелом — the ancient walking oak (wood and earth)
    # roar: a deep wooden groan with a growl in the maw and the earth rumbling under it
    "creature/kornelom/roar": [
        D(F("456814", 0.0, 1.6, st=-7, af="highpass=f=60"), F("479825", 3.1, 2.3, st=-7, gain=-4, af="lowpass=f=1200"),
          DEEP("479825", 3.1, 2.3, st=-7, pst=-5, lp=500, gain=-5), F("506665", 0.03, 0.6, st=-5, gain=-4),
          F("199803", 4.4, 2.3, gain=-8, norm="peak", af="highpass=f=40"), BOOM(-6), maxlen=2.45, fade=0.8, **VOCAL),
        D(F("456814", 0.6, 1.5, st=-6, af="highpass=f=60"), F("479825", 0.31, 1.8, st=-8, gain=-4, af="lowpass=f=1200"),
          DEEP("479825", 0.31, 1.8, st=-8, pst=-5, lp=500, gain=-5), F("726217", 0.0, 1.8, st=-5, gain=-5),
          F("879263", 0.0, 2.3, gain=-9, norm="peak", af="highpass=f=40"), BOOM(-6), maxlen=2.45, fade=0.8, **VOCAL),
    ],
    # windup of the slam / roots: the trunk strains and creaks
    "creature/kornelom/attack": [
        D(F("506665", 0.03, 0.65, st=-5), F("456814", 0.4, 0.8, st=-6, gain=-2, af="highpass=f=60"), maxlen=0.9, fade=0.25),
        D(F("456814", 1.0, 0.7, st=-5, af="highpass=f=60"), F("506665", 0.03, 0.6, st=-7, gain=-3), maxlen=0.9, fade=0.25),
    ],
    # slam contact: a massive wooden blow into the ground
    "creature/kornelom/impact": [
        D(F("481936", 13.52, 0.5, st=-2), RAM(2, st=-5), F("584891", 3.89, 0.7, gain=-2, norm="peak"),
          BOOM(-8, dur=1.0), maxlen=1.0, fade=0.4, **HEAVY),
        D(F("183453", 0.0, 0.4, st=-2), RAM(4, st=-5), F("521675", 3.13, 0.6, st=-3, gain=-1),
          F("584891", 7.28, 0.7, gain=-2, norm="peak"),
          F("512243", 2.64, 0.6, st=-4, gain=-3), maxlen=1.0, fade=0.4, **HEAVY),
        D(F("869103", 6.83, 0.9), RAM(3, st=-5), BOOM(-8, dur=1.0), maxlen=1.0, fade=0.4, **HEAVY),
    ],
    "creature/kornelom/whoosh": [
        D(F("877977", 0.35, 0.7, st=-3), maxlen=0.5, fade=0.15, drive=1.2),
        D(F("234547", 0.2, 0.55, st=-4), maxlen=0.5, fade=0.15, drive=1.2),
    ],
    # roots_tear (0.6 s into the roots attack): roots rip out of the soil
    "creature/kornelom/roots": [
        D(F("501303", 0.68, 0.8, st=-3), F("707535", 0.0, 0.8, st=-2, gain=-3, af="highpass=f=120"),
          F("456814", 0.2, 0.8, st=-6, gain=-5),
          maxlen=0.8, fade=0.25),
        D(F("481936", 21.58, 0.8, st=-3), F("707535", 1.5, 0.8, st=-2, gain=-3, af="highpass=f=120"),
          F("506665", 0.03, 0.6, st=-6, gain=-5),
          maxlen=0.8, fade=0.25),
    ],
    # shockwave / roots erupt: the ground cracks open with a boom and rumble
    "creature/kornelom/special": [
        D(F("222521", 0.05, 1.6, af="highpass=f=70"), F("481936", 9.71, 0.5, st=-2, gain=1), RAM(5, st=-5, gain=-1),
          F("512243", 6.47, 1.2, st=-3, at=0.1, gain=-3), F("879263", 0.0, 1.6, gain=-9, norm="peak", af="highpass=f=50"),
          maxlen=1.6, fade=0.5, **HEAVY),
        D(F("222521", 0.3, 1.6, st=-2, af="highpass=f=70"), F("481936", 28.19, 0.8, st=-3), RAM(0, st=-5, gain=-1),
          F("157804", 0.23, 0.5, st=-3, gain=-1), F("501303", 0.68, 1.0, st=-3, at=0.05, gain=-3),
          F("408141", 0.0, 1.6, gain=-9, norm="peak", af="highpass=f=50"), maxlen=1.6, fade=0.5, **HEAVY),
    ],
    "creature/kornelom/hurt": [
        D(F("183452", 1.21, 0.4, st=-3), F("506665", 0.03, 0.5, st=-6, gain=-3), F("521675", 3.13, 0.4, st=-4, gain=-5),
          maxlen=0.55, fade=0.15),
        D(F("501302", 0.0, 0.45, st=-3), F("456814", 0.3, 0.5, st=-6, gain=-3, af="highpass=f=60"),
          F("521675", 6.07, 0.4, st=-4, gain=-5),
          maxlen=0.55, fade=0.15),
        D(F("481936", 10.61, 0.45, st=-2), F("506665", 0.03, 0.5, st=-7, gain=-3), F("521675", 3.13, 0.4, st=-5, gain=-5),
          maxlen=0.55, fade=0.15),
    ],
    # death (creak 0.13 s, crack 0.73 s, collapse 1.0 s; ground_contact 2.13 s plays «fall»)
    "creature/kornelom/death": [
        D(F("456814", 0.0, 0.9, st=-6, af="highpass=f=60"), F("481936", 13.52, 0.6, at=0.6, gain=1),
          F("515313", 1.5, 1.4, st=-2, at=0.75, gain=-2),
          F("479825", 3.1, 1.6, st=-8, at=0.1, gain=-6, af="lowpass=f=1000"), maxlen=2.1, fade=0.5),
        D(F("726217", 0.0, 0.9, st=-5), F("183452", 1.21, 0.4, st=-2, at=0.6, gain=1),
          F("139952", 0.8, 1.2, st=-2, at=0.8, gain=-2),
          F("456814", 0.0, 1.2, st=-7, gain=-4, af="highpass=f=60"), maxlen=2.1, fade=0.5),
    ],
    # ground_contact: the great trunk crashes down
    "creature/kornelom/fall": [
        D(F("869103", 6.83, 1.4), RAM(4, st=-5), F("584891", 3.89, 0.7, gain=-2, norm="peak"), F("675728", 0.2, 1.4, gain=-6),
          BOOM(-4), maxlen=1.8, fade=0.7, **HEAVY),
        D(F("438343", 0.1, 1.4, st=-3), RAM(1, st=-5), F("486263", 26.45, 1.2, gain=-2, norm="peak"),
          F("481936", 13.52, 0.5, st=-3, gain=-2),
          F("408141", 0.0, 1.6, gain=-7, norm="peak", af="highpass=f=40"), maxlen=1.8, fade=0.7, **HEAVY),
    ],
}


# ----------------------------------------------------------------------------- helpers
def decode(path, stereo=False, af=None):
    cmd = ["ffmpeg", "-v", "error", "-i", path]
    if af:
        cmd += ["-af", af]
    cmd += ["-ac", "2" if stereo else "1", "-ar", str(SR), "-f", "f32le", "-"]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    x = np.frombuffer(raw, dtype=np.float32).copy()
    return x.reshape(-1, 2) if stereo else x


def to_mono(x):
    return x if x.ndim == 1 else x.mean(1)


def envelope(x, win=0.005):
    m = np.abs(to_mono(x))
    n = max(1, int(win * SR))
    k = np.ones(n) / n
    return np.convolve(m, k, mode="same")


def onsets(x, min_gap=0.25, rel_db=-24.0):
    """Start samples of the distinct hits of a multi-take file (loudest first by peak)."""
    env = envelope(x, 0.004)
    peak = env.max() + 1e-12
    thr = peak * 10 ** (rel_db / 20)
    floor = peak * 10 ** ((rel_db - 14) / 20)
    hits = []
    i = 0
    gap = int(min_gap * SR)
    n = len(env)
    while i < n:
        if env[i] > thr:
            start = i
            while start > 0 and env[start - 1] > floor and i - start < int(0.05 * SR):
                start -= 1
            seg_end = min(n, i + gap)
            local_peak = env[i:seg_end].max()
            hits.append((start, float(local_peak)))
            j = seg_end
            while j < n and env[j] > floor:
                j += 1
            i = max(j, seg_end)
        else:
            i += 1
    return hits


def trim(x, rel_db_head=-45.0, rel_db_tail=-60.0, pre=0.002):
    m = np.abs(to_mono(x))
    peak = m.max() + 1e-12
    on = np.where(m > peak * 10 ** (rel_db_head / 20))[0]
    tail = np.where(m > peak * 10 ** (rel_db_tail / 20))[0]
    if len(on) == 0:
        return x
    a = max(0, on[0] - int(pre * SR))
    b = tail[-1] + 1
    return x[a:b]


def fades(x, fin=0.001, fout=0.015):
    x = x.copy()
    n_in = max(1, int(fin * SR))
    n_out = min(len(x) - 1, max(1, int(fout * SR)))
    shape_in = np.linspace(0, 1, n_in, dtype=np.float32)
    shape_out = np.cos(np.linspace(0, np.pi / 2, n_out, dtype=np.float32)) ** 2
    if x.ndim == 2:
        shape_in, shape_out = shape_in[:, None], shape_out[:, None]
    x[:n_in] *= shape_in
    x[-n_out:] *= shape_out
    return x


def pitch(x, semitones):
    if not semitones:
        return x
    ratio = 2 ** (semitones / 12)
    idx = np.arange(0, len(x) - 1, ratio)
    lo = np.floor(idx).astype(int)
    frac = (idx - lo).astype(np.float32)
    if x.ndim == 2:
        frac = frac[:, None]
    return x[lo] * (1 - frac) + x[lo + 1] * frac


def peak_normalize(x, target_db=-3.0):
    pk = np.abs(x).max() + 1e-12
    return x * (10 ** (target_db / 20) / pk)


def lufs(path):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", path, "-af", "ebur128=peak=true", "-f", "null", "-"],
                       capture_output=True, text=True).stderr
    s = r[r.rfind("Summary:"):]
    def g(k):
        m = re.search(k + r":\s+(-?[\d.]+|-inf)", s)
        return float(m.group(1).replace("-inf", "-120")) if m else None
    return {"I": g("I"), "LRA": g("LRA"), "TP": g("Peak")}


def write_ogg(x, out, quality):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    stereo = x.ndim == 2
    raw = np.ascontiguousarray(np.clip(x, -1, 1).astype(np.float32)).tobytes()
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(SR), "-ac", "2" if stereo else "1", "-i", "-",
                    "-c:a", "libvorbis", "-q:a", str(quality), "-map_metadata", "-1", out], input=raw, check=True)


def encode_checked(y, out, quality, ceiling=-1.0):
    """Encode, then re-limit until the decoded true peak is under the ceiling (Vorbis can
    overshoot the PCM peak by a few tenths of a dB)."""
    guard = -1.6
    for _ in range(4):
        write_ogg(y, out, quality)
        m = lufs(out)
        if m["TP"] is None or m["TP"] <= ceiling - 0.05:
            return y, m
        pk_db = 20 * np.log10(np.abs(y).max() + 1e-12)
        guard = min(guard, pk_db) - (m["TP"] - ceiling) - 0.25
        y = true_peak_guard(y, guard)
    return y, m


def loudness_gain(x, target):
    tmp = "/tmp/_dren_lufs.wav"
    raw = np.ascontiguousarray(np.clip(x, -1, 1).astype(np.float32)).tobytes()
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(SR), "-ac", "2" if x.ndim == 2 else "1", "-i", "-", tmp],
                   input=raw, check=True)
    m = lufs(tmp)
    os.remove(tmp)
    return 10 ** ((target - m["I"]) / 20)


def true_peak_guard(x, ceiling_db=-1.6):
    """Gentle soft-knee peak control: samples above the ceiling are compressed with a smooth
    gain envelope (5 ms attack, 80 ms release) rather than clipped."""
    ceiling = 10 ** (ceiling_db / 20)
    level = np.abs(x).max(1) if x.ndim == 2 else np.abs(x)
    if level.max() <= ceiling:
        return x
    need = np.minimum(1.0, ceiling / np.maximum(level, 1e-9))
    rel = np.exp(-1 / (0.08 * SR))
    g = np.empty_like(need)
    cur = 1.0
    # backward pass gives look-ahead (attack), forward pass gives release
    for i in range(len(need) - 1, -1, -1):
        cur = min(need[i], cur * rel + (1 - rel))
        g[i] = cur
    cur = 1.0
    for i in range(len(g)):
        cur = min(g[i], cur * rel + (1 - rel))
        g[i] = cur
    return x * (g[:, None] if x.ndim == 2 else g)


# ----------------------------------------------------------------------------- builders
def build_music(src_root, r, manifest):
    x = decode(os.path.join(src_root, r["src"]), stereo=True)
    if r.get("trim"):
        x = x[int(r["trim"] * SR):]
    a, b, score = loopfind.find_loop(x, r["start"], r["end"], r["len"][0], r["len"][1])
    y = loopfind.render_loop(x, a, b)
    # No silence before the first note (the director may start the file from 0 in a crossfade).
    mono = np.abs(to_mono(y))
    lead = int(np.argmax(mono > mono.max() * 10 ** (-45 / 20)))
    cut = max(0, lead - int(0.002 * SR))
    y, a, b = y[cut:], a - cut, b - cut
    n_in = int((0.25 if r.get("trim") else 0.004) * SR)
    y[:n_in] *= np.linspace(0, 1, n_in, dtype=np.float32)[:, None]
    y = y * loudness_gain(y, -16.0)
    y = true_peak_guard(y, -1.6)
    out = os.path.join(ROOT, r["out"])
    y, m = encode_checked(y, out, 5)
    rep = loopfind.seam_report(y, a)
    manifest[r["out"]] = {"kind": "music", "lic": r["lic"], "loop_offset": round(a / SR, 4), "loop_end": round(b / SR, 4),
                          "duration": round(len(y) / SR, 3), "loop_score": round(score, 3), "seam": {k: round(v, 4) for k, v in rep.items()},
                          "lufs": m["I"], "lra": m["LRA"], "true_peak": m["TP"], "bytes": os.path.getsize(out),
                          "source_trim_s": round(r.get("trim", 0.0) + cut / SR, 4)}
    print("music", r["out"], manifest[r["out"]])


def build_stinger(src_root, r, manifest):
    x = decode(os.path.join(src_root, r["src"]), stereo=True)
    s0, dur = r["seg"]
    y = x[int(s0 * SR):int((s0 + dur) * SR)]
    y = trim(y, -50, -70)
    y = fades(y, fin=0.003, fout=r.get("fade", 0.5))
    y = y * loudness_gain(y, -16.0)
    y = true_peak_guard(y, -1.6)
    out = os.path.join(ROOT, r["out"])
    y, m = encode_checked(y, out, 5)
    manifest[r["out"]] = {"kind": "stinger", "lic": r["lic"], "duration": round(len(y) / SR, 3), "lufs": m["I"], "true_peak": m["TP"],
                          "bytes": os.path.getsize(out), "lead_ms": lead_ms(y)}
    print("stinger", r["out"], manifest[r["out"]])


def build_ambient(src_root, r, manifest):
    x = decode(os.path.join(src_root, r["src"]), stereo=True, af=r.get("af"))
    s0, s1 = r["seg"]
    xf = r.get("xfade", 3.0)
    seg = x[int(s0 * SR):int((s1 + xf) * SR)]
    n = int((s1 - s0) * SR)
    k = len(seg) - n
    out_y = seg[:n].copy()
    t = np.linspace(0, np.pi / 2, k, dtype=np.float32)[:, None]
    out_y[:k] = seg[:k] * np.sin(t) + seg[n:n + k] * np.cos(t)
    out_y = out_y * loudness_gain(out_y, -20.0)
    out_y = true_peak_guard(out_y, -1.6)
    out = os.path.join(ROOT, r["out"])
    out_y, m = encode_checked(out_y, out, 3)
    manifest[r["out"]] = {"kind": "ambient", "lic": r["lic"], "loop_offset": 0.0, "duration": round(len(out_y) / SR, 3),
                          "lufs": m["I"], "true_peak": m["TP"], "bytes": os.path.getsize(out)}
    print("ambient", r["out"], manifest[r["out"]])


def lead_ms(y):
    m = np.abs(to_mono(y))
    on = np.where(m > m.max() * 10 ** (-40 / 20))[0]
    return round(1000.0 * on[0] / SR, 2) if len(on) else 0.0


def cut_at_next_hit(x, min_gap=0.09, rel=0.35):
    """Ends a one-shot before the next take of a multi-take source begins."""
    hits = onsets(x, min_gap=min_gap)
    if len(hits) < 2:
        return x
    first = hits[0][1]
    for start, pk in hits[1:]:
        if start > int(min_gap * SR) and pk > first * rel:
            end = max(int(min_gap * SR), start - int(0.004 * SR))
            return fades(x[:end], fin=0.0, fout=min(0.03, end / SR * 0.2))
    return x


def variant_audio(src_root, v):
    stereo = bool(v.get("stereo"))
    x = decode(os.path.join(src_root, v["src"]), stereo=stereo, af=v.get("af"))
    if "seg" in v:
        x = x[int(v["seg"][0] * SR):int((v["seg"][0] + v["seg"][1]) * SR)]
    head = -40.0 if v.get("soft") else -24.0
    if "pick" in v:
        # pick = rank by loudness (0 = the strongest take of the file)
        hits = sorted(onsets(x), key=lambda h: -h[1])
        start = hits[min(v["pick"], len(hits) - 1)][0]
        x = x[start:]
    x = trim(x, head, -60)
    if not v.get("keep"):
        x = cut_at_next_hit(x)
    if v.get("maxlen"):
        x = x[:int(v["maxlen"] * SR)]
    x = pitch(x, v.get("semitones", 0))
    for layer in v.get("layers", []):
        lx = variant_audio(src_root, dict(layer, stereo=stereo))
        lx = peak_normalize(lx, -3.0 + layer.get("gain", 0.0))
        x = peak_normalize(x, -3.0)
        if len(lx) > len(x):
            lx = lx[:len(x)]
        x = x.copy()
        x[:len(lx)] += lx
    return x


def build_sfx(src_root, stem, variants, manifest):
    for i, v in enumerate(variants):
        x = variant_audio(src_root, v)
        x = trim(x, -40.0 if v.get("soft") else -30.0, -52.0 if v.get("soft") else -46.0)
        x = fades(x, fin=0.0015, fout=v.get("fade", 0.02))
        x = peak_normalize(x, -3.0)
        out = os.path.join(ROOT, "sfx", "%s_%d.ogg" % (stem, i))
        x, m = encode_checked(x, out, 4)
        key = "sfx/%s_%d.ogg" % (stem, i)
        licences = [v["lic"]] + [layer["lic"] for layer in v.get("layers", [])]
        manifest[key] = {"kind": "sfx", "lic": licences[0], "lic_all": sorted(set(licences)), "src": v["src"],
                         "duration": round(len(x) / SR, 3), "lead_ms": lead_ms(x), "true_peak": m["TP"], "lufs": m["I"],
                         "bytes": os.path.getsize(out), "channels": 2 if x.ndim == 2 else 1}
        print("sfx", key, manifest[key]["duration"], manifest[key]["true_peak"])


def synth_sub(f0, f1, dur):
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float64) / SR
    freq = f1 + (f0 - f1) * np.exp(-t / (dur * 0.25))
    phase = 2 * np.pi * np.cumsum(freq) / SR
    env = (1 - np.exp(-t / 0.003)) * np.exp(-t / (dur * 0.33))
    return (np.sin(phase) * env).astype(np.float32)


def creature_layer(src_root, l):
    if "sub" in l:
        return synth_sub(*l["sub"])
    x = decode(os.path.join(src_root, l["src"]), af=l.get("af"))
    a = int(l.get("t", 0.0) * SR)
    x = x[a:a + int(l["dur"] * SR)] if l.get("dur") else x[a:]
    if l.get("trim", True):
        x = trim(x, -36.0, -70.0)
    x = fades(x, fin=l.get("fin", 0.003), fout=min(l.get("fout", 0.04), len(x) / SR * 0.5))
    x = pitch(x, l.get("st", 0))
    if l.get("pst"):
        # A time-aligned body layer: the same event `pst` semitones lower at the same timing (rubberband),
        # then `paf` (usually a low-pass) so it adds 80-300 Hz weight under the original.
        chain = "rubberband=pitch=%.6f:formant=shifted" % 2 ** (l["pst"] / 12.0)
        x = ffilter(x, chain + ("," + l["paf"] if l.get("paf") else ""))[:len(x)]
    elif l.get("paf"):
        x = ffilter(x, l["paf"])[:len(x)]
    return x


def ffilter(x, af):
    """An ffmpeg filter chain over a mono float signal (same rate)."""
    raw = np.ascontiguousarray(x.astype(np.float32)).tobytes()
    out = subprocess.run(["ffmpeg", "-v", "error", "-f", "f32le", "-ar", str(SR), "-ac", "1", "-i", "-", "-af", af,
                          "-ar", str(SR), "-ac", "1", "-f", "f32le", "-"], input=raw, capture_output=True, check=True).stdout
    return np.frombuffer(out, dtype=np.float32).copy()


def compress(x, threshold_db=-16.0, ratio=3.0):
    """Smooth RMS compressor (10 ms detector, 25 ms gain smoothing) relative to the peak; adds density."""
    n = max(1, int(0.01 * SR))
    env = np.sqrt(np.convolve(x.astype(np.float64) ** 2, np.ones(n) / n, mode="same")) + 1e-9
    thr = np.abs(x).max() * 10 ** (threshold_db / 20)
    gain = np.where(env > thr, (env / thr) ** (1.0 / ratio - 1.0), 1.0)
    m = max(1, int(0.025 * SR))
    gain = np.convolve(gain, np.ones(m) / m, mode="same")
    return (x * gain).astype(np.float32)


def presence(x):
    """Level as heard on small speakers: RMS of the loudest 100 ms above ~150 Hz (FFT high-pass)."""
    spec = np.fft.rfft(x.astype(np.float64))
    f = np.fft.rfftfreq(len(x), 1.0 / SR)
    spec *= np.clip((f - 100.0) / 100.0, 0.0, 1.0)
    hp = np.fft.irfft(spec, len(x))
    n = max(1, int(0.1 * SR))
    win = np.convolve(hp ** 2, np.ones(n) / n, mode="valid") if len(hp) > n else np.array([np.mean(hp ** 2)])
    return float(np.sqrt(win.max())) + 1e-9


def creature_mix(src_root, design):
    """Layers meet at a common presence (gain 0 dB = loudest 100 ms at -12 dBFS RMS above 150 Hz, peak
    capped at full scale); a synthesised sub's gain 0 dB is a -6 dBFS peak. Then summed and mastered."""
    parts = []
    for l in design["layers"]:
        x = creature_layer(src_root, l)
        g = 10 ** (l.get("gain", 0.0) / 20)
        peak = np.abs(x).max() + 1e-9
        if "sub" in l or l.get("norm") == "peak":
            scale = 0.5 * g / peak
        else:
            scale = min(0.25 * g / presence(x), g / peak)
        parts.append((int(l.get("at", 0.0) * SR), x * scale))
    n = max(a + len(x) for a, x in parts)
    y = np.zeros(n, np.float32)
    for a, x in parts:
        y[a:a + len(x)] += x
    y = y / (np.abs(y).max() + 1e-9)
    if design.get("drive"):
        k = design["drive"]
        y = (np.tanh(k * y) / np.tanh(k)).astype(np.float32)
    if design.get("comp"):
        y = compress(y, *design["comp"])
    if design.get("limit"):
        # transient peaks (a jaw snap, a crack) give up `limit` dB so the body can come up to the same peak
        y = true_peak_guard(y / (np.abs(y).max() + 1e-9), -design["limit"])
    y = trim(y, -40.0, -56.0)
    y = y[:int(design["maxlen"] * SR)]
    return fades(y, fin=0.0015, fout=design.get("fade", 0.05))


def build_creature(src_root, stem, designs, manifest):
    folder = os.path.join(ROOT, "sfx", os.path.dirname(stem))
    for old in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if old.startswith(os.path.basename(stem) + "_") and old[len(os.path.basename(stem)) + 1:-4].isdigit():
            os.remove(os.path.join(folder, old))
            manifest.pop("sfx/%s/%s" % (os.path.dirname(stem), old), None)
    for i, design in enumerate(designs):
        y = peak_normalize(creature_mix(src_root, design), -3.0)
        out = os.path.join(ROOT, "sfx", "%s_%d.ogg" % (stem, i))
        y, m = encode_checked(y, out, 4)
        key = "sfx/%s_%d.ogg" % (stem, i)
        licences = [l["lic"] for l in design["layers"] if "lic" in l]
        manifest[key] = {"kind": "sfx", "recipe": "creature", "lic": licences[0], "lic_all": sorted(set(licences)),
                         "src": design["layers"][0]["src"], "duration": round(len(y) / SR, 3), "lead_ms": lead_ms(y),
                         "true_peak": m["TP"], "lufs": m["I"], "bytes": os.path.getsize(out), "channels": 1}
        print("creature", key, manifest[key]["duration"], manifest[key]["true_peak"])


def main():
    src_root = sys.argv[1]
    only = sys.argv[sys.argv.index("--only") + 1] if "--only" in sys.argv else ""
    mpath = os.path.join(ROOT, "audio_manifest.json")
    manifest = json.load(open(mpath)) if os.path.exists(mpath) else {}
    for r in MUSIC:
        if r["out"].startswith(only) or (only and only in r["out"]):
            build_music(src_root, r, manifest)
    for r in STINGERS:
        if r["out"].startswith(only) or (only and only in r["out"]):
            build_stinger(src_root, r, manifest)
    for r in AMBIENT:
        if r["out"].startswith(only) or (only and only in r["out"]):
            build_ambient(src_root, r, manifest)
    for stem, variants in SFX.items():
        if ("sfx/" + stem).startswith(only) or (only and only in stem):
            build_sfx(src_root, stem, variants, manifest)
    for stem, designs in CREATURE.items():
        if ("sfx/" + stem).startswith(only) or (only and only in stem):
            build_creature(src_root, stem, designs, manifest)
    json.dump(dict(sorted(manifest.items())), open(mpath, "w"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
