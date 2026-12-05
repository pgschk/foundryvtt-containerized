#!/bin/bash

# Tests that the entrypoint merges $FOUNDRYVTT_OPTIONS into options.json,
# keeps all other keys, and refuses to start on invalid input.
# Starting FoundryVTT is stubbed; `node -e` runs the real node.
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

if [ -z ${FOUNDRYVTT_CONTAINERIZED_EXISTING_IMAGE} ]; then
  IMAGE_NAME=pgschk/foundryvtt-containerized:$(uuidgen)
  docker buildx build --load -t ${IMAGE_NAME} ${SCRIPTPATH}/../..
else
  IMAGE_NAME=${FOUNDRYVTT_CONTAINERIZED_EXISTING_IMAGE}
fi

if docker run --rm --user $UID --entrypoint sh ${IMAGE_NAME} -c '
  set -e
  mkdir /tmp/bin /tmp/install
  touch /tmp/install/main.js
  printf "#!/bin/sh\n[ \"\$1\" = -e ] && exec /usr/bin/node \"\$@\"\necho NODE_STARTED\n" > /tmp/bin/node
  chmod +x /tmp/bin/node
  export PATH=/tmp/bin:$PATH FOUNDRYVTT_INSTALL_PATH=/tmp/install FOUNDRYVTT_DATA_PATH=/tmp/data
  OPTIONS=/tmp/data/Config/options.json
  run () { FOUNDRYVTT_OPTIONS="$1" /usr/src/app/entrypoint.sh 2>&1; }
  fail () { echo "FAILED: $1"; echo "$out"; cat $OPTIONS 2>/dev/null; exit 1; }
  value () { node -e "console.log(JSON.stringify(require(\"$OPTIONS\")[process.argv[1]]))" "$1"; }

  out=$(run "")
  echo "$out" | grep -q NODE_STARTED && [ ! -f $OPTIONS ] || fail "unset: options.json must not be created"

  out=$(run "{\"proxySSL\":true,\"proxyPort\":443}")
  echo "$out" | grep -q NODE_STARTED && [ "$(value proxySSL)" = true ] && [ "$(value proxyPort)" = 443 ] || fail "new options.json"

  printf "{\"world\":\"my-world\",\"proxyPort\":8443}" > $OPTIONS
  out=$(run "{\"proxyPort\":443}")
  [ "$(value world)" = "\"my-world\"" ] && [ "$(value proxyPort)" = 443 ] || fail "merge must keep other keys"

  for bad in "not json" "[1]" "null" "\"text\""; do
    before=$(cat $OPTIONS)
    if out=$(run "$bad"); then fail "invalid input \"$bad\" must stop the container"; fi
    echo "$out" | grep -q NODE_STARTED && fail "invalid input \"$bad\" must not start FoundryVTT"
    [ "$(cat $OPTIONS)" = "$before" ] || fail "invalid input \"$bad\" changed options.json"
  done
  true
'; then
  echo -e "${OK_STRING} FOUNDRYVTT_OPTIONS is merged into options.json"
else
  echo -e "${FAIL_STRING} FOUNDRYVTT_OPTIONS test failed"
  exit 1
fi
