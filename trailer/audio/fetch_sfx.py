#!/usr/bin/env python3
"""Fetch CC0 sound effects from Freesound (search restricted to Creative Commons 0) for the trailer's battle layer.

Writes <out_dir>/<category>/<id>.mp3 (Freesound's high-quality preview) and <out_dir>/manifest.json with id, title,
author, page URL and licence for every file. Only CC0 sounds are taken, so no attribution is required; the manifest is
kept for the record.
    python3 fetch_sfx.py <out_dir>
"""
import html
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse

QUERIES = {
    "clash": ["sword clash", "sword hit metal", "swords fight"],
    "shield": ["shield hit", "shield block"],
    "swing": ["sword swing", "whoosh swing heavy"],
    "bow": ["bow release arrow", "bow shot"],
    "arrow_fly": ["arrow whoosh", "arrow flyby"],
    "arrow_hit": ["arrow impact", "arrow hit"],
    "flesh": ["punch hit body", "flesh hit"],
    "grunt": ["male grunt attack", "fighting grunts male", "warrior yell"],
    "crowd": ["battle cry crowd", "army charge yell", "crowd battle"],
    "hooves": ["horse gallop", "horses galloping"],
    "horse": ["horse neigh"],
    "horn": ["war horn", "battle horn"],
    "roar": ["monster roar", "dinosaur roar", "beast roar", "bear roar"],
    "growl": ["monster growl", "wolf snarl", "creature growl"],
    "bellow": ["elk bellow", "stag roar"],
    "creature_pain": ["monster death", "creature pain scream"],
    "stomp": ["giant footstep", "heavy stomp impact"],
    "debris": ["rock debris impact", "ground impact dirt"],
}
PER_QUERY = 5


def get(url):
    return subprocess.run(["curl", "-s", "-m", "30", "-A", "Mozilla/5.0", url], capture_output=True, text=True).stdout


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    manifest_path = os.path.join(out, "manifest.json")
    manifest = json.load(open(manifest_path)) if os.path.exists(manifest_path) else {}
    for cat, queries in QUERIES.items():
        os.makedirs(os.path.join(out, cat), exist_ok=True)
        for q in queries:
            url = ("https://freesound.org/search/?q=" + urllib.parse.quote_plus(q) +
                   "&f=" + urllib.parse.quote('license:"Creative Commons 0" duration:[0.2 TO 8]') +
                   "&s=" + urllib.parse.quote("Downloads (most first)"))
            page = get(url)
            blocks = page.split('data-sound-id="')[1:]
            n = 0
            for b in blocks:
                sid = b.split('"', 1)[0]
                mp3 = re.search(r'data-mp3="([^"]+)"', b)
                title = re.search(r'/sounds/%s/" title="([^"]*)"' % sid, b)
                user = re.search(r'/people/([^/]+)/sounds/%s/' % sid, b)
                if not mp3 or sid in manifest:
                    continue
                hq = mp3.group(1).replace("-lq.mp3", "-hq.mp3")
                dst = os.path.join(out, cat, sid + ".mp3")
                subprocess.run(["curl", "-s", "-m", "60", "-A", "Mozilla/5.0", "-o", dst, hq])
                if not os.path.exists(dst) or os.path.getsize(dst) < 2000:
                    continue
                manifest[sid] = {"category": cat, "query": q, "title": html.unescape(title.group(1)) if title else "",
                                 "author": user.group(1) if user else "", "licence": "CC0 1.0",
                                 "page": "https://freesound.org/people/%s/sounds/%s/" % (user.group(1) if user else "-", sid),
                                 "file": os.path.relpath(dst, out)}
                n += 1
                if n >= PER_QUERY:
                    break
            print(cat, "|", q, "->", n, flush=True)
            time.sleep(1.0)
    json.dump(manifest, open(manifest_path, "w"), indent=1, ensure_ascii=False)
    print("total", len(manifest))


if __name__ == "__main__":
    main()
