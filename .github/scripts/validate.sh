#!/usr/bin/env bash
# The built plugins through the validators (the CI's build workflow, after the build):
#   - pluginval at strictness 5 on every VST3 (the JUCE ones and clap-wrapper's), GUI tests off;
#   - clap-validator on every CLAP;
#   - auval on every AudioUnit (macOS; installed into ~/Library/Audio/Plug-Ins/Components first).
# Usage: validate.sh <build dir>. Exits non-zero when any validator fails; each one's log is printed
# on failure.
set -uo pipefail

BUILD="$1"
TOOLS="$(mktemp -d)"
trap 'rm -rf "$TOOLS"' EXIT
PLUGINVAL_VERSION="v1.0.4"
CLAP_VALIDATOR_VERSION="0.4.1"
CLAP_VALIDATOR_BUILD="0.4.1-127-g152b982"

case "$(uname -s)" in
  Darwin) OS=macOS ;;
  Linux) OS=Linux ;;
  *) OS=Windows ;;
esac

fetch() { # url dest
  curl -fsSL --retry 3 -o "$2" "$1"
}

case "$OS" in
  macOS)
    fetch "https://github.com/Tracktion/pluginval/releases/download/$PLUGINVAL_VERSION/pluginval_macOS.zip" "$TOOLS/pv.zip"
    fetch "https://github.com/free-audio/clap-validator/releases/download/$CLAP_VALIDATOR_VERSION/clap-validator-$CLAP_VALIDATOR_BUILD-macos-universal.zip" "$TOOLS/cv.zip"
    ;;
  Linux)
    fetch "https://github.com/Tracktion/pluginval/releases/download/$PLUGINVAL_VERSION/pluginval_Linux.zip" "$TOOLS/pv.zip"
    fetch "https://github.com/free-audio/clap-validator/releases/download/$CLAP_VALIDATOR_VERSION/clap-validator-$CLAP_VALIDATOR_BUILD-ubuntu-22.04.zip" "$TOOLS/cv.zip"
    ;;
  Windows)
    fetch "https://github.com/Tracktion/pluginval/releases/download/$PLUGINVAL_VERSION/pluginval_Windows.zip" "$TOOLS/pv.zip"
    fetch "https://github.com/free-audio/clap-validator/releases/download/$CLAP_VALIDATOR_VERSION/clap-validator-$CLAP_VALIDATOR_BUILD-windows.zip" "$TOOLS/cv.zip"
    ;;
