# Keep VHS pinned: v0.12.0 has exited successfully without writing a GIF.
FROM ghcr.io/charmbracelet/vhs:v0.11.0 AS base

FROM base AS kiri-build

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git build-essential pkg-config libssl-dev \
    && rm -rf /var/lib/apt/lists/*

ARG RUST_VERSION=1.100.0
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain "${RUST_VERSION}"
ENV PATH="/root/.cargo/bin:${PATH}"
# kiri has no published release yet. This revision speaks protocol VERSION=1.
ARG KIRI_REV=e84fb39b689df34d25edf2829afb18971d68c067
RUN git init /tmp/kiri && git -C /tmp/kiri fetch --depth=1 https://github.com/yukimemi/kiri.git "${KIRI_REV}" \
    && git -C /tmp/kiri checkout --detach FETCH_HEAD \
    && cargo +${RUST_VERSION} install --path /tmp/kiri/crates/kiri-cli --locked --root /usr/local

FROM base

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git unzip fontconfig openssl \
    && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8

ARG NVIM_VERSION=v0.11.4
RUN curl -fsSL --retry 5 "https://github.com/neovim/neovim/releases/download/${NVIM_VERSION}/nvim-linux-x86_64.tar.gz" \
        | tar -xz -C /opt \
    && ln -s /opt/nvim-linux-x86_64/bin/nvim /usr/local/bin/nvim

ARG PLEMOLJP_VERSION=v3.0.0
RUN curl -fsSL --retry 5 -o /tmp/plemoljp.zip \
        "https://github.com/yuru7/PlemolJP/releases/download/${PLEMOLJP_VERSION}/PlemolJP_NF_${PLEMOLJP_VERSION}.zip" \
    && mkdir -p /usr/share/fonts/truetype/plemoljp \
    && unzip -j /tmp/plemoljp.zip '*.ttf' -d /usr/share/fonts/truetype/plemoljp \
    && fc-cache -f && rm /tmp/plemoljp.zip \
    && fc-match -f '%{family}\n' 'PlemolJP Console NF' | grep -F 'PlemolJP Console NF'

COPY --from=kiri-build /usr/local/bin/kiri /usr/local/bin/kiri

WORKDIR /out
