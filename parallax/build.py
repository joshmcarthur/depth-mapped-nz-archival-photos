# /// script
# requires-python = ">=3.10,<3.14"
# dependencies = ["numpy", "opencv-python-headless", "onnxruntime", "torch>=2.2,<2.10"]
# ///
"""Turn photographs into parallax scenes.

    uv run parallax/build.py photo.jpg out_folder
    uv run parallax/build.py --jobs jobs.json --scenes data/scenes

Each scene folder gets index.html (opens on its own, no server), the pieces it
was made from, and scene.json. Progress is one JSON object per line on stdout.
"""
import argparse, base64, hashlib, html, json, math, os, sys, urllib.request
from pathlib import Path

import cv2
import numpy as np

HERE = Path(__file__).resolve().parent
MODELS = {
    "depth_anything_v2_vits.onnx": (
        "https://github.com/fabio-sim/Depth-Anything-ONNX/releases/download/v2.0.0/depth_anything_v2_vits.onnx",
        "d2b11a11c1d4a12b47608fa65a17ee9a4c605b55ee1730c8e3b526304f2562be"),
    "big-lama.pt": (
        "https://github.com/Sanster/models/releases/download/add_big_lama/big-lama.pt",
        "344c77bbcb158f17dd143070d1e789f38a66c04202311ae3a258ef66667a9ea9"),
}
WORK = 1046          # longest side, in px, for depth and fill. The pixel sizes below assume it.
MAX_PHOTO = 2560     # longest side kept in a scene
REACH = 95           # the furthest behind a foreground edge that gets filled
MAX_RANGE = 0.5      # camera travel at which cropping gets heavy
MAX_REVEALED = 0.06  # stop where about this share of the picture would be invented


def model(name, folder):
    path = folder / name
    if path.exists():
        return str(path)
    url, digest = MODELS[name]
    folder.mkdir(parents=True, exist_ok=True)
    print(f"Fetching {name}", file=sys.stderr)
    part = path.with_suffix(".part")
    urllib.request.urlretrieve(url, part)
    if hashlib.sha256(part.read_bytes()).hexdigest() != digest:
        part.unlink()
        raise SystemExit(f"{name} did not match its checksum")
    part.rename(path)
    return str(path)


