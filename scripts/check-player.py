"""Check the resolved package graph and any supplied release bundles."""
import json
from pathlib import Path
import re
import sys
import zipfile

packages = json.loads(Path(".dart_tool/package_config.json").read_text())["packages"]
names = {package["name"] for package in packages}
retired = {"cineplay_fvp", "fvp", "mdk", "fc_native_video_thumbnail", "f_videoplayer", "mithka_player"}
required = {"cineplay", "cineplay_codecs", "cineplay_pip", "cineplay_linux", "mithka_sticker"}
if names & retired or not required <= names:
    sys.exit("Unexpected video player dependencies")

legacy = re.compile(r"^(?:lib)?(?:mdk|fvp|cineplay_fvp|f_videoplayer)(?:[-_.]|$)", re.I)
for arg in sys.argv[1:]:
    bundle = Path(arg)
    if bundle.is_dir():
        files = [p.relative_to(bundle).as_posix() for p in bundle.rglob("*")]
    else:
        with zipfile.ZipFile(bundle) as archive:
            files = archive.namelist()
    if any(legacy.match(part) for name in files for part in name.split("/")):
        sys.exit(f"Unexpected legacy media runtime in {bundle}")
    if not any("mithka_sticker" in Path(name).name for name in files):
        sys.exit(f"Missing sticker decoder in {bundle}")
    if not any("cineplay_codecs" in Path(name).name for name in files):
        sys.exit(f"Missing software playback decoder in {bundle}")
