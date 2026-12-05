#!/bin/sh
## Entrypoint script for FoundryVTT

FOUNDRYVTT_DATA_PATH=${FOUNDRYVTT_DATA_PATH:=/data/foundryvtt}
FOUNDRYVTT_LISTEN_PORT=${FOUNDRYVTT_LISTEN_PORT:=8080}
FOUNDRYVTT_INSTALL_PATH=${FOUNDRYVTT_INSTALL_PATH:=/usr/src/app/foundryvtt}

echo "THIS CONTAINERIZATION PROJECT IS NOT AFFILIATED WITH FoundryVTT.com and DOES NOT CONTAIN FoundryVTT ITSELF!"

## Hash of the download URL of the current installation. Only the hash is
## stored, because the URL is tied to a license.
URL_HASH_FILE="${FOUNDRYVTT_INSTALL_PATH}/.foundryvtt-containerized-url.sha256"
url_hash () {
  printf '%s' "$FOUNDRYVTT_DOWNLOAD_URL" | sha256sum | cut -d' ' -f1
}

## install_foundryvtt will install FoundryVTT from a timed download URL
## obtained from FoundryVTT.com and provided through ENV $FOUNDRYVTT_DOWNLOAD_URL.
## An existing installation is only replaced once the new download is complete.
## The URL is tied to a license, so it is never printed.
install_foundryvtt () {
  echo "Installing FoundryVTT from the timed download URL..."
  zip=$(mktemp)
  if ! wget -q -O "$zip" "$FOUNDRYVTT_DOWNLOAD_URL" || ! unzip -tq "$zip" > /dev/null 2>&1; then
    echo "ERROR: Unable to download FoundryVTT! Keeping the existing installation, if any."
    rm -f "$zip"
    return
  fi
  # Only wipe a directory that holds FoundryVTT, never an arbitrary one
  if [ -f "${FOUNDRYVTT_INSTALL_PATH}/main.js" ]; then
    echo "Removing the previous FoundryVTT installation..."
    find "$FOUNDRYVTT_INSTALL_PATH" -mindepth 1 -delete
  fi
  if unzip -o -q "$zip" -d "$FOUNDRYVTT_INSTALL_PATH"; then
    url_hash > "$URL_HASH_FILE"
  fi
  rm -f "$zip"
}

## apply_foundryvtt_options merges the JSON object in $FOUNDRYVTT_OPTIONS into
## FoundryVTT's options.json, e.g. {"proxySSL":true,"proxyPort":443}. FoundryVTT
## reads most of these only from that file, so they are applied on every start.
apply_foundryvtt_options () {
  if [ -z "$FOUNDRYVTT_OPTIONS" ]; then
    return
  fi
  mkdir -p "${FOUNDRYVTT_DATA_PATH}/Config"
  # Write to a temporary file first, so a failure never leaves a broken options.json
  if ! node -e '
    const fs = require("fs"), file = process.argv[1];
    const options = JSON.parse(process.env.FOUNDRYVTT_OPTIONS);
    if (options === null || typeof options !== "object" || Array.isArray(options)) {
      throw new Error("FOUNDRYVTT_OPTIONS must be a JSON object");
    }
    const current = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};
    fs.writeFileSync(file + ".tmp", JSON.stringify({ ...current, ...options }, null, 2));
    fs.renameSync(file + ".tmp", file);
    console.log("Applied FOUNDRYVTT_OPTIONS to " + file + ": " + Object.keys(options).join(", "));
  ' "${FOUNDRYVTT_DATA_PATH}/Config/options.json"; then
    echo "ERROR: Unable to apply \$FOUNDRYVTT_OPTIONS. It must be a JSON object, e.g. {\"proxySSL\":true,\"proxyPort\":443}."
    exit 1
  fi
}

start_foundryvtt () {
  echo "-------------------"
  echo "Starting FoundryVTT"
  echo "-------------------"
  exec node "${FOUNDRYVTT_INSTALL_PATH}/main.js" --dataPath="$FOUNDRYVTT_DATA_PATH" --noupnp --port="$FOUNDRYVTT_LISTEN_PORT"
}

main () {
  ## Data dir exists?
  if [ ! -d "$FOUNDRYVTT_DATA_PATH" ]; then
    echo "WARNING: ${FOUNDRYVTT_DATA_PATH} does not exist. Creating directory, but your data will most likely not be persisted."
    echo "Set \$FOUNDRYVTT_DATA_PATH to a directory that is a mounted volume."
    mkdir -p "$FOUNDRYVTT_DATA_PATH"
  fi

  if [ ! -d "$FOUNDRYVTT_INSTALL_PATH" ]; then
    echo "WARNING: ${FOUNDRYVTT_INSTALL_PATH} does not exist. Creating directory, but the installation will most likely not be persisted."
    echo "Set \$FOUNDRYVTT_INSTALL_PATH to a directory that is a mounted volume."
    mkdir -p "$FOUNDRYVTT_INSTALL_PATH"
  fi

  ## (Re)install when a download URL is set that was not installed yet,
  ## e.g. for updates FoundryVTT can not install itself.
  if [ -n "$FOUNDRYVTT_DOWNLOAD_URL" ] && [ "$(url_hash)" != "$(cat "$URL_HASH_FILE" 2>/dev/null)" ]; then
    install_foundryvtt
  fi

  if [ ! -f "${FOUNDRYVTT_INSTALL_PATH}/main.js" ]; then
    # Installation did not succeed, display instructions website instead.
    echo "ERROR: FoundryVTT installation failed! Starting webserver to provide instructions."
    exec darkhttpd /usr/src/app/foundry-instructions/ --port "$FOUNDRYVTT_LISTEN_PORT"
  fi
  echo "FoundryVTT found in ${FOUNDRYVTT_INSTALL_PATH}"
  apply_foundryvtt_options
  start_foundryvtt
}

main
