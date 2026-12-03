"""The end card: the game's own illustration (assets/intro/keep-wide.png), cropped to 16:9 at its
full height with a slow drift from the keep toward the riders, the emblem
(assets/icons/drenovar_emblem.png) coming up softly in the open sky above the valley, and a short
music credit for places that show no description."""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageEnhance


def smooth(t):
    t = min(1.0, max(0.0, t))
    return t * t * (3 - 2 * t)


class Cards:
    def __init__(self, edl, w, h, fps):
        self.w, self.h, self.fps = w, h, fps
        art = edl.get("art", {})
        self.keep = Image.open(art["keep"]).convert("RGB") if "keep" in art else None
        self.emblem = Image.open(art["emblem"]).convert("RGBA") if "emblem" in art else None
        self.font_path = art.get("font")
        self._emblem_cache = {}
        self._credit = None
        if self.keep is not None:
            # Scaled once to the frame height; the drift then only shifts the window.
            scale = h / self.keep.height
            self.keep_scaled = self.keep.resize((int(round(self.keep.width * scale)), h), Image.LANCZOS)

    def render(self, clip, k):
        if clip["card"] != "end":
            raise ValueError(clip["card"])
        n = clip["n"]
        t = k / max(1, n - 1)
        seconds = k / self.fps
        # Drift: x0 from the keep side to the riders' side of the illustration (source fractions of the spare width).
        spare = self.keep_scaled.width - self.w
        x0 = spare * (clip.get("drift", [0.25, 0.85])[0] + (clip.get("drift", [0.25, 0.85])[1] - clip.get("drift", [0.25, 0.85])[0]) * smooth(t))
        ix = int(x0)
        fx = x0 - ix
        a = self.keep_scaled.crop((ix, 0, ix + self.w, self.h))
        if fx > 0 and ix + 1 + self.w <= self.keep_scaled.width:
            b = self.keep_scaled.crop((ix + 1, 0, ix + 1 + self.w, self.h))
            a = Image.blend(a, b, fx)        # sub-pixel drift: no stepping at one pixel a frame
        frame = a
        # The emblem: comes up over emblem_in seconds from emblem_at, a touch larger settling to its size.
        at = clip.get("emblem_at", 0.9)
        rise = clip.get("emblem_in", 1.6)
        e = smooth((seconds - at) / rise)
        if e > 0 and self.emblem is not None:
            width = int(clip.get("emblem_width", 600) * (1.035 - 0.035 * e))
            key = width
            if key not in self._emblem_cache:
                height = int(round(self.emblem.height * width / self.emblem.width))
                em = self.emblem.resize((width, height), Image.LANCZOS)
                # A soft dark halo keeps the gold lettering clear of the bright clouds.
                halo = Image.new("L", (width + 240, height + 240), 0)
                halo.paste(em.split()[3], (120, 120))
                halo = halo.filter(ImageFilter.GaussianBlur(46)).point(lambda v: int(v * 0.62))
                self._emblem_cache = {key: (em, halo)}
            em, halo = self._emblem_cache[key]
            cx, cy = clip.get("emblem_center", [1230, 372])
            layer = Image.new("RGBA", frame.size, (0, 0, 0, 0))
            shade = Image.new("RGBA", halo.size, (6, 10, 16, 255))
            shade.putalpha(halo.point(lambda v: int(v * e)))
            layer.alpha_composite(shade, (cx - halo.width // 2, cy - halo.height // 2))
            faded = em.copy()
            faded.putalpha(em.split()[3].point(lambda v: int(v * e)))
            layer.alpha_composite(faded, (cx - em.width // 2, cy - em.height // 2))
            frame = Image.alpha_composite(frame.convert("RGBA"), layer).convert("RGB")
        # The music credit, low and small but readable on a phone.
        credit = clip.get("credit")
        if credit:
            c = smooth((seconds - clip.get("credit_at", 2.6)) / 1.0)
            if c > 0:
                if self._credit is None:
                    font = ImageFont.truetype(self.font_path, clip.get("credit_size", 30))
                    layer = Image.new("RGBA", frame.size, (0, 0, 0, 0))
                    draw = ImageDraw.Draw(layer)
                    lines = credit if isinstance(credit, list) else [credit]
                    y = self.h - 46 - len(lines) * (clip.get("credit_size", 30) + 10)
                    for line in lines:
                        box = draw.textbbox((0, 0), line, font=font)
                        x = (self.w - (box[2] - box[0])) // 2
                        draw.text((x, y), line, font=font, fill=(236, 226, 204, 255), stroke_width=3, stroke_fill=(10, 12, 14, 235))
                        y += clip.get("credit_size", 30) + 10
                    self._credit = layer
                layer = self._credit.copy()
                layer.putalpha(self._credit.split()[3].point(lambda v: int(v * c)))
                frame = Image.alpha_composite(frame.convert("RGBA"), layer).convert("RGB")
        # In from the last shot and out to black at the very end.
        out = clip.get("fade_out", 0.5)
        left = (n - 1 - k) / self.fps
        if left < out:
            frame = ImageEnhance.Brightness(frame).enhance(smooth(left / out))
        return frame
