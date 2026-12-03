#!/usr/bin/env python3
"""EN.srt from the edit list's subtitle cues.   srt.py <edl.json> <out.srt>"""
import json, sys
cues = json.load(open(sys.argv[1]))["subtitles"]
stamp = lambda s: "%02d:%02d:%02d,%03d" % (s // 3600, s % 3600 // 60, s % 60, round(s * 1000) % 1000)
with open(sys.argv[2], "w", encoding="utf8") as out:
    for i, cue in enumerate(cues, 1):
        out.write("%d\n%s --> %s\n%s\n\n" % (i, stamp(cue["start"]), stamp(cue["end"]), cue["text"]))
print(len(cues), "cues")
