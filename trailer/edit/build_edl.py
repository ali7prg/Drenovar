#!/usr/bin/env python3
"""The cut of the DRENOVAR trailer, block by block against the reference (REFERENCE-BREAKDOWN.md).

Each row: timeline start (s), timeline end (s), take, in-point inside the take (s), options.
Timeline times sit on the score's grid (129 BPM, music/cues.json); the assembler snaps them to 30 fps.
Writes edl.json for assemble.py.
"""
import json
import os
import sys

FPS = 30
HERE = os.path.dirname(os.path.abspath(__file__))

# (start, end, take, in_s, opts)
CUT = [
    # A1 cold open — five blows, attacker and target in one frame (punch-ins on 1920x1080 takes: crop [x, y, w])
    (0.000, 0.465, "h_boss_b", 10.55, {"crop": [520, 150, 1100]}),           # the Forebear lunges at the banners
    (0.465, 0.930, "c_fight_tenerys_city", 11.10, {"crop": [420, 220, 1200]}),# Tenerys strikes into the ring of spears
    (0.930, 1.395, "f_boss_a", 4.15, {"crop": [600, 220, 1100]}),            # the lane charge
    (1.395, 2.093, "c_fight_velkor", 0.00, {"crop": [540, 30, 960]}),        # knights and spears on Velkor
    (2.093, 2.558, "f_boss_a", 5.70, {"crop": [600, 220, 1100]}),            # the squad's hits flash on the beast
    # A2 pause
    (2.558, 3.488, None, 0, {"black": True}),
    # A3 the DRENOVAR sign over the settlement
    (3.488, 6.512, "a3_settlement_2", 0.60, {"fade_in": 0.35}),
    # B1 the decision (jump cuts through the real windows)
    (6.512, 7.140, "b1_order_velkor", 0.20, {}),       # the map: the pointer finds the Velkor
    (7.140, 8.070, "b1_order_velkor", 1.00, {}),       # its hunt window
    (8.070, 8.940, "b1_order_velkor", 2.55, {}),       # the squad window: «All available» fills it
    (8.940, 9.767, "b1_order_velkor", 3.62, {}),       # 160/200, «Send the squad» — the cut lands on the press
    # B2 the squad sets out
    (9.767, 12.093, "b2_city_march", 0.20, {}),
    # T1 title over the dimmed march
    (12.093, 13.953, "b2_city_march", 2.55, {"dim": 1.0, "blur": 1.5}),
    # C the battle: wide clash, one beast's attack, the troops' answer, bows
    (13.953, 15.116, "c_fight_tenerys_city", 0.60, {}),                       # wide: the squad lands and rings the beast
    (15.116, 16.744, "c_fight_velkor", 0.75, {"crop": [540, 30, 960]}),      # Velkor's antlers against the spears
    (16.744, 19.070, "c_fight_tenerys_city", 2.40, {}),                       # spears answer
    # T2 title over the guardian's fall (the reference's second card sits inside the battle block too)
    (19.070, 20.930, "e_guardian_tenerys", 4.40, {"dim": 1.0, "blur": 1.2}),
    (20.930, 22.791, "c_fight_velkor_drift", 0.20, {"crop": [0, 0, 1280]}),   # knights ride in on Velkor
    (22.791, 25.814, "c_fight_tenerys_city", 5.40, {"crop": [300, 160, 1440]}),  # bows answer: volley and hits
    (25.814, 28.256, "c_fight_tenerys_city", 8.50, {}),
    (28.256, 30.349, "c_fight_velkor", 2.40, {"crop": [520, 0, 1000]}),
    (30.349, 32.093, "f_boss_a", 1.00, {}),
    # T3 title
    (32.093, 33.953, "d_parade", 0.30, {"dim": 1.0, "blur": 1.5}),
    # D the army and the player's hand on it
    (33.953, 35.814, "d_parade", 2.10, {}),
    (35.814, 37.442, "d_army_window", 0.20, {}),
    (37.442, 38.442, "d_recruit_swordsman", 0.60, {}),
    (38.442, 39.302, "d_recruit_spearman", 1.70, {}),
    (39.302, 40.698, "b2_city_march", 1.60, {"crop": [200, 180, 1300]}),
    (40.698, 42.209, "c_fight_tenerys_city", 6.60, {}),
    (42.209, 44.302, "b1_order_velkor", 2.30, {}),                            # the composition: «All available»
    (44.302, 46.163, "c_fight_velkor_drift", 2.30, {"crop": [0, 0, 1280]}),   # … and the squad meeting the beast
    (46.163, 49.302, "t3_forest_reveal", 0.00, {}),                           # home: the settlement, then the glide out
    (49.302, 54.023, "t3_forest_reveal", 3.60, {}),
    # T4 title over the forest
    (54.023, 55.930, "t3_forest_reveal", 7.05, {"dim": 1.0, "blur": 1.2}),
    # E escalation: forest skirmish → the Forebear
    (55.930, 58.605, "e_guardian_tenerys", 1.50, {"crop": [300, 100, 1440]}),
    (58.605, 61.465, "f_boss_a", 0.05, {}),
    # T5 title over the beast's roar (its roar stays loud)
    (61.465, 63.791, "f_boss_a", 6.10, {"crop": [480, 160, 1200], "dim": 0.8, "blur": 0.8, "sfx_db": -3.0}),
    # F the biggest fight — alternate scale and direction
    (63.791, 64.721, "f_boss_a", 1.20, {}),
    (64.721, 65.651, "h_boss_b", 3.40, {"crop": [500, 100, 1100]}),
    (65.651, 66.581, "f_boss_a", 8.10, {"crop": [560, 180, 1100]}),
    (66.581, 67.512, "h_boss_b", 0.20, {"crop": [600, 100, 1200]}),
    (67.512, 68.558, "f_boss_a", 9.20, {}),
    (68.558, 70.767, "h_boss_b", 5.00, {}),
    # T6 last title
    (70.767, 73.372, "f_boss_a", 10.30, {"dim": 1.0, "blur": 1.5}),
    # G pre-climax rush
    (73.372, 74.070, "h_boss_c", 0.00, {"crop": [400, 120, 1200]}),
    (74.070, 75.349, "c_fight_tenerys_city", 9.60, {"crop": [420, 200, 1200]}),
    (75.349, 76.093, "h_boss_b", 8.40, {}),
    (76.093, 77.023, "e_guardian_tenerys", 0.30, {"crop": [300, 100, 1440]}),
    (77.023, 77.605, "f_boss_a", 12.20, {"crop": [500, 120, 1200]}),
    (77.605, 78.535, "h_boss_b", 7.20, {"crop": [520, 150, 1100]}),
    (78.535, 78.953, "h_boss_b", 9.40, {"crop": [520, 150, 1100]}),
    (78.953, 79.419, None, 0, {"black": True}),
    # H the climax — one held take: the blow, the squad's answer, the lunge, the fall
    (79.419, 83.686, "h_boss_c", 1.80, {"crop": [240, 90, 1560]}),
    # I end card (over black)
    (83.686, 86.660, None, 0, {"black": True}),
]

