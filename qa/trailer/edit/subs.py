"""Burned-in English subtitles: one short line at a time, the game's own typeface, on a soft dark
plate just above the HUD's button row, sized to read in a landscape video on a phone."""
from PIL import Image, ImageDraw, ImageFont, ImageFilter

FONT = "/home/user/Drenovar/godot/project/assets/ui/fonts/Philosopher-Bold.ttf"


class Subtitles:
    def __init__(self, cues, w, h, size=46, y=846):
        self.cues = cues          # [{"start": s, "end": s, "text": "...", "y": optional}]
        self.w, self.h = w, h
        self.font = ImageFont.truetype(FONT, size)
        self.size = size
        self.y = y
        self.cache = {}

    def layer(self, cue):
        key = (cue["text"], cue.get("y", self.y))
        if key not in self.cache:
            layer = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
            draw = ImageDraw.Draw(layer)
            lines = cue["text"].split("\n")
            line_h = self.size + 12
            top = cue.get("y", self.y) - (len(lines) * line_h) // 2
            widths = [draw.textbbox((0, 0), line, font=self.font)[2] for line in lines]
            plate_w = max(widths) + 72
            plate = Image.new("RGBA", (self.w, self.h), (0, 0, 0, 0))
            ImageDraw.Draw(plate).rounded_rectangle(((self.w - plate_w) // 2, top - 12, (self.w + plate_w) // 2, top + len(lines) * line_h + 8), radius=18, fill=(8, 10, 12, 150))
            layer = plate.filter(ImageFilter.GaussianBlur(3))
            draw = ImageDraw.Draw(layer)
            for i, line in enumerate(lines):
                x = (self.w - widths[i]) // 2
                draw.text((x, top + i * line_h), line, font=self.font, fill=(255, 250, 238, 255), stroke_width=3, stroke_fill=(8, 9, 10, 255))
            self.cache = {key: layer}
        return self.cache[key]

    def draw(self, image, seconds):
        for cue in self.cues:
            if cue["start"] <= seconds < cue["end"]:
                fade = min(1.0, (seconds - cue["start"]) / 0.10, (cue["end"] - seconds) / 0.10)
                layer = self.layer(cue)
                if fade < 1.0:
                    layer = layer.copy()
                    layer.putalpha(layer.split()[3].point(lambda v: int(v * max(0.0, fade))))
                return Image.alpha_composite(image.convert("RGBA"), layer).convert("RGB")
        return image
