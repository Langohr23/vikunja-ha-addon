FROM debian:bookworm-slim

USER root

# Install dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    curl \
    jq \
    tini \
    && rm -rf /var/lib/apt/lists/*

# Install ttyd (static binary for x86_64 / aarch64; not in Debian bookworm apt)
RUN ARCH="$(uname -m)" \
    && case "$ARCH" in \
        x86_64)  TTYD_SHA256="8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55" ;; \
        aarch64) TTYD_SHA256="b38acadd89d1d396a0f5649aa52c539edbad07f4bc7348b27b4f4b7219dd4165" ;; \
        *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL "https://github.com/tsl0922/ttyd/releases/download/1.7.7/ttyd.${ARCH}" -o /usr/local/bin/ttyd \
    && echo "${TTYD_SHA256}  /usr/local/bin/ttyd" | sha256sum -c - \
    && chmod 0755 /usr/local/bin/ttyd

# Install Google Antigravity CLI (agy) into a root-owned, read-only system path
ARG AGY_VERSION=1.5.23
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash -s -- --dir /usr/local/bin \
    && rm -rf /root/.cache/antigravity \
    && chmod 0755 /usr/local/bin/agy \
    && /usr/local/bin/agy --version

# Default unprivileged runtime user (can be overridden via puid/pgid options)
RUN groupadd --gid 1000 agy \
    && useradd --uid 1000 --gid 1000 --home-dir /data/home --no-create-home --shell /bin/bash agy

ENV PATH="/usr/local/bin:/usr/bin:/bin"

COPY start.sh /app/start.sh
COPY web-terminal.sh /app/web-terminal.sh
RUN chmod 0755 /app/start.sh /app/web-terminal.sh

ENTRYPOINT ["/usr/bin/tini", "--", "/app/start.sh"]
