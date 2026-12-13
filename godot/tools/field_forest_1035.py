#!/usr/bin/env python3
"""Build 1035 field march, round 4 (R4.2): the solid things of the known land round the town as the forest
layer draws them, for the field rules on both sides (client src/field_march/field_rules.gd and field_solids.gd,
server drenovar-server v6/solids.mjs read the same file).

  remap  resource tree id -> [x, z]  where the forest layer draws it (owner plan resourceRemap / innerRemap);
         a tree not listed stands at its own spot (data.woods p / server TREE_POOL x, z)
  trees  [x, z, r]  the plan's own trees (groves): trunk radius r (the hero oak: its kit trunk at hero scale)
  rocks  [x, z, r]  large understory and trail stones (moss rocks, quarry rocks: half their longest footprint
         at their scale)
  trunks [x, z, r, cx, cz]  fallen trunks as a row of discs as wide as the log; cx, cz the log's own spot (round 5:
         the meadow band round the town clears a log whole, by its spot, like the forest layer)
  marks  [x, z, r]  adventure landmarks and sites the army keeps off (camps, ruins, the arena, the mare)

usage: python3 godot/tools/field_forest_1035.py [server_copy.json]
"""
import json, math, os, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'project')
PLAN = os.path.join(ROOT, 'data/trees/owner_forest_plan.json')
LAYOUT = os.path.join(ROOT, 'data/forest_rescue/world/forest_layout_v2.json')
ATLAS = os.path.join(ROOT, 'data/forest_rescue/world/world-atlas.json')
KIT = os.path.join(ROOT, 'assets/forest_rescue/forest/')
OUT = os.path.join(ROOT, 'data/field_march/field_forest.json')
TRUNK_R = 0.4
HERO_TRUNK = 2.6          # forest_layout_rules.gd TRUNK_RADIUS[HOLLOW_OAK]
UNDERSTORY = ["fern", "reed", "bramble", "rock", "trunk", "branches", "quarry_rock", "grass", "mushrooms"]
KIT_OF = {"rock": ("lf_env_moss_rock", ["v1"]), "quarry_rock": ("lf_env_moss_rock", ["v2", "v3"]),
          "trunk": ("lf_env_fallen_trunk", ["v1", "v2"])}
# metres an army keeps off each landmark (no data on their footprints: their art/01 clearings)
MARK_R = {"lf_horse_origin": 4.0, "lf_boss_arena": 15.0, "lf_glade_el": 7.0, "lf_mark_hollow_oak_giant": 7.0,
          "lf_mark_ruined_arch": 6.0, "lf_mark_standing_stones": 8.0, "lf_mark_quarry_mine": 10.0,
          "lf_mark_dead_tree": 6.0, "lf_mark_hunter_shelter": 6.0, "lf_mark_waterfall_pond": 8.0}
SITE_R = 9.0
GLADE_SOLID_KEEP = 2.5    # forest_world.gd
GLADE_RADIUS = 7.0        # forest_atlas.gd (a site without its own clearingRadius)
r2 = lambda v: round(float(v), 2)


def kit_size(asset, variant):
    meta = json.load(open(os.path.join(KIT, asset + '.meta.json')))
    v = meta['variants'][variant]
    return v.get('footprintM', meta['footprintM'])


def main():
    plan = json.load(open(PLAN))
    layout = json.load(open(LAYOUT))
    atlas = json.load(open(ATLAS))
    remap = {}
    for section in ('innerRemap', 'resourceRemap'):
        for tid, e in plan.get(section, {}).items():
            remap[tid] = [r2(e[0]), r2(e[1])]
    trees = []
    for t in plan['trees']:
        species = int(t[2])
        r = HERO_TRUNK * float(t[5]) if species == 4 else TRUNK_R
        trees.append([r2(t[0]), r2(t[1]), r2(r)])
    rocks = []
    trunks = []
    # round 5: as the forest layer draws them (forest_world.gd build_city_forest): the understory and the inner
    # understory (the trail dressing is not drawn), a large piece not where its footprint reaches into a site's
    # clearing plus GLADE_SOLID_KEEP (_on_glade)
    glades = [(float(s['center']['x']), float(s['center']['z']), float(s.get('clearingRadius', GLADE_RADIUS))) for s in atlas['sites']]
    for entry in layout['understory'] + layout.get('innerUnderstory', []):
        kind = UNDERSTORY[int(entry[2])]
        if kind not in KIT_OF:
            continue
        asset, names = KIT_OF[kind]
        variant = names[(max(int(entry[3]), 1) - 1) % len(names)]
        length, width = kit_size(asset, variant)
        scale = float(entry[5])
        x, z, yaw = float(entry[0]), float(entry[1]), math.radians(float(entry[4]))
        reach = max(length, width) * 0.5 * scale
        if any(math.hypot(x - gx, z - gz) < gr + GLADE_SOLID_KEEP + reach for gx, gz, gr in glades):
            continue
        if kind == "trunk":
            half_w = width * scale * 0.5
            n = max(1, math.ceil(length / width))
            ax = (math.cos(yaw), -math.sin(yaw))
            for k in range(n):
                off = (-length * 0.5 + width * 0.5 + k * (length - width) / max(1, n - 1)) * scale if n > 1 else 0.0
                trunks.append([r2(x + ax[0] * off), r2(z + ax[1] * off), r2(half_w), r2(x), r2(z)])
        else:
            rocks.append([r2(x), r2(z), r2(max(length, width) * 0.5 * scale)])
    marks = []
    for l in atlas['landmarks']:
        if l['id'] in MARK_R:
            marks.append([r2(l['center']['x']), r2(l['center']['z']), MARK_R[l['id']]])
    for s in atlas['sites']:
        marks.append([r2(s['center']['x']), r2(s['center']['z']), SITE_R])
    out = {"version": 1, "plan": plan.get('planId', ''), "layout": layout.get('layoutId', ''), "atlas": atlas.get('id', ''),
           "trunk": TRUNK_R, "remap": remap, "trees": trees, "rocks": rocks, "trunks": trunks, "marks": marks}
    text = json.dumps(out, separators=(',', ':'), sort_keys=True)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    for path in [OUT] + sys.argv[1:]:
        with open(path, 'w') as f:
            f.write(text + '\n')
        print('wrote', path, len(text), 'bytes;', len(remap), 'remapped,', len(trees), 'trees,', len(rocks), 'rock discs,', len(trunks), 'trunk discs,', len(marks), 'marks')


if __name__ == '__main__':
    main()
