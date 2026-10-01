"""Check what is actually inside a built APK.

A Flutter release build can succeed, produce a correctly sized APK that
launches fine, and contain Dart code from several edits ago. It has happened
twice on this project. The only reliable check is to look for your own strings
inside the compiled snapshot, which is what this does.

    py tool/check_apk.py build/app/outputs/flutter-apk/app-public-release.apk
"""
import sys, zipfile, hashlib, os

# Strings that must be present, one per feature that has shipped.
#
# Pick them from screens a student actually reaches. A string only reachable
# from deleted code is tree-shaken out of the snapshot, and then this reports
# a stale build when the build was fine — which is worse than no check.
EXPECT = [
    'What has been sent',    # the privacy screen
    'Daily study time',      # the study plan
    'Send it to your AI',    # the flow the whole app is built around
    'Split every',           # settings
]
# Permissions that must NOT be there: Play Protect blocks a sideloaded app
# carrying either, and a classmate simply cannot install it.
FORBIDDEN_PERMS = [
    'android.permission.REQUEST_INSTALL_PACKAGES',
    'android.permission.BIND_NOTIFICATION_LISTENER_SERVICE',
]

def main(path):
    if not os.path.exists(path):
        print(f"no such file: {path}"); return 1

    z = zipfile.ZipFile(path)
    blob = b''
    for e in z.infolist():
        if e.filename.endswith('libapp.so') or e.filename.endswith('kernel_blob.bin'):
            blob += z.read(e.filename)

    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for c in iter(lambda: f.read(1 << 20), b''):
            h.update(c)

    print(f"{os.path.getsize(path):,} bytes   sha256 {h.hexdigest()[:24]}…")
    ok = True
    for s in EXPECT:
        there = s.encode() in blob
        ok &= there
        print(f"  {'found  ' if there else 'MISSING'}  {s}")

    manifest = z.read('AndroidManifest.xml')
    for p in FORBIDDEN_PERMS:
        # Binary XML keeps the string, so a plain search is enough to catch it.
        bad = p.encode('utf-16-le') in manifest or p.encode() in manifest
        ok &= not bad
        print(f"  {'PRESENT' if bad else 'absent '}  {p}")

    print("\nOK to ship." if ok else "\nDo NOT ship this build.")
    return 0 if ok else 1

if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else ''))
