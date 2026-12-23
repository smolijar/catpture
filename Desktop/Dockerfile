FROM debian:bookworm-slim
# The 12.2 POSIX MinGW runtime matches wxWidgets' prebuilt x64 libraries.
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl g++ pkg-config libwxgtk3.2-dev libgtk-3-dev libportal-dev libx11-dev \
    g++-mingw-w64-x86-64-posix nsis p7zip-full squashfs-tools patchelf python3 file \
    xvfb xauth xdotool xclip dbus-x11 fonts-dejavu-core librsvg2-common shared-mime-info ffmpeg \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /work