# six cards like the reference: 12.05 / 19.18 / 31.94 / 54.03 / 61.49 / 70.80
OVERLAYS = [
    {"name": "logo", "t": 3.700, "dur": 2.70},
    {"name": "t1", "t": 12.093, "dur": 1.86},
    {"name": "t2", "t": 19.070, "dur": 1.86},
    {"name": "t3", "t": 32.093, "dur": 1.86},
    {"name": "t4", "t": 54.023, "dur": 1.907},
    {"name": "t5", "t": 61.465, "dur": 2.326},
    {"name": "t6", "t": 70.767, "dur": 2.605},
    {"name": "endcard", "t": 83.686, "dur": 2.974},
]

# finishing grade on every game clip (before title dimming): a touch of contrast and colour, warm highlights,
# light sharpening against the 0.77 render scale, a soft vignette
GRADE = ("eq=contrast=1.05:saturation=1.10:brightness=0.005,colorbalance=rh=0.025:bh=-0.025:bs=0.015,"
         "unsharp=5:5:0.4:5:5:0.0,vignette=angle=PI/7")


def main():
    clips = []
    for start, end, take, in_s, opts in CUT:
        c = {"t": start, "dur": round(end - start, 4)}
        if take is None:
            c["black"] = True
        else:
            c["take"] = take
            c["in"] = int(round(in_s * FPS))
        c.update(opts)
        # game sound: quieter under the titles (the hit and the title read alone) and in the calm army section
        if c.get("dim") and "sfx_db" not in c:
            c["sfx_db"] = -8.0
        elif 42.2 <= start < 54.0 and "sfx_db" not in c:
            c["sfx_db"] = -6.0
        clips.append(c)
    # sanity: contiguous timeline
    for a, b in zip(CUT, CUT[1:]):
        assert abs(a[1] - b[0]) < 1e-6, (a, b)
    edl = {"fps": FPS, "length": 86.66, "clips": clips, "overlays": OVERLAYS, "grade": GRADE,
           "levels": {"music_db": -2.0, "sfx_db": 4.0, "vo_db": 1.0, "duck_db": 8.0,
                      "fx_db": 3.0, "fx_duck_db": 7.0}}
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "edl.json")
    json.dump(edl, open(out, "w"), indent=1)
    print("clips", len(clips), "->", out)


if __name__ == "__main__":
    main()
