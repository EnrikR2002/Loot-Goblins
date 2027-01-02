"""Draws what the player sees: the 3D scene with OpenGL (Mesa's software one in the cloud), then the screen on top."""
import io, json, math, os, pathlib, shutil, subprocess, tarfile, urllib.request
import numpy as np
from PIL import Image, ImageDraw, ImageFont

CACHE = pathlib.Path(os.environ.get("SYFER_PLAY_CACHE", pathlib.Path.home() / ".cache" / "syfer-cloud-play"))
# Roblox's font families -> the same open fonts on npm (all free to use), with the weights they come in.
FONTS = {"Bangers": ("bangers", [400]), "LuckiestGuy": ("luckiest-guy", [400]), "FredokaOne": ("fredoka-one", [400]), "Nunito": ("nunito", [400, 700, 800, 900]),
         "GothamSSm": ("montserrat", [400, 500, 700, 900]), "Montserrat": ("montserrat", [400, 500, 700, 900]), "BuilderSans": ("montserrat", [400, 500, 700, 900]),
         "SourceSansPro": ("source-sans-3", [400, 600, 700]), "Roboto": ("roboto", [400, 500, 700, 900]), "PressStart2P": ("press-start-2p", [400]),
         "Inconsolata": ("inconsolata", [400, 700]), "RobotoMono": ("roboto-mono", [400, 700]), "Fondamento": ("fondamento", [400]), "Michroma": ("michroma", [400]),
         "Creepster": ("creepster", [400]), "Oswald": ("oswald", [400, 700]), "Ubuntu": ("ubuntu", [400, 700]), "AmaticSC": ("amatic-sc", [400, 700]),
         "PermanentMarker": ("permanent-marker", [400]), "TitilliumWeb": ("titillium-web", [400, 700, 900]), "Sarpanch": ("sarpanch", [400, 700, 900])}
OTHER = "GothamSSm"
_files, _fonts = {}, {}
missing = set()  # fonts that could not be fetched or read


def font_file(family, weight):
    name, weights = FONTS.get(family, FONTS[OTHER])
    weight = min(weights, key=lambda w: (abs(w - weight), -w))
    key = (name, weight)
    if key in _files:
        return _files[key]
    path = CACHE / "fonts" / f"{name}-{weight}.woff2"
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        try:
            with urllib.request.urlopen(f"https://registry.npmjs.org/@fontsource/{name}/latest", timeout=20) as reply:
                url = json.load(reply)["dist"]["tarball"]
            with urllib.request.urlopen(url, timeout=60) as reply:
                pack = tarfile.open(fileobj=io.BytesIO(reply.read()))
            for w in weights:
                got = pack.extractfile(f"package/files/{name}-latin-{w}-normal.woff2")
                (path.parent / f"{name}-{w}.woff2").write_bytes(got.read())
        except Exception:  # no network: plain letters are better than none
            missing.add(name)
            path = None
    _files[key] = path
    return path


def font(family, weight, size):
    """A font whose lines are `size` pixels high, which is what TextSize means in Roblox."""
    key = (family, weight, round(size * 2) / 2)
    if key not in _fonts:
        path = font_file(family, weight)
        try:
            probe = ImageFont.truetype(str(path), 200) if path else None
            up, down = probe.getmetrics() if probe else (0, 0)
            _fonts[key] = ImageFont.truetype(str(path), max(1.0, size * 200 / (up + down))) if probe else ImageFont.load_default(max(4, size * 0.8))
        except OSError:
            missing.add(FONTS.get(family, FONTS[OTHER])[0])
            _fonts[key] = ImageFont.load_default(max(4, size * 0.8))
    return _fonts[key]


def widths():
    out = {}
    for family in FONTS:
        weight = {"Nunito": 800, "GothamSSm": 900}.get(family, 400)
        f = font(family, weight, 100)
        out[family] = {str(c): round(f.getlength(chr(c)) / 100, 4) for c in range(32, 256) if not 127 <= c < 160}  # no control characters: Pillow on Linux fails on U+0085
    return out


# The screen ----------------------------------------------------------------------------------------------------------
def ramp(stops, t, width):
    at = np.array([s[0] for s in stops])
    return np.stack([np.interp(t, at, np.array([s[i + 1] for s in stops])) for i in range(width)], -1)