class Builder:
    def __init__(self, models):
        import onnxruntime
        import torch
        self.torch = torch
        self.depth_net = onnxruntime.InferenceSession(model("depth_anything_v2_vits.onnx", models), providers=["CPUExecutionProvider"])
        self.fill_net = torch.jit.load(model("big-lama.pt", models), map_location="cpu").eval()

    def depth(self, im):
        """Disparity: 0 is infinitely far, 1 the nearest thing in the picture."""
        x = cv2.resize(im, (518, 518), interpolation=cv2.INTER_AREA)[:, :, ::-1] / 255.0
        x = ((x - [0.485, 0.456, 0.406]) / [0.229, 0.224, 0.225]).transpose(2, 0, 1)[None].astype("f")
        d = np.squeeze(self.depth_net.run(None, {self.depth_net.get_inputs()[0].name: x})[0])
        d = cv2.resize(d, im.shape[1::-1], interpolation=cv2.INTER_CUBIC)
        d = (d - d.min()) / max(float(np.ptp(d)), 1e-6)
        # The net blurs outlines: snap in-between pixels to whichever side is closer.
        k = np.ones((7, 7), "u1")
        for _ in range(2):
            lo, hi = cv2.erode(d, k), cv2.dilate(d, k)
            d = np.where(hi - lo > 0.25 * (d + 0.03), np.where(d - lo < hi - d, lo, hi), d).astype("f")
        return np.clip(cv2.dilate(d, np.ones((3, 3), "u1")), 0, 1)

    def fill(self, im, mask):
        h, w = im.shape[:2]
        pad = (0, -h % 8, 0, -w % 8)
        x = cv2.copyMakeBorder(im, *pad, cv2.BORDER_REFLECT)[:, :, ::-1].copy()
        m = cv2.copyMakeBorder(mask, *pad, cv2.BORDER_REFLECT)
        t = self.torch
        with t.no_grad():
            y = self.fill_net(t.from_numpy(x).permute(2, 0, 1)[None].float() / 255, t.from_numpy(m)[None, None].float())
        return (y[0].permute(1, 2, 0).numpy().clip(0, 1) * 255).astype("u1")[:h, :w, ::-1].copy()

    def scene(self, source, out, info):
        photo = cv2.imread(str(source), cv2.IMREAD_COLOR)
        if photo is None:
            raise ValueError(f"cannot read {source}")
        photo = trim(photo)
        if max(photo.shape) > MAX_PHOTO:
            photo = cv2.resize(photo, None, fx=MAX_PHOTO / max(photo.shape), fy=MAX_PHOTO / max(photo.shape), interpolation=cv2.INTER_AREA)
        H, W = photo.shape[:2]
        k = WORK / max(H, W)
        im = cv2.resize(photo, (round(W * k), round(H * k)), interpolation=cv2.INTER_AREA if k < 1 else cv2.INTER_CUBIC)
        d = quantise(self.depth(im))
        mask, behind, edge, gap = hidden(d)
        filled = self.fill(im, mask) if mask.any() else im
        # Fill at working size, but keep every original pixel at full size.
        big = cv2.resize(mask * 255, (W, H), interpolation=cv2.INTER_LINEAR)[..., None] / 255.0
        back = (photo * (1 - big) + cv2.resize(filled, (W, H), interpolation=cv2.INTER_CUBIC) * big).round().astype("u1")

        out.mkdir(parents=True, exist_ok=True)
        cv2.imwrite(str(out / "photo.jpg"), photo, [cv2.IMWRITE_JPEG_QUALITY, 90])
        cv2.imwrite(str(out / "back.jpg"), back, [cv2.IMWRITE_JPEG_QUALITY, 86])
        cv2.imwrite(str(out / "depth.png"), encode(d))
        cv2.imwrite(str(out / "backdepth.png"), encode(behind))
        cv2.imwrite(str(out / "thumb.jpg"), cv2.resize(photo, (480, max(1, round(480 * H / W))), interpolation=cv2.INTER_AREA))
        reach, score = movement(edge, gap)
        info = {**info, "width": W, "height": H, "range": round(reach, 3), "score": round(score, 3),
                "invented": round(float(mask.mean()), 3)}
        (out / "scene.json").write_text(json.dumps(info, ensure_ascii=False, indent=2))
        (out / "index.html").write_text(page(out, info))
        return info


def encode(d):
    return (np.sqrt(d) * 255).round().astype("u1")


def quantise(d):
    return ((encode(d) / 255.0) ** 2).astype("f")


