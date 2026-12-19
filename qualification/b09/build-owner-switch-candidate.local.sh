#!/usr/bin/env bash
# Local only. Produces an UNsigned candidate. This does not access a signing key or deploy.
set -euo pipefail
: "${ANDROID_JAR:?Path to approved Android API 35 android.jar}"
: "${ANDROID_BUILD_TOOLS:?Path to Android Build Tools 35}"
: "${ECJ_JAR:?Path to Eclipse Java Compiler jar}"
: "${OUT_APK:?Absolute output path for the unsigned APK}"
repo=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work"/{sources,classes,dex}
shared="$repo/qualification/b01/android"
overlay="$repo/qualification/b09/owner-android"
cp "$shared"/{ProtectedControlState,ProtectedControlPresentation,ProtectedWorkAuthority,LanFixSource,EphemeralFixQueue,PeriodicPlan,SingleFixGate}.java "$work/sources/"
cp "$overlay"/*.java "$work/sources/"
python - "$work/sources" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])
for name in ('AccountPhoneHandoff.java','ProtectedTransport.java'):
 p=root/name
 text=p.read_text()
 assert 'https://scc-b09-online-field-staging.onrender.com' in text
 text=text.replace('https://scc-b09-online-field-staging.onrender.com','https://smartcarconnect-platform.onrender.com')
 text=text.replace('https://scc-b09-integrated-web-staging.vercel.app','https://smartcarconnect-platform.vercel.app')
 text=text.replace('/b09/phone-return','/b09/owner-return')
 p.write_text(text)
PY
java -jar "$ECJ_JAR" -proc:none -source 1.8 -target 1.8 -encoding UTF-8 \
 -bootclasspath "$ANDROID_JAR:$ANDROID_BUILD_TOOLS/core-lambda-stubs.jar" -d "$work/classes" "$work"/sources/*.java
python - "$work" <<'PY'
from pathlib import Path
import sys,zipfile
root=Path(sys.argv[1])
classes=root/'classes'
with zipfile.ZipFile(root/'classes.jar','w') as z:
 for p in sorted(classes.rglob('*.class')): z.write(p,str(p.relative_to(classes)))
PY
"$ANDROID_BUILD_TOOLS/d8" --min-api 29 --lib "$ANDROID_JAR" --output "$work/dex" "$work/classes.jar"
cp "$overlay/AndroidManifest.switch-dev.xml" "$work/AndroidManifest.xml"
"$ANDROID_BUILD_TOOLS/aapt2" link -I "$ANDROID_JAR" --manifest "$work/AndroidManifest.xml" -o "$work/unaligned.apk"
python - "$work" <<'PY'
from pathlib import Path
import sys,zipfile
p=Path(sys.argv[1])
with zipfile.ZipFile(p/'unaligned.apk','a') as z:
 z.write(p/'dex/classes.dex','classes.dex',compress_type=zipfile.ZIP_DEFLATED)
PY
"$ANDROID_BUILD_TOOLS/zipalign" -f 4 "$work/unaligned.apk" "$OUT_APK"
"$ANDROID_BUILD_TOOLS/zipalign" -c 4 "$OUT_APK"
"$ANDROID_BUILD_TOOLS/aapt2" dump badging "$OUT_APK" | head -12
sha256sum "$OUT_APK"
