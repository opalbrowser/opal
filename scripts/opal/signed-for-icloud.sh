#!/bin/bash
# Is this app signed for iCloud? Every release is (AGENTS.md), and
# scripts/opal/release.sh asks here about the app it built before Apple
# sees it.
#
#   scripts/opal/signed-for-icloud.sh build/Opal.app
#
# Yes means what the app itself checks when it runs
# (ICloudProvisioning.validate, Sources/Opal/ICloudTransport.swift): the
# provisioning profile inside it, Opal's CloudKit container, the push
# entitlement CloudKit tells a Mac of changes with, and the app id the
# profile was made for. A release must also be signed for CloudKit's
# Production environment: one signed for Development would sync into a
# database no other copy reads. And the profile has to stand behind the
# keys, or macOS will not open the app: still good, made for this app id,
# granting each key, and naming the certificate the app is signed with (a
# bundle signed ad hoc has no certificate to compare).
# docs/ICLOUD-PROVISIONING.md has the rest.
#
# Exit 0 and one line when it is; exit 1 and what is missing when it isn't.
# Only the names of keys are printed, never the team or the certificate.
set -euo pipefail
APP="${1:?usage: scripts/opal/signed-for-icloud.sh APP}"
python3 -I - "$APP" <<'PY'
import datetime, os, plistlib, subprocess, sys, tempfile

app = sys.argv[1]
missing = []

def run(*arguments):
    return subprocess.run(arguments, capture_output=True)

def plist(raw, end=None):
    start = raw.find(b"<?xml")
    stop = raw.find(end) + len(end) if end and raw.find(end) >= 0 else len(raw)
    try:
        read = plistlib.loads(raw[start:stop]) if start >= 0 else None
    except Exception:
        read = None
    return read if isinstance(read, dict) else None

# Not --strict: the disk image's layout leaves a Finder attribute on the
# app's folder, which --strict calls detritus though the seal holds and
# macOS opens the app. scripts/opal/release.sh checks the build strictly
# before the image is made.
if run("codesign", "--verify", app).returncode != 0:
    missing.append("its signature does not verify (codesign --verify)")
have = plist(run("codesign", "-d", "--entitlements", "-", "--xml", app).stdout) or {}

def words(key):
    # As the app reads them: a list of words, or nothing.
    value = have.get(key)
    return value if isinstance(value, list) and all(isinstance(word, str) for word in value) else []

CONTAINERS = "com.apple.developer.icloud-container-identifiers"
SERVICES = "com.apple.developer.icloud-services"
ENVIRONMENT = "com.apple.developer.icloud-container-environment"
PUSH = "com.apple.developer.aps-environment"
TEAM = "com.apple.developer.team-identifier"
APP_ID = "com.apple.application-identifier"

if "iCloud.app.opal.browser" not in words(CONTAINERS):
    missing.append(CONTAINERS + " does not name iCloud.app.opal.browser")
if "CloudKit" not in words(SERVICES):
    missing.append(SERVICES + " does not name CloudKit")
if have.get(ENVIRONMENT) != "Production":
    missing.append(ENVIRONMENT + " is not Production")
if have.get(PUSH, have.get("aps-environment")) != "production":
    missing.append(PUSH + " is not production")
team = have.get(TEAM)
if not isinstance(team, str) or not team or "*" in team:
    missing.append("no " + TEAM)
elif have.get(APP_ID) != team + ".app.opal.browser":
    missing.append(APP_ID + " is not the team and app.opal.browser")

inside = os.path.join(app, "Contents", "embedded.provisionprofile")
if not os.path.isfile(inside):
    missing.append("no Contents/embedded.provisionprofile")
else:
    # The profile's plist lies in its signed envelope as it is (build.sh
    # reads it the same way, with no keychain).
    profile = plist(open(inside, "rb").read(), b"</plist>")
    if profile is None:
        missing.append("Contents/embedded.provisionprofile cannot be read")
    else:
        expires = profile.get("ExpirationDate")
        now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
        if not isinstance(expires, datetime.datetime) or expires <= now:
            missing.append("the profile inside it has expired")
        granted = profile.get("Entitlements")
        granted = granted if isinstance(granted, dict) else {}
        if granted.get(APP_ID) != have.get(APP_ID):
            missing.append("the profile inside it was made for another app id")
        for key in (CONTAINERS, SERVICES, ENVIRONMENT, PUSH):
            asked = have.get(key)
            if asked is None:
                continue
            allowed = granted.get(key)
            allowed = allowed if isinstance(allowed, list) else [] if allowed is None else [allowed]
            if not all(word in allowed or "*" in allowed for word in (asked if isinstance(asked, list) else [asked])):
                missing.append("the profile inside it does not grant " + key)
        with tempfile.TemporaryDirectory() as folder:
            run("codesign", "-d", "--extract-certificates=" + os.path.join(folder, "c"), app)
            leaf = os.path.join(folder, "c0")
            if os.path.isfile(leaf):
                named = [bytes(one) for one in profile.get("DeveloperCertificates") or []]
                if open(leaf, "rb").read() not in named:
                    missing.append("it is not signed with a certificate the profile inside it names")

if missing:
    print(f"{app} is not signed for iCloud:", file=sys.stderr)
    for line in missing:
        print("  " + line, file=sys.stderr)
    sys.exit(1)
print(f"{app}: signed for iCloud (Production)")
PY