def gradient(grad, w, h):
    a = math.radians(grad["r"])
    y, x = np.mgrid[0:h, 0:w]
    u, v = (x + 0.5) / w - 0.5 - grad["o"][0], (y + 0.5) / h - 0.5 - grad["o"][1]
    reach = abs(math.cos(a)) + abs(math.sin(a))
    t = np.clip((u * math.cos(a) + v * math.sin(a)) / max(reach, 1e-6) + 0.5, 0, 1)
    return ramp(grad["c"], t, 3), 1 - ramp(grad["t"], t, 1)[..., 0]


def mask(w, h, corner, grow=0, line=0):
    k = 3
    img = Image.new("L", (int(w * k), int(h * k)), 0)
    d = ImageDraw.Draw(img)
    r = min(corner, w / 2, h / 2)
    d.rounded_rectangle((0, 0, w * k - 1, h * k - 1), (r + grow) * k if r > 0 else 0, fill=255)
    if line:
        d.rounded_rectangle((line * k, line * k, (w - line) * k - 1, (h - line) * k - 1), max(0, r + grow - line) * k if r > 0 else 0, fill=0)
    return np.asarray(img.resize((int(w), int(h)), Image.BOX), dtype=np.float32) / 255


class Screen:
    def __init__(self, image, scale=1.0):
        self.a = np.asarray(image.convert("RGB"), dtype=np.float32).copy() / 255
        self.alpha = np.ones(self.a.shape[:2], dtype=np.float32)
        self.k = scale

    def paste(self, color, alpha, x, y, clip):
        h, w = alpha.shape
        x, y = int(round(x)), int(round(y))
        x0, y0, x1, y1 = max(0, x), max(0, y), min(self.a.shape[1], x + w), min(self.a.shape[0], y + h)
        if clip:
            x0, y0 = max(x0, int(round(clip[0]))), max(y0, int(round(clip[1])))
            x1, y1 = min(x1, int(round(clip[2]))), min(y1, int(round(clip[3])))
        if x1 <= x0 or y1 <= y0:
            return
        cut = (slice(y0 - y, y1 - y), slice(x0 - x, x1 - x))
        m = alpha[cut][..., None]
        c = color[cut] if isinstance(color, np.ndarray) and color.ndim == 3 else np.asarray(color, dtype=np.float32)
        into = self.a[y0:y1, x0:x1]
        self.a[y0:y1, x0:x1] = into * (1 - m) + c * m
        self.alpha[y0:y1, x0:x1] = np.maximum(self.alpha[y0:y1, x0:x1], m[..., 0])

    def put(self, item, dx, dy, clip, color, alpha, grow=0):
        """Places a patch on an item's box, turned with the item."""
        k = self.k
        x, y, w, h = item["b"]
        turn = item.get("r")
        if not turn:
            self.paste(color, alpha, (x + dx) * k - grow, (y + dy) * k - grow, clip)
            return
        full = color if isinstance(color, np.ndarray) and color.ndim == 3 else np.broadcast_to(np.asarray(color, dtype=np.float32), alpha.shape + (3,))
        patch = Image.fromarray((np.dstack([full, alpha]) * 255).clip(0, 255).astype(np.uint8), "RGBA").rotate(-turn, Image.BICUBIC, expand=True)
        p = np.asarray(patch, dtype=np.float32) / 255
        self.paste(p[..., :3], p[..., 3], (x + dx + w / 2) * k - p.shape[1] / 2, (y + dy + h / 2) * k - p.shape[0] / 2, clip)

    def text(self, item, dx, dy, clip):
        t, k = item["text"], self.k
        if not item.get("r"):
            item = {**item, "b": t["b"]}
        x, y, w, h = item["b"]
        size = t["s"] * k
        if size < 3:
            return
        f = font(t["f"], t["w"], size)
        edge = item.get("ts")
        thick = edge[1] * k if edge else 0
        pad = int(math.ceil(thick)) + 3
        lines = t["l"]
        wide = max(f.getlength(s) for s in lines)
        W, H = int(max(w * k, wide)) + 2 * pad, int(max(h * k, len(lines) * size)) + 2 * pad
        if W * H > 9e6:
            return
        fill, line = Image.new("L", (W, H), 0), Image.new("L", (W, H), 0)
        df, dl = ImageDraw.Draw(fill), ImageDraw.Draw(line)
        top = {"Top": 0, "Center": (h * k - len(lines) * size) / 2, "Bottom": h * k - len(lines) * size}[t["y"]]
        over = (W - 2 * pad - w * k) / 2
        for i, s in enumerate(lines):
            long = f.getlength(s)
            left = {"Left": 0, "Center": (w * k - long) / 2, "Right": w * k - long}[t["x"]]
            at = (pad + over + left, pad + max(0, (len(lines) * size - h * k) / 2) + top + i * size)
            if edge:
                dl.text(at, s, font=f, fill=255, stroke_width=thick)
            df.text(at, s, font=f, fill=255)
        up = max(0, (len(lines) * size - h * k) / 2)
        if edge:
            self._letters(item, dx, dy, clip, np.array(edge[0]) / 255, np.asarray(line, dtype=np.float32) / 255 * edge[2], pad, over, up)
        color = np.array(t["c"], dtype=np.float32) / 255
        alpha = np.asarray(fill, dtype=np.float32) / 255 * t["a"]
        if item.get("grad"):
            c, a = gradient(item["grad"], W, H)
            color, alpha = (c * color).astype(np.float32), alpha * a
        self._letters(item, dx, dy, clip, color, alpha, pad, over, up)

    def _letters(self, item, dx, dy, clip, color, alpha, pad, over, up):
        if item.get("r"):
            self.put(item, dx, dy, clip, color, alpha)
        else:
            x, y = item["b"][:2]
            self.paste(color, alpha, (x + dx) * self.k - pad - over, (y + dy) * self.k - pad - up, clip)

    def draw(self, items, dx=0, dy=0, views=None):
        k = self.k
        for item in items:
            x, y, w, h = item["b"]
            W, H = int(round(w * k)), int(round(h * k))
            clip = item.get("clip")
            if clip:
                clip = [(clip[0] + dx) * k, (clip[1] + dy) * k, (clip[2] + dx) * k, (clip[3] + dy) * k]
            corner = item.get("corner", 0) * k
            if 0 < W < 6000 and 0 < H < 6000:
                if "bg" in item:
                    shape = mask(W, H, corner) * item["ba"]
                    color = np.array(item["bg"], dtype=np.float32) / 255
                    if item.get("grad"):
                        c, a = gradient(item["grad"], W, H)
                        color, shape = (c * color).astype(np.float32), shape * a
                    self.put(item, dx, dy, clip, color, shape)
                if "image" in item:  # the pictures themselves live on Roblox: a tinted shape stands in
                    self.put(item, dx, dy, clip, np.array(item["image"]["c"]) / 255, mask(W, H, min(W, H) * 0.25) * item["image"]["a"] * 0.35)
                if "view" in item and views:
                    c, a = views(item["view"], W, H)
                    self.put(item, dx, dy, clip, c, a)
                if "stroke" in item:
                    color, thick, alpha = item["stroke"]
                    t = max(1, round(thick * k))
                    self.put(item, dx, dy, clip, np.array(color) / 255, mask(W + 2 * t, H + 2 * t, corner, t, t) * alpha, 0 if item.get("r") else t)
            if "text" in item:
                self.text(item, dx, dy, clip)

    def image(self):
        return Image.fromarray((self.a * 255).clip(0, 255).astype(np.uint8))


