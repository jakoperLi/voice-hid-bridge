#!/usr/bin/env bash
set -euo pipefail

pids=()
cleanup() {
  if ((${#pids[@]})); then
    kill "${pids[@]}" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 0' INT TERM

Xvfb "$DISPLAY" -screen 0 1080x680x24 -nolisten tcp -noreset &
pids+=("$!")
ready=false
for ((attempt=0; attempt<50; ++attempt)); do
  if xdotool getdisplaygeometry >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep .1
done
if [[ "$ready" != true ]]; then
  echo "The lab display could not start." >&2
  exit 1
fi

# VNC is reachable only inside this container. Publish only the browser port.
x11vnc -display "$DISPLAY" -localhost -rfbport 5900 -nopw -forever -noremote \
  -nosel -quiet &
pids+=("$!")
/usr/bin/python3 /opt/etx-lab/lab.py &
pids+=("$!")
websockify --web=/usr/share/novnc 0.0.0.0:6080 127.0.0.1:5900 &
pids+=("$!")
wait -n "${pids[@]}"
