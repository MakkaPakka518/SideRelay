#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
workspace="${1:?Pass an absolute build directory}"
[[ "$workspace" == /* ]]
mkdir -p "$workspace"
workspace="$(cd "$workspace" && pwd -P)"
output="$workspace/SideRelayCompanion.ipa"
test ! -e "$output"

# This revision is also used to build the configured iPhone companion.
commit=b7cfda60c39933a94d616f2a358ac2e48fd4e5cd
cd "$repo"
SIDERELAY_COMPANION_UNSIGNED=1 bash Compagnon/construire.sh "$commit" "$workspace"
app="$workspace/SideRelay.xcarchive/Products/Applications/LiveContainer.app"
cp LICENSE "$app/SideRelay-LICENSE.txt"
python3 -B - "$app" "$output" "$commit" <<'PY'
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZipFile
import plistlib
import sys

from Interface.CompagnonIPA import BUNDLE_ID, SIDERELAY_IOS_VERSION
from Interface.InspectionIPA import package_build

app, output = map(Path, sys.argv[1:3])
revision = sys.argv[3]
metadata = app / "Info.plist"
info = plistlib.loads(metadata.read_bytes())
if (info.get("CFBundleIdentifier") != BUNDLE_ID or info.get("CFBundleDisplayName") != "SideRelay"
        or revision[:7] not in info.get("LCVersionInfo", "")):
    raise SystemExit("Unexpected companion build identity.")
if "SideRelayConnection" in info or (app / "embedded.mobileprovision").exists():
    raise SystemExit("The distribution bundle must be generic and unprovisioned.")

info["SideRelayVersion"] = SIDERELAY_IOS_VERSION
metadata.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
with NamedTemporaryFile(dir=output.parent, delete=False) as archive:
    temporary = Path(archive.name)
    try:
        package_build(app, archive)
        archive.flush()
        with ZipFile(temporary) as ipa:
            if ipa.testzip():
                raise SystemExit("The companion IPA failed its ZIP integrity check.")
        temporary.replace(output)
    finally:
        temporary.unlink(missing_ok=True)
print(output)
PY