esac
(cd "$TOOLS" && unzip -q -o pv.zip && unzip -q -o cv.zip)
# The clap-validator archives hold a tarball or the binary, depending on the platform.
for archive in "$TOOLS"/*.tar.gz; do [ -f "$archive" ] && tar -xzf "$archive" -C "$TOOLS"; done
PLUGINVAL=$(find "$TOOLS" -type f \( -name pluginval -o -name pluginval.exe \) | head -1)
CLAP_VALIDATOR=$(find "$TOOLS" -type f \( -name clap-validator -o -name clap-validator.exe \) | head -1)
chmod +x "$PLUGINVAL" "$CLAP_VALIDATOR" 2>/dev/null || true
echo "pluginval: $PLUGINVAL"
echo "clap-validator: $CLAP_VALIDATOR"

# Windows: the plugins load anira's, tanh-lib's and the engines' DLLs from the build tree, which
# Windows finds on PATH only (the plugins are not self-contained yet: on macOS and Linux an rpath
# into the build tree finds them).
if [ "$OS" = Windows ]; then
  while IFS= read -r dir; do PATH="$dir:$PATH"; done < <(
    find "$BUILD" -name '*.dll' -not -path '*/CMakeFiles/*' -not -path '*.vst3/*' -not -name '*.clap' \
      -exec dirname {} \; | sort -u)
  export PATH
fi

# Headless Linux: pluginval's JUCE needs a display even with the GUI tests off.
RUN=()
if [ "$OS" = Linux ]; then RUN=(xvfb-run -a); fi

failed=0
report() { # name status log
  if [ "$2" -eq 0 ]; then
    echo "PASS $1"
  else
    echo "FAIL $1"
    echo "::group::$1"
    tail -n 80 "$3"
    echo "::endgroup::"
    failed=1
  fi
}

while IFS= read -r -d '' plugin; do
  log="$TOOLS/pv-$(basename "$plugin").log"
  ${RUN[@]+"${RUN[@]}"} "$PLUGINVAL" --strictness-level 5 --skip-gui-tests --timeout-ms 600000 --validate "$plugin" > "$log" 2>&1
  report "pluginval $plugin" $? "$log"
done < <(find "$BUILD" -name '*.vst3' -prune -not -path '*/CMakeFiles/*' -print0)

# The stateful LSTM's LiteRT export takes about 5 s to load, once per activate (models'
# models/stateful-lstm/export/README.md): the tests that activate it again and again exceed
# clap-validator's 45 s per test, so they are left out for it.
REACTIVATING='^(process-varying-.*|process-reset-reactivate|param-fuzz-.*|param-set-.*|transport-.*)$'
while IFS= read -r -d '' plugin; do
  log="$TOOLS/cv-$(basename "$plugin").log"
  filter=()
  case "$(basename "$plugin")" in
    "Stateful LSTM.clap") filter=(--exclude "$REACTIVATING") ;;
  esac
  ${RUN[@]+"${RUN[@]}"} "$CLAP_VALIDATOR" validate --only-failed --hide-output ${filter[@]+"${filter[@]}"} "$plugin" > "$log" 2>&1
  status=$?
  report "clap-validator $plugin" $status "$log"
  # Windows: the stack of a crash, one test in-process under the SDK's debugger.
  if [ "$status" -ne 0 ] && [ "$OS" = Windows ]; then
    CDB=$(ls "/c/Program Files (x86)/Windows Kits/10/Debuggers/x64/cdb.exe" 2>/dev/null | head -1)
    if [ -n "$CDB" ]; then
      echo "::group::crash stack: $plugin"
      "$CDB" -g -G -lines -c ".symfix;.reload;kn 40;q" \
        "$(cygpath -w "$CLAP_VALIDATOR")" validate --in-process -t '^state-invalid-random$' "$(cygpath -w "$plugin")" 2>&1 |
        grep -vE '^(\*|Symbol search|Executable search|ModLoad|\(.*\): (Unknown|Break))' | tail -n 60
      echo "::endgroup::"
    fi
  fi
done < <(find "$BUILD" -name '*.clap' -prune -not -path '*/CMakeFiles/*' -print0)

# VALIDATE_AU=0 skips auval (it installs into the user's Components folder: for CI runners).
if [ "$OS" = macOS ] && [ "${VALIDATE_AU:-1}" = 1 ]; then
  COMPONENTS="$HOME/Library/Audio/Plug-Ins/Components"
  mkdir -p "$COMPONENTS"
  # The JUCE and the clap-wrapper AU of an example share a bundle name: numbered copies.
  n=0
  while IFS= read -r -d '' plugin; do
    n=$((n + 1))
    cp -R "$plugin" "$COMPONENTS/$n-$(basename "$plugin")"
  done < <(find "$BUILD" -name '*.component' -prune -not -path '*/CMakeFiles/*' -print0)
  killall -9 AudioComponentRegistrar 2>/dev/null || true # rescan the installed components
  for plugin in "$COMPONENTS"/*.component; do
    plist="$plugin/Contents/Info.plist"
    codes=$(plutil -extract AudioComponents.0 json -o - "$plist" |
      python3 -c 'import json, sys; c = json.load(sys.stdin); print(c["type"], c["subtype"], c["manufacturer"])')
    log="$TOOLS/au-$(basename "$plugin").log"
    # shellcheck disable=SC2086 # the three codes
    auval -strict -v $codes > "$log" 2>&1
    report "auval $(basename "$plugin") ($codes)" $? "$log"
  done
fi

exit "$failed"