# The scene -----------------------------------------------------------------------------------------------------------
def flat(points, faces, shades=None):
    p = np.array(points, dtype=np.float32).reshape(-1, 3)[np.array(faces, dtype=np.int64).reshape(-1)]
    tri = p.reshape(-1, 3, 3)
    normal = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    normal /= np.maximum(np.linalg.norm(normal, axis=1, keepdims=True), 1e-9)
    shade = np.array(shades, dtype=np.float32).reshape(-1, 1) if shades else np.ones((len(p), 1), np.float32)
    return np.hstack([p, np.repeat(normal, 3, 0), shade]).astype(np.float32)


def round_solid(kind):
    n, points, faces = 20, [], []
    if kind == "ball":
        rings = [(math.cos(math.pi * i / 12) / 2, math.sin(math.pi * i / 12) / 2) for i in range(13)]
    else:
        rings = [(0.5, 0), (0.5, 0.5), (-0.5, 0.5), (-0.5, 0)]
    for x, r in rings:
        points += [(x, r * math.cos(2 * math.pi * j / n), r * math.sin(2 * math.pi * j / n)) for j in range(n)]
    for i in range(len(rings) - 1):
        for j in range(n):
            a, b, c, d = i * n + j, i * n + (j + 1) % n, (i + 1) * n + j, (i + 1) * n + (j + 1) % n
            faces += [(a, c, b), (b, c, d)]
    return points, faces