def trim(im):
    """Cut the flat black or white rebate that scans of plates often have."""
    g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)

    def depth_of(lines):
        limit = len(lines) // 12
        last = 0
        for i in range(limit):
            line = lines[i]
            level = np.median(line)
            if (level < 22 or level > 245) and np.mean(np.abs(line.astype(int) - level) < 25) > 0.7:
                last = i + 1
        return last + max(2, len(lines) // 200) if last else 0

    t, b, l, r = depth_of(g), depth_of(g[::-1]), depth_of(g.T), depth_of(g.T[::-1])
    return im[t:im.shape[0] - b, l:im.shape[1] - r]


def hidden(d):
    """What to fill behind foreground edges, and how far away it should sit."""
    h, w = d.shape
    half = cv2.resize(d, (max(1, w // 2), max(1, h // 2)), interpolation=cv2.INTER_NEAREST)
    bg = cv2.erode(cv2.erode(half, np.ones((1, REACH), "u1")), np.ones((9, 1), "u1"))
    bg = cv2.resize(cv2.GaussianBlur(bg, (0, 0), 6), (w, h))
    gap = cv2.dilate(d, np.ones((5, 9))) - cv2.erode(d, np.ones((5, 9)))
    edge = ((gap > 0.045) & (gap > 0.3 * d)).astype("u1")  # jumps, not slopes such as the ground
    n, labels, stats, _ = cv2.connectedComponentsWithStats(edge)
    edge = np.isin(labels, [i for i in range(1, n) if stats[i, 4] >= 150]).astype("u1")
    # Fill only as far as the camera can uncover: more just gives the model a bigger hole to smear.
    travel, _ = movement(edge, gap)
    widest = np.percentile(gap[edge > 0], 98) if edge.any() else 0
    reach = min(REACH, math.ceil(travel * widest * w / 2) + 8)
    near = cv2.dilate(edge, np.ones((41, 2 * reach + 1), "u1"))
    mask = cv2.dilate(((near > 0) & (d - bg > 0.035)).astype("u1"), np.ones((7, 7), "u1"))
    behind = np.where(mask > 0, np.minimum(bg, d), d).astype("f")
    behind = np.where(mask > 0, cv2.GaussianBlur(behind, (0, 0), 4), behind)
    return mask, np.clip(behind, 0, 1), edge, gap


def movement(edge, gap):
    """How far the camera can go, and how much parallax there is to see (for ranking)."""
    h, w = edge.shape
    runs = np.diff(np.pad(edge, ((0, 0), (1, 1))).astype("i1"), axis=1)
    jumps = [gap[y, a:b].max() for y in range(h)
             for a, b in zip(np.flatnonzero(runs[y] == 1), np.flatnonzero(runs[y] == -1))]
    if not jumps:
        return MAX_RANGE, 0.0
    # Moving by c opens a gap of c * jump * w / 2 px at each edge.
    share = sum(jumps) / 2 / 2 / h                  # half the edges open, the other half close
    widest = np.percentile(jumps, 98) / 2 * w
    return float(min(MAX_RANGE, MAX_REVEALED / share, REACH / widest)), float(sum(jumps) / h)


def page(folder, info):
    def uri(name):
        kind = "png" if name.endswith("png") else "jpeg"
        return f"data:image/{kind};base64,{base64.b64encode((folder / name).read_bytes()).decode()}"
    data = {**info, "images": [uri(n) for n in ("photo.jpg", "depth.png", "back.jpg", "backdepth.png")]}
    return ((HERE / "viewer.html").read_text()
            .replace("{{TITLE}}", html.escape(info.get("title") or "Photograph"))
            .replace("{{DATA}}", json.dumps(data).replace("<", "\\u003c")))


def gallery(scenes):
    """Every scene, most parallax first."""
    found = []
    for path in scenes.glob("*/scene.json"):
        found.append((json.loads(path.read_text()), path.parent.name))
    found.sort(key=lambda s: -s[0]["score"])
    cards = "".join(
        f'<a href="{html.escape(n)}/index.html"><img src="{html.escape(n)}/thumb.jpg" alt="" loading="lazy">'
        f'<b>{html.escape(i.get("title") or n)}</b><span>{html.escape(str(i.get("date") or "Undated"))} · parallax {i["score"]:.2f} · range {i["range"]:.2f}</span></a>'
        for i, n in found)
    (scenes / "index.html").write_text((HERE / "gallery.html").read_text().replace("{{COUNT}}", str(len(found))).replace("{{CARDS}}", cards))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("photo", nargs="?", type=Path)
    p.add_argument("out", nargs="?", type=Path)
    p.add_argument("--jobs", type=Path, help='JSON: [{"id", "image", "title", "date", "credit", "rights", "url"}]')
    p.add_argument("--scenes", type=Path)
    p.add_argument("--models", type=Path, default=HERE.parent / "data" / "models")
    a = p.parse_args()
    if a.jobs and a.scenes:
        jobs = [(Path(j["image"]), a.scenes / str(j["id"]), {k: v for k, v in j.items() if k != "image"}) for j in json.loads(a.jobs.read_text())]
    elif a.photo and a.out:
        jobs = [(a.photo, a.out, {"title": a.photo.stem})]
    else:
        p.error("give a photo and an output folder, or --jobs and --scenes")

    builder = Builder(a.models)
    failed = 0
    for source, out, info in jobs:
        try:
            print(json.dumps({"ok": True, **builder.scene(source, out, info)}, ensure_ascii=False), flush=True)
        except (ValueError, cv2.error, RuntimeError) as e:
            failed += 1
            print(json.dumps({"ok": False, **info, "error": str(e)}, ensure_ascii=False), flush=True)
    if a.scenes:
        gallery(a.scenes)
    sys.exit(1 if jobs and failed == len(jobs) else 0)


if __name__ == "__main__":
    main()
