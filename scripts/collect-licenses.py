#!/usr/bin/env python3
"""Collects the full license texts of everything PixPress links into App/Resources/Licenses.json,
which the About window shows. Run after scripts/build-codecs.sh whenever a codec or crate version changes."""
import glob, json, os, re, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "build/codecs/src")


def read(*paths):
    texts = []
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as f:
            texts.append(f.read().strip("\n"))
    return "\n\n----------------------------------------\n\n".join(texts)


def src(*paths):
    return read(*[os.path.join(SRC, p) for p in paths])


def ijg():
    text = src("mozjpeg/README.ijg")
    start = text.index("LEGAL ISSUES\n====")
    return text[start:text.index("REFERENCES\n====", start)].strip()


entries = []


def add(name, license, url, text):
    entries.append({"name": name, "license": license, "url": url, "text": text})


add("MozJPEG", "IJG, BSD-3-Clause, zlib", "https://github.com/mozilla/mozjpeg",
    src("mozjpeg/LICENSE.md") + "\n\n----------------------------------------\n\n" + ijg())
add("libwebp", "BSD-3-Clause", "https://chromium.googlesource.com/webm/libwebp", src("libwebp/COPYING", "libwebp/PATENTS"))
add("libwebp2", "Apache-2.0", "https://chromium.googlesource.com/codecs/libwebp2", src("libwebp2/LICENSE"))
add("libavif", "BSD-2-Clause", "https://github.com/AOMediaCodec/libavif", src("libavif/LICENSE"))
add("libaom", "BSD-2-Clause", "https://aomedia.googlesource.com/aom", src("aom/LICENSE", "aom/PATENTS"))
add("dav1d", "BSD-2-Clause", "https://code.videolan.org/videolan/dav1d", src("dav1d/COPYING", "dav1d/doc/PATENTS"))
add("libjxl", "BSD-3-Clause", "https://github.com/libjxl/libjxl", src("libjxl/LICENSE", "libjxl/PATENTS"))
add("Brotli", "MIT", "https://github.com/google/brotli", src("libjxl/third_party/brotli/LICENSE"))
add("Highway", "Apache-2.0 or BSD-3-Clause", "https://github.com/google/highway",
    src("libjxl/third_party/highway/LICENSE-BSD3"))
add("skcms", "BSD-3-Clause", "https://skia.googlesource.com/skcms", src("libjxl/third_party/skcms/LICENSE"))
add("libimagequant", "GPL-3.0-or-later", "https://github.com/ImageOptim/libimagequant", src("libimagequant/COPYRIGHT"))
sparkle = glob.glob(os.path.join(ROOT, "build/**/SourcePackages/artifacts/sparkle/Sparkle/LICENSE"), recursive=True)
add("Sparkle", "MIT and others", "https://github.com/sparkle-project/Sparkle", read(sparkle[0]))
qoi = read(glob.glob(os.path.join(ROOT, "Packages/PixCodecs/Sources/**/qoi.h"), recursive=True)[0])
mit = "\n".join(src("libjxl/third_party/brotli/LICENSE").split("\n")[1:]).strip()
add("QOI", "MIT", "https://github.com/phoboslab/qoi",
    re.search(r"Copyright \(c\).*", qoi).group(0) + "\n\n" + mit)

env = dict(os.environ, PATH="/opt/homebrew/opt/rustup/bin:" + os.environ["PATH"])
rust = os.path.join(ROOT, "native/pix-rust")
meta = json.loads(subprocess.run(["cargo", "metadata", "--format-version", "1", "--offline"], cwd=rust, env=env,
                                 check=True, capture_output=True).stdout)
packages = {p["id"]: p for p in meta["packages"]}
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
# Only what ends up in the library: normal dependencies, not build tools.
linked, todo = set(), [meta["resolve"]["root"]]
while todo:
    for dep in nodes[todo.pop()]["deps"]:
        if any(k["kind"] is None for k in dep["dep_kinds"]) and dep["pkg"] not in linked:
            linked.add(dep["pkg"])
            todo.append(dep["pkg"])
for p in sorted((packages[i] for i in linked), key=lambda p: p["name"]):
    folder = os.path.dirname(p["manifest_path"])
    for where in (folder, os.path.dirname(folder)):  # a workspace keeps them one level up
        files = sorted(f for f in glob.glob(where + "/*")
                       if re.match(r"(LICEN[SC]E|COPYING)", os.path.basename(f), re.I))
        if files:
            break
    # Where there is a choice, the MIT text is the one to show.
    files = [f for f in files if "MIT" in f.upper()] or files
    text = read(*files)
    if p["name"] == "libdeflate-sys":  # the wrapped C library has its own notice
        text = read(*files, os.path.join(folder, "libdeflate/COPYING"))
    add(p["name"], p["license"] or "MIT or Apache-2.0", p["repository"] or "https://github.com/CryZe/wasmboy-rs", text)

sysroot = subprocess.run(["rustc", "--print", "sysroot"], env=env, check=True, capture_output=True, text=True).stdout.strip()
found = glob.glob(sysroot + "/share/doc/**/LICENSE-MIT", recursive=True) + glob.glob(sysroot + "/share/doc/**/COPYRIGHT", recursive=True)
add("Rust standard library", "MIT or Apache-2.0", "https://www.rust-lang.org",
    read(found[0]) if found else "Copyright (c) The Rust Project Contributors\n\n" + mit)

entries.insert(0, {"name": "Squoosh", "license": "Apache-2.0 (inspiration, option names and defaults)",
                   "url": "https://github.com/GoogleChromeLabs/squoosh", "text": src("libwebp2/LICENSE")})  # same text
entries.insert(0, {"name": "PixPress", "license": "GPL-3.0-or-later", "url": "https://github.com/gabyu/PixPress",
                   "text": read(os.path.join(ROOT, "LICENSE"))})
for e in entries:
    assert len(e["text"]) > 200, e["name"]
out = os.path.join(ROOT, "App/Resources/Licenses.json")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as f:
    json.dump(entries, f, ensure_ascii=False, indent=1)
    f.write("\n")
for e in entries:
    print(f'{e["name"]}: {e["license"]} ({len(e["text"])})')