CUBE = [(x, y, z) for x in (-.5, .5) for y in (-.5, .5) for z in (-.5, .5)]
SIDES = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1), (2, 3, 7), (2, 7, 6), (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)]
SLOPE = [(-.5, -.5, -.5), (.5, -.5, -.5), (-.5, -.5, .5), (.5, -.5, .5), (-.5, .5, .5), (.5, .5, .5)]
SLOPES = [(0, 1, 3), (0, 3, 2), (2, 3, 5), (2, 5, 4), (0, 4, 5), (0, 5, 1), (0, 2, 4), (1, 5, 3)]
VERTEX = """#version 330
in vec3 at; in vec3 normal; in float shade; in mat4 model; in vec4 color; in float glow;
uniform mat4 view; uniform mat4 lens; out vec3 n; out vec4 c; out float g; out vec3 eye;
void main(){ vec4 p = view * model * vec4(at, 1); eye = p.xyz; mat3 m = mat3(model);
 n = m * (normal / max(vec3(dot(m[0],m[0]), dot(m[1],m[1]), dot(m[2],m[2])), 1e-9)); c = vec4(color.rgb * shade, color.a); g = glow; gl_Position = lens * p; }"""
PIXEL = """#version 330
in vec3 n; in vec4 c; in float g; in vec3 eye; uniform vec3 sun; uniform vec3 haze; uniform float far; out vec4 o;
void main(){ vec3 m = normalize(n); if (!gl_FrontFacing) m = -m; float l = 0.5 + 0.18 * m.y + 0.42 * max(dot(m, sun), 0.0);
 vec3 lit = g > 0.5 ? c.rgb * 1.1 : c.rgb * l; float f = far > 0.0 ? clamp(pow(length(eye) / far, 1.6), 0.0, 0.85) : 0.0; o = vec4(mix(lit, haze, f), c.a); }"""


