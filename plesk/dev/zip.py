"""Packs a folder into a zip with fixed dates and modes: the same sources always give the same file."""
import os
import sys
import zipfile

src, out = sys.argv[1], sys.argv[2]
if os.path.exists(out):
    os.remove(out)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(src):
        dirs.sort()
        for name in sorted(files):
            if name == ".DS_Store" or name.startswith("._"):
                continue
            path = os.path.join(root, name)
            arc = os.path.relpath(path, src)
            info = zipfile.ZipInfo(arc, date_time=(2026, 1, 1, 0, 0, 0))
            # Plesk installs sbin files as 0755 root:root whatever the zip says; see sbin/infrafence-panel.
            info.external_attr = (0o100000 | (0o755 if arc.startswith("sbin/") else 0o644)) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(path, "rb") as f:
                z.writestr(info, f.read())
print(out, os.path.getsize(out), "bytes")
