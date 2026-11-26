# Build machine for the engine. The LibreOffice source is not baked in: build.sh clones the pinned tag
# into /build, which is a volume, so a second build reuses the compiled files.
ARG BASE_IMAGE
FROM ${BASE_IMAGE}

ARG EMSDK_VERSION
ARG USER_ID=1000
ARG GROUP_ID=1000

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=UTC \
    EMSDK=/opt/emsdk \
    EM_CACHE=/opt/emsdk/.emscripten_cache \
    CCACHE_DIR=/ccache \
    CCACHE_MAXSIZE=8G \
    LANG=C.UTF-8

# Host tools LibreOffice needs to build (it compiles some helpers for the build machine itself).
RUN apt-get update && apt-get install -y --no-install-recommends \
      autoconf automake bison build-essential ca-certificates ccache cmake curl flex gawk gettext git gperf \
      libtool m4 make nasm ninja-build patch pkg-config python3 python3-dev python3-setuptools unzip wget \
      xsltproc xz-utils zip \
      libarchive-dev libcurl4-openssl-dev libfontconfig1-dev libfreetype6-dev libglib2.0-dev libharfbuzz-dev \
      libicu-dev libjpeg-dev liblcms2-dev libpng-dev libssl-dev libxml2-dev libxslt1-dev uuid-dev \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Ubuntu 24.04 ships a user with UID 1000; reuse or rename it so files in the volumes stay owned by one user.
RUN existing="$(getent passwd ${USER_ID} | cut -d: -f1)"; \
    if [ -n "$existing" ]; then usermod -l builder -d /home/builder -m "$existing"; \
    else (getent group ${GROUP_ID} || groupadd -g ${GROUP_ID} builder) && useradd -m -u ${USER_ID} -g ${GROUP_ID} builder; fi; \
    mkdir -p /opt/emsdk /build /output /ccache && chown ${USER_ID}:${GROUP_ID} /opt/emsdk /build /output /ccache

USER ${USER_ID}:${GROUP_ID}

WORKDIR /opt/emsdk
RUN git clone --depth 1 --branch ${EMSDK_VERSION} https://github.com/emscripten-core/emsdk.git . \
    && ./emsdk install ${EMSDK_VERSION} \
    && ./emsdk activate ${EMSDK_VERSION} \
    && . ./emsdk_env.sh && embuilder build sysroot libc libc++ libc++abi

COPY --chown=${USER_ID}:${GROUP_ID} engine.env /engine/engine.env
COPY --chown=${USER_ID}:${GROUP_ID} config/ /engine/config/
COPY --chown=${USER_ID}:${GROUP_ID} patches/ /engine/patches/
COPY --chown=${USER_ID}:${GROUP_ID} scripts/build.sh /engine/build.sh

WORKDIR /build
CMD ["bash", "/engine/build.sh"]