def open_gl(gl):
    """The machine's own OpenGL, else EGL, else Mesa on Xvfb's pretend screen: Claude's cloud machine has Xvfb but no libEGL."""
    try:
        return gl.create_context(standalone=True)
    except Exception:
        try:
            return gl.create_context(standalone=True, backend="egl")
        except Exception as why:
            xvfb = shutil.which("Xvfb")
            if not xvfb:
                raise RuntimeError(f"No OpenGL to draw with: no display, no EGL ({why}) and no Xvfb. --no-pictures plays without them.") from why
    ready, tell = os.pipe()
    # It picks a free display and says which one; -terminate ends it when this process lets go of it.
    screen = subprocess.Popen([xvfb, "-displayfd", str(tell), "-screen", "0", "64x64x24", "-nolisten", "tcp", "-terminate"], pass_fds=[tell], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    os.close(tell)
    with os.fdopen(ready) as said:
        os.environ["DISPLAY"] = ":" + said.readline().strip()
    try:
        return gl.create_context(standalone=True)
    except Exception:
        screen.kill()
        raise


class Painter:
    def __init__(self):
        import moderngl
        self.gl = moderngl
        self.ctx = open_gl(moderngl)
        self.program = self.ctx.program(vertex_shader=VERTEX, fragment_shader=PIXEL)
        self.shapes, self.targets = {}, {}
        self.shapes["box"] = self.ctx.buffer(flat(CUBE, SIDES).tobytes()), 36
        self.shapes["wedge"] = self.ctx.buffer(flat(SLOPE, SLOPES).tobytes()), 24
        for kind in ("ball", "cylinder"):
            data = flat(*round_solid(kind))
            self.shapes[kind] = self.ctx.buffer(data.tobytes()), len(data)

    def learn(self, meshes):
        for key, mesh in (meshes or {}).items() if isinstance(meshes, dict) else ():
            if mesh["f"]:
                p = np.array(mesh["p"], dtype=np.float32).reshape(-1, 3)
                low, high = p.min(0), p.max(0)
                p = (p - (low + high) / 2) / np.maximum(high - low, 1e-5)
                data = flat(p, mesh["f"], mesh["s"])
                self.shapes[key] = self.ctx.buffer(data.tobytes()), len(data)

    def scene(self, scene, w, h, sky=None, sun=(0.4, 0.8, 0.4), smooth=2):
        W, H = max(2, int(w * smooth)), max(2, int(h * smooth))
        if (W, H) not in self.targets:
            color, depth = self.ctx.texture((W, H), 4), self.ctx.depth_texture((W, H))
            self.targets[W, H] = self.ctx.framebuffer([color], depth), depth
        target, depth = self.targets[W, H]
        target.use()
        gl, ctx = self.gl, self.ctx
        target.clear(0, 0, 0, 0, 1.0)
        near, far = 0.3, 8000.0
        f = 1 / math.tan(math.radians(scene["fov"]) / 2)
        lens = np.array([[f * h / w, 0, 0, 0], [0, f, 0, 0], [0, 0, (far + near) / (near - far), 2 * far * near / (near - far)], [0, 0, -1, 0]], np.float32)
        cam = scene["cam"]
        turn, at = np.array(cam[3:]).reshape(3, 3), np.array(cam[:3])
        view = np.eye(4, dtype=np.float32)
        view[:3, :3], view[:3, 3] = turn.T, -turn.T @ at
        self.program["lens"].write(lens.T.tobytes())
        self.program["view"].write(view.T.tobytes())
        s = np.array(sun, np.float32)
        self.program["sun"].value = tuple(s / max(np.linalg.norm(s), 1e-6))
        self.program["haze"].value = tuple(sky["low"]) if sky else (0, 0, 0)
        self.program["far"].value = sky["far"] if sky else 0.0
        ctx.enable(gl.DEPTH_TEST | gl.BLEND)
        ctx.blend_func = gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA
        solid, clear = {}, []
        for part in scene["parts"]:
            cf, size = part["cf"], part["s"]
            m = np.eye(4, dtype=np.float32)
            m[:3, :3], m[:3, 3] = np.array(cf[3:]).reshape(3, 3) * np.array(size), cf[:3]
            row = np.concatenate([m.T.reshape(-1), np.array(part["c"]) / 255, [part.get("a", 1), 1 if part.get("g") else 0]]).astype(np.float32)
            kind = part["m"] if part["m"] in self.shapes else "box"
            if part.get("a"):
                clear.append((float(np.linalg.norm(np.array(cf[:3]) - at)), kind, row))
            else:
                solid.setdefault(kind, []).append(row)
        clear.sort(key=lambda item: -item[0])
        batches = [(k, rows) for k, rows in solid.items()]
        for _, kind, row in clear:
            if batches and batches[-1][0] == kind and batches[-1][1][0][19] < 1:
                batches[-1][1].append(row)
            else:
                batches.append((kind, [row]))
        for kind, rows in batches:
            data, count = self.shapes[kind]
            target.depth_mask = bool(rows[0][19] >= 1)
            buffer = ctx.buffer(np.stack(rows).tobytes())
            array = ctx.vertex_array(self.program, [(data, "3f 3f 1f", "at", "normal", "shade"), (buffer, "16f 4f 1f/i", "model", "color", "glow")])
            array.render(gl.TRIANGLES, vertices=count, instances=len(rows))
            array.release()
            buffer.release()
        target.depth_mask = True
        raw = np.frombuffer(target.read(components=4), np.uint8).reshape(H, W, 4)[::-1]
        deep = np.frombuffer(depth.read(), np.float32).reshape(H, W)[::-1]
        self.depth = 2 * far * near / (far + near - (2 * deep[::smooth, ::smooth] - 1) * (far - near))
        img = np.asarray(Image.fromarray(raw, "RGBA").resize((int(w), int(h)), Image.BOX), np.float32) / 255
        return img[..., :3], img[..., 3]


def corners(panel):
    cf, s = panel["cf"], np.array(panel["s"]) / 2
    turn, at = np.array(cf[3:]).reshape(3, 3), np.array(cf[:3])
    quad = {"Front": [(1, 1, -1), (-1, 1, -1), (-1, -1, -1), (1, -1, -1)], "Back": [(-1, 1, 1), (1, 1, 1), (1, -1, 1), (-1, -1, 1)],
            "Right": [(1, 1, 1), (1, 1, -1), (1, -1, -1), (1, -1, 1)], "Left": [(-1, 1, -1), (-1, 1, 1), (-1, -1, 1), (-1, -1, -1)],
            "Top": [(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)], "Bottom": [(1, -1, -1), (-1, -1, -1), (-1, -1, 1), (1, -1, 1)]}[panel["face"]]
    return [turn @ (np.array(q) * s) + at for q in quad]


def warp(points, w, h):
    rows = []
    for (x, y), (u, v) in zip(points, [(0, 0), (w, 0), (w, h), (0, h)]):
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y, u], [0, 0, 0, x, y, 1, -v * x, -v * y, v]]
    m = np.array(rows, float)
    return np.linalg.solve(m[:, :8], m[:, 8])


