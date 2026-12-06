FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        fonts-dejavu-core fonts-noto-cjk gir1.2-gtk-3.0 gir1.2-vte-2.91 \
        nano novnc python3-gi websockify x11vnc xdotool xvfb \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -m 1777 /tmp/.X11-unix \
    && useradd --create-home lab

ENV DISPLAY=:88 LANG=C.UTF-8 GTK_IM_MODULE=gtk-im-context-simple NO_AT_BRIDGE=1
WORKDIR /opt/etx-lab
COPY start.sh lab.py ./
USER lab
EXPOSE 6080
ENTRYPOINT ["/bin/bash", "/opt/etx-lab/start.sh"]
