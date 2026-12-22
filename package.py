#!/usr/bin/env python3
"""package.py - empacota o app Miragem Privacy (BrightScript/SceneGraph) em
dist/miragem-privacy.zip, com o agente root privacy.sh embutido em
data/privacy.sh.

Uso (repo self-contained, sem rede/TV/build nativo):
  python3 package.py [--out ZIP]

O ZIP contem: manifest, source/main.brs, components/*, images/*.png e
data/privacy.sh (copia de privacy.sh na raiz deste repo).
"""
import argparse
import hashlib
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.join(HERE, "dist", "miragem-privacy.zip")
ROOT_SCRIPT = os.path.join(HERE, "privacy.sh")


def manifest_version():
    ver = {"major_version": "1", "minor_version": "0", "build_version": "0"}
    with open(os.path.join(HERE, "manifest"), "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if "=" in line:
                k, v = line.split("=", 1)
                if k in ver:
                    ver[k] = v
    return "%s.%s.%s" % (ver["major_version"], ver["minor_version"], ver["build_version"])


def collect():
    entries = []
    entries.append((os.path.join(HERE, "manifest"), "manifest", 0o644))
    entries.append((os.path.join(HERE, "source", "main.brs"), "source/main.brs", 0o644))
    for n in ("PrivacyScene.xml", "PrivacyScene.brs", "PrivacyTask.xml", "PrivacyTask.brs"):
        entries.append((os.path.join(HERE, "components", n), "components/" + n, 0o644))
    imgs = os.path.join(HERE, "images")
    for n in sorted(os.listdir(imgs)):
        if n.endswith(".png"):
            entries.append((os.path.join(imgs, n), "images/" + n, 0o644))
    entries.append((ROOT_SCRIPT, "data/privacy.sh", 0o644))
    for src, arc, _ in entries:
        if not os.path.isfile(src):
            raise SystemExit("arquivo ausente: %s (%s)" % (src, arc))
    return entries


def build(out):
    entries = collect()
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for src, arc, mode in entries:
            data = open(src, "rb").read()
            zi = zipfile.ZipInfo(arc, date_time=(2026, 12, 22, 18, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.create_system = 3
            zi.external_attr = ((0o100000 | mode) << 16)
            zf.writestr(zi, data)
    raw = open(out, "rb").read()
    md5 = hashlib.md5(raw).hexdigest()
    sha = hashlib.sha256(raw).hexdigest()
    print("ok %s %d bytes md5=%s sha256=%s version=%s (%d arquivos)" % (
        out, len(raw), md5, sha, manifest_version(), len(entries)))
    return md5, sha, len(raw)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=DEFAULT_OUT)
    a = ap.parse_args()
    build(a.out)


if __name__ == "__main__":
    main()