def picture(painter, path):
    data = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
    painter.learn(data.get("meshes"))
    w, h = (int(v) for v in data["view"])
    sky = data["sky"]
    low = np.array(sky.get("haze") or [190, 220, 245], np.float32) / 255
    night = not 5.5 < sky["clock"] < 18.5
    top = np.array([0.05, 0.07, 0.2] if night else [0.27, 0.55, 0.92], np.float32)
    pitch = math.asin(max(-1, min(1, -data["cam"][3 + 5])))
    up = np.clip((np.linspace(0.5, -0.5, h) * math.radians(data["fov"]) + pitch) / 0.9, 0, 1)[:, None, None]
    back = np.broadcast_to(low * (1 - up) + top * up, (h, w, 3))
    color, alpha = painter.scene(data, w, h, {"low": low, "far": 3500.0}, data["sun"])
    screen = Screen(Image.fromarray(((color + back * (1 - alpha[..., None])) * 255).clip(0, 255).astype(np.uint8)))
    deep = painter.depth.copy()

    def views(scene, vw, vh):
        return painter.scene(scene, vw, vh)

    f = h / 2 / math.tan(math.radians(data["fov"]) / 2)
    cam = data["cam"]
    turn, at = np.array(cam[3:]).reshape(3, 3), np.array(cam[:3])
    panels = data["panels"] if isinstance(data["panels"], list) else []
    for panel in sorted(panels, key=lambda p: -np.linalg.norm(np.array(p["cf"][:3]) - at)):
        spots = [turn.T @ (c - at) for c in corners(panel)]
        if any(s[2] > -0.5 for s in spots) or not panel["items"]:
            continue
        points = [(w / 2 + s[0] / -s[2] * f, h / 2 - s[1] / -s[2] * f) for s in spots]
        x0, x1 = max(0, int(min(p[0] for p in points))), min(w, int(max(p[0] for p in points)) + 1)
        y0, y1 = max(0, int(min(p[1] for p in points))), min(h, int(max(p[1] for p in points)) + 1)
        if x1 - x0 < 6 or y1 - y0 < 6:
            continue
        k = min(1.0, 700 / max(panel["w"], panel["h"], 1), 2.5 * max(x1 - x0, y1 - y0) / max(panel["w"], panel["h"], 1))
        size = max(2, int(panel["w"] * k)), max(2, int(panel["h"] * k))
        board = Screen(Image.new("RGB", size), k)
        board.alpha[:] = 0
        board.draw(panel["items"], 0, 0, views)
        flatboard = Image.fromarray((np.dstack([board.a, board.alpha]) * 255).clip(0, 255).astype(np.uint8), "RGBA")
        try:
            m = warp([(x - x0, y - y0) for x, y in points], *size)
        except np.linalg.LinAlgError:
            continue
        got = np.asarray(flatboard.transform((x1 - x0, y1 - y0), Image.PERSPECTIVE, tuple(m), Image.BILINEAR), np.float32) / 255
        mid = -np.mean([s[2] for s in spots])
        seen = deep[y0:y1, x0:x1] > mid - max(1.0, np.ptp([s[2] for s in spots]))
        screen.paste(got[..., :3], got[..., 3] * seen, x0, y0, None)
    boards = data["boards"] if isinstance(data["boards"], list) else []
    for board in sorted(boards, key=lambda b: -b["depth"]):
        cx, cy = int(board["x"] + board["w"] / 2), int(board["y"] + board["h"] / 2)
        if board["items"] and (board["top"] or not (0 <= cx < w and 0 <= cy < h) or deep[cy, cx] > board["depth"] - 1.5):
            screen.draw(board["items"], board["x"], board["y"], views)
    for items in data["screens"] if isinstance(data["screens"], list) else []:
        if items:
            screen.draw(items, 0, data["inset"], views)
    return screen.image()


def sheet(pictures, wide=3):
    """One page of small pictures with their names, to look over a whole play at once."""
    w, h = pictures[0][1].size
    k = min(1.0, 1600 / wide / w)
    tw, th = int(w * k), int(h * k)
    page = Image.new("RGB", (tw * wide, (th + 18) * math.ceil(len(pictures) / wide)), (20, 20, 24))
    d = ImageDraw.Draw(page)
    for i, (name, img) in enumerate(pictures):
        x, y = i % wide * tw, i // wide * (th + 18)
        page.paste(img.resize((tw, th), Image.LANCZOS), (x, y + 18))
        d.text((x + 4, y + 3), name, fill=(255, 255, 255))
    return page
