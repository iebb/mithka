#!/bin/sh
set -eu

# Direct APK builds can open downloaded updates through Android's package
# installer. Google Play builds update through Play and must not request the
# restricted REQUEST_INSTALL_PACKAGES permission.
manifest="${1:-android/app/src/main/AndroidManifest.xml}"
permission="android.permission.REQUEST_INSTALL_PACKAGES"

if ! grep -q "$permission" "$manifest"; then
  echo "error: expected $permission in $manifest" >&2
  exit 1
fi

sed -i.bak "/$permission/d" "$manifest"
rm -f "${manifest}.bak"

if grep -q "$permission" "$manifest"; then
  echo "error: failed to remove $permission from $manifest" >&2
  exit 1
fi

echo "Removed direct APK install permission from the Google Play manifest"

# The in-app push keep-alive runs as a remoteMessaging foreground service.
# Play admits that type only for cross-device message handoff, and its
# foreground-service declaration rejects the upload without it; Play builds
# receive push through FCM and hide the in-app mode (kPushKeepAliveAvailable).
keepalive_permission="android.permission.FOREGROUND_SERVICE_REMOTE_MESSAGING"
keepalive_service='android:name=".PushKeepAliveService"'

if ! grep -q "$keepalive_permission" "$manifest" ||
  ! grep -q "$keepalive_service" "$manifest"; then
  echo "error: expected the push keep-alive service in $manifest" >&2
  exit 1
fi

sed -i.bak "/$keepalive_permission/d" "$manifest"
rm -f "${manifest}.bak"
perl -0pi -e 's{\n[ \t]*<service\s+android:name="\.PushKeepAliveService"[^>]*/>}{}' "$manifest"

if grep -q "$keepalive_permission" "$manifest" ||
  grep -q "$keepalive_service" "$manifest" ||
  grep -q 'foregroundServiceType="remoteMessaging"' "$manifest"; then
  echo "error: failed to remove the push keep-alive service from $manifest" >&2
  exit 1
fi

echo "Removed the push keep-alive foreground service from the Google Play manifest"
