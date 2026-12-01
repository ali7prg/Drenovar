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
    # A1 cold open — five blows, attacker and target in one frame
    (0.000, 0.465, "c_fight_velkor", 6.20, {}),
    (0.465, 0.930, "h_boss_b", 2.10, {}),
    (0.930, 1.395, "c_fight_velkor", 9.10, {}),
    (1.395, 2.093, "c_fight_tenerys_city", 5.40, {}),
    (2.093, 2.558, "f_boss_a", 7.20, {}),
    # A2 pause
    (2.558, 3.488, None, 0, {"black": True}),
    # A3 the DRENOVAR sign over the settlement
    (3.488, 6.512, "a3_settlement", 0.20, {"fade_in": 0.35}),
    # B1 the decision (jump cuts through the real windows)
    (6.512, 7.140, "b1_order_velkor", 0.10, {}),
    (7.140, 8.070, "b1_order_velkor", 1.05, {}),
    (8.070, 9.000, "b1_order_velkor", 3.35, {}),
    (9.000, 9.767, "b1_order_velkor", 4.00, {}),
    # B2 the squad sets out
    (9.767, 12.093, "b2_city_march", 0.60, {}),
    # T1 title over the dimmed approach
    (12.093, 13.953, "c_fight_velkor", 0.20, {"dim": 1.0, "blur": 1.5}),
    # C the battle
    (13.953, 15.116, "c_fight_velkor", 2.10, {}),
    (15.116, 16.744, "c_fight_velkor", 4.60, {}),
    (16.744, 19.070, "c_fight_tenerys_city", 1.20, {}),
    (19.070, 20.930, "c_fight_velkor", 10.10, {}),
    (20.930, 22.791, "c_fight_tenerys_city", 3.30, {}),
    (22.791, 25.814, "c_fight_tenerys_city", 6.00, {}),
    (25.814, 28.256, "e_guardian_tenerys", 1.00, {}),
    (28.256, 30.349, "c_fight_velkor", 7.30, {}),
    (30.349, 32.093, "f_boss_a", 1.00, {}),
    # T3 title
    (32.093, 33.953, "d_parade", 0.40, {"dim": 1.0, "blur": 1.5}),
    # D the army and the player's hand on it
    (33.953, 35.814, "d_parade", 2.20, {}),
    (35.814, 37.442, "d_recruit_spearman", 0.40, {}),
    (37.442, 39.302, "d_recruit_swordsman", 0.50, {}),
    (39.302, 40.698, "b2_city_march", 2.90, {}),
    (40.698, 42.209, "d_army_window", 0.50, {}),
    (42.209, 44.302, "b1_order_velkor", 3.20, {}),
    (44.302, 46.163, "c_fight_velkor", 0.60, {}),
    (46.163, 49.302, "c_fight_tenerys_city", 8.20, {}),
    (49.302, 54.023, "t3_forest_reveal", 0.30, {}),
    # T4 title over the forest
    (54.023, 55.930, "t3_forest_reveal", 5.00, {"dim": 1.0, "blur": 1.2}),
    # E escalation
    (55.930, 58.605, "e_guardian_tenerys", 2.40, {}),
    (58.605, 61.465, "f_boss_a", 0.10, {}),
    # T5 slot: the boss's roar, no title
    (61.465, 63.791, "f_boss_a", 3.20, {}),
    # F the biggest fight
    (63.791, 64.721, "f_boss_a", 5.60, {}),
    (64.721, 65.651, "f_boss_a", 9.00, {}),
    (65.651, 66.581, "h_boss_b", 0.60, {}),
    (66.581, 67.512, "f_boss_a", 11.20, {}),
    (67.512, 68.558, "c_fight_velkor", 8.00, {}),
    (68.558, 70.767, "h_boss_b", 3.40, {}),
    # T6 last title
    (70.767, 73.372, "h_boss_b", 5.20, {"dim": 1.0, "blur": 1.5}),
    # G pre-climax rush
    (73.372, 74.070, "f_boss_a", 12.00, {}),
    (74.070, 75.349, "c_fight_tenerys_city", 9.40, {}),
    (75.349, 76.093, "h_boss_b", 6.40, {}),
    (76.093, 77.023, "c_fight_velkor", 5.40, {}),
    (77.023, 77.605, "e_guardian_tenerys", 4.20, {}),
    (77.605, 78.535, "h_boss_b", 7.20, {}),
    (78.535, 78.953, "f_boss_a", 12.60, {}),
    (78.953, 79.419, None, 0, {"black": True}),
    # H the climax — one held take
    (79.419, 83.686, "h_boss_b", 9.80, {}),
    # I end card (black under the card)
    (83.686, 86.660, None, 0, {"black": True}),
]

OVERLAYS = [
    {"name": "logo", "t": 3.700, "dur": 2.70},
    {"name": "t1", "t": 12.093, "dur": 1.86},
    {"name": "t2", "t": 32.093, "dur": 1.86},
    {"name": "t3", "t": 54.023, "dur": 1.907},
    {"name": "t4", "t": 70.767, "dur": 2.605},
    {"name": "endcard", "t": 83.686, "dur": 2.974},
]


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
        clips.append(c)
    # sanity: contiguous timeline
    for a, b in zip(CUT, CUT[1:]):
        assert abs(a[1] - b[0]) < 1e-6, (a, b)
    edl = {"fps": FPS, "length": 86.66, "clips": clips, "overlays": OVERLAYS,
           "levels": {"music_db": 0.0, "sfx_db": -7.0, "vo_db": 1.0, "duck_db": 7.0}}
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "edl.json")
    json.dump(edl, open(out, "w"), indent=1)
    print("clips", len(clips), "->", out)


if __name__ == "__main__":
    main()
