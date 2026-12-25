#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
root="$PROJECT_DIR"
cd "$root"
out="$root/build/voice-test"
mkdir -p "$out"
bundle="${DUALKEY_VOICE_APP:-$(voice_app_bundle)}"
app="$bundle/Contents/MacOS/dualkey-voice"
if [[ ! -x "$app" ]]; then bash scripts/build-voice-mac.sh "$bundle"; fi
c++ -std=c++17 -Wall -Wextra -Werror tests/dualkey_voice_test.cpp -o "$out/firmware-sim"
"$out/firmware-sim"
xcrun swiftc -swift-version 5 -module-cache-path "$root/build/swift-voice-module-cache" \
  mac-app/dualkey-voice/Wire.swift tests/dualkey_lights_wire.swift -o "$out/lights-wire"
"$out/firmware-sim" --lights-fixture | "$out/lights-wire"
xcrun swiftc -swift-version 5 -module-cache-path "$root/build/swift-voice-module-cache" \
  mac-app/dualkey-voice/{Wire,Speech,PhraseDictation,OpenAITranscription,SpeechHints,SpeechPunctuation}.swift tests/speech-punctuation.swift -o "$out/speech-punctuation"
"$out/speech-punctuation"

first='中文 Scala 123'
second=' NoC Kalman / package [2]'
if [[ $# -eq 1 ]]; then first="$(cat "$1")"; fi
"$app" --frames 1 1 "$first" > "$out/first.frames"
"$app" --frames 2 1 "$second" > "$out/second.frames"
for mode in hold toggle; do
  "$out/firmware-sim" "$mode" "$out/first.frames" "$out/second.frames" > "$out/$mode.reports"
  python3 -c 'import json,sys; print(json.dumps({"text":sys.argv[1],"reports":[list(map(int,r.split())) for r in open(sys.argv[2])]}))' \
    "$first$second" "$out/$mode.reports" > "$out/$mode.json"
done
fast='中文输入测试：中英文123，Scala NoC RC32 [02] aA !! == （结束）。可以吗？'
"$app" --frames 1 1 "$fast" 3 > "$out/fast.frames"
"$out/firmware-sim" --typing-fixture "$out/fast.frames" > "$out/fast.reports"
if [[ "${DUALKEY_DOCKER:-0}" == 1 ]]; then
  "$out/firmware-sim" --erase-fixture > "$out/erase.reports"
  python3 -c 'import json,sys; print(json.dumps({"text":"12345","reports":[list(map(int,r.split())) for r in open(sys.argv[1])]}))' \
    "$out/erase.reports" > "$out/erase.json"
  python3 -c 'import json,sys; print(json.dumps({"text":sys.argv[1],"submit":False,"reports":[list(map(int,r.split())) for r in open(sys.argv[2])]}))' \
    "$fast" "$out/fast.reports" > "$out/fast.json"
  for fixture in hold:gtk toggle:vte erase:gtk-no-repeat fast:gtk fast:vte; do
    mode="${fixture%%:*}"
    target="${fixture#*:}"
    docker run --rm -i --network none --cap-drop=ALL --security-opt=no-new-privileges \
      --mount "type=bind,source=$root/lab/docker/voice-replay.py,target=/tmp/voice-replay.py,readonly" \
      --entrypoint /bin/bash "${DUALKEY_DOCKER_IMAGE:-dualkey-etx-lab:local}" -c '
        Xvfb "$DISPLAY" -screen 0 700x400x24 -nolisten tcp -noreset & xvfb_pid=$!
        trap '\''kill "$xvfb_pid" 2>/dev/null || true'\'' EXIT
        for i in {1..40}; do xdotool getdisplaygeometry >/dev/null 2>&1 && break; sleep .1; done
        /usr/bin/python3 /tmp/voice-replay.py "$1"
      ' voice-replay "$target" < "$out/$mode.json"
  done
fi
