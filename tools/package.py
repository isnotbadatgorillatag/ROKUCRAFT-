#!/usr/bin/env python3
"""
Builds out/rokucraft.zip (a sideloadable Roku channel package).

  python tools/package.py                 # lint + zip
  python tools/package.py --install 192.168.1.50 --password YOURDEVPASS
                                          # also sideload to the TV (Developer Mode)
"""
import argparse, os, subprocess, sys, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ROKU = os.path.join(ROOT, "roku")
OUT = os.path.join(ROOT, "out")

def build():
    if not os.path.exists(os.path.join(ROKU, "data", "config_registries.bin")):
        subprocess.check_call([sys.executable, os.path.join(HERE, "gen_data.py")])
    rc = subprocess.call([sys.executable, os.path.join(HERE, "brs_lint.py"), ROKU])
    if rc != 0:
        sys.exit("lint failed; not packaging")
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "rokucraft.zip")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for base, _, files in os.walk(ROKU):
            for fn in sorted(files):
                full = os.path.join(base, fn)
                arc = os.path.relpath(full, ROKU).replace(os.sep, "/")
                z.write(full, arc)
    print(f"wrote {path} ({os.path.getsize(path)} bytes)")
    return path

def install(zip_path, ip, password):
    """Uploads to the Roku developer installer (HTTP digest auth, user rokudev)."""
    try:
        import requests
        from requests.auth import HTTPDigestAuth
    except ImportError:
        sys.exit("pip install requests  (or upload out/rokucraft.zip at http://%s in a browser)" % ip)
    with open(zip_path, "rb") as f:
        r = requests.post(f"http://{ip}/plugin_install", auth=HTTPDigestAuth("rokudev", password),
                          files={"archive": ("rokucraft.zip", f, "application/zip")},
                          data={"mysubmit": "Install"}, timeout=120)
    ok = r.status_code == 200 and ("Install Success" in r.text or "Identical to previous" in r.text)
    print("install:", r.status_code, "OK" if ok else r.text[:400])

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--install", metavar="TV_IP")
    ap.add_argument("--password", default=os.environ.get("ROKU_DEV_PASSWORD", ""))
    a = ap.parse_args()
    z = build()
    if a.install:
        if not a.password:
            sys.exit("--password (or ROKU_DEV_PASSWORD) is required to install")
        install(z, a.install, a.password)
