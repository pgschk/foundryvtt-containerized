#!/bin/bash

# Tests that the entrypoint (re)installs FoundryVTT whenever $FOUNDRYVTT_DOWNLOAD_URL
# changes, and keeps the existing installation when the download fails.
# Fake FoundryVTT zips are served by darkhttpd inside the container, node is stubbed.
#
# error-codes:
# - 127: Docker not found
# - 1: Test failed

OK_STRING="\e[42m[OK]\e[0m"
FAIL_STRING="\e[41m[FAIL]\e[0m"

set -e
if [ -z $(command -v docker) ]; then
  echo -e "${FAIL_STRING} Docker binary not found"
  exit 127
fi

SCRIPTPATH="$( cd -- "$(dirname "$0")" >/dev/null 2>&1 ; pwd -P )"
TEMPDIR=$(mktemp -d)
trap 'rm -Rf ${TEMPDIR}' EXIT

if [ -z ${FOUNDRYVTT_CONTAINERIZED_EXISTING_IMAGE} ]; then
  IMAGE_NAME=pgschk/foundryvtt-containerized:$(uuidgen)
  docker buildx build --load -t ${IMAGE_NAME} ${SCRIPTPATH}/../..
else
  IMAGE_NAME=${FOUNDRYVTT_CONTAINERIZED_EXISTING_IMAGE}
fi

# v1.zip holds old.txt, v2.zip holds new.txt, both hold main.js
python3 - "${TEMPDIR}" <<'EOF'
import sys, zipfile
for name, extra in (("v1", "old.txt"), ("v2", "new.txt")):
    with zipfile.ZipFile(f"{sys.argv[1]}/{name}.zip", "w") as z:
        z.writestr("main.js", "")
        z.writestr(extra, "")
EOF
chmod -R a+rX ${TEMPDIR}

if docker run --rm --user $UID --entrypoint sh -v ${TEMPDIR}:/zips:ro ${IMAGE_NAME} -c '
  set -e
  /usr/bin/darkhttpd /zips --addr 127.0.0.1 --port 9000 --daemon > /dev/null
  mkdir /tmp/bin
  printf "#!/bin/sh\necho NODE_STARTED\n" > /tmp/bin/node
  printf "#!/bin/sh\necho INSTRUCTIONS_STARTED\n" > /tmp/bin/darkhttpd
  chmod +x /tmp/bin/*
  export PATH=/tmp/bin:$PATH FOUNDRYVTT_INSTALL_PATH=/tmp/install FOUNDRYVTT_DATA_PATH=/tmp/data
  run () { FOUNDRYVTT_DOWNLOAD_URL="$1" /usr/src/app/entrypoint.sh 2>&1; }
  fail () { echo "FAILED: $1"; echo "$out"; exit 1; }
  URL=http://127.0.0.1:9000

  out=$(run "")
  echo "$out" | grep -q INSTRUCTIONS_STARTED || fail "no URL, no install: instructions expected"

  out=$(run $URL/v1.zip)
  echo "$out" | grep -q NODE_STARTED && [ -f /tmp/install/old.txt ] || fail "first install"

  out=$(run $URL/v1.zip)
  echo "$out" | grep -q Installing && fail "same URL must not reinstall"

  out=$(run $URL/v2.zip)
  [ -f /tmp/install/new.txt ] && [ ! -f /tmp/install/old.txt ] || fail "new URL must replace the installation"

  out=$(run $URL/missing.zip)
  echo "$out" | grep -q NODE_STARTED && [ -f /tmp/install/new.txt ] || fail "failed download must keep the installation"
  true
'; then
  echo -e "${OK_STRING} Reinstall on changed download URL works"
else
  echo -e "${FAIL_STRING} Reinstall test failed"
  exit 1
fi
