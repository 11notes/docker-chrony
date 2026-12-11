# ╔═════════════════════════════════════════════════════╗
# ║                       SETUP                         ║
# ╚═════════════════════════════════════════════════════╝
# GLOBAL
  ARG APP_UID=1000 \
      APP_GID=1000 \
      APP_GNUTLS_VERSION=0 \
      BUILD_ROOT="/chrony" \
      BUILD_BIN="/chrony/chronyd /chrony/chronyc"

# :: FOREIGN IMAGES
  FROM 11notes/distroless AS distroless
  FROM 11notes/util:bin AS util-bin

# ╔═════════════════════════════════════════════════════╗
# ║                       BUILD                         ║
# ╚═════════════════════════════════════════════════════╝
# GNUTLS
  FROM alpine AS gnu-tls
  COPY --from=util-bin / /
  ARG APP_GNUTLS_VERSION

  RUN set -ex; \
    apk add --no-cache \
      wget \
      tar \
      xz \
      pv \
      build-base \
      pkgconfig \
      gmp-dev \
      gmp-static \
      nettle-dev \
      nettle-static \
      libtasn1-dev \
      libunistring-dev \
      libunistring-static \
      libidn2-dev \
      libidn2-static \
      zlib-dev \
      zlib-static \
      zstd-dev \
      zstd-static \
      brotli-dev \
      brotli-static;

  RUN set -ex; \
    wget -q --show-progress --progress=bar:force https://www.gnupg.org/ftp/gcrypt/gnutls/v${APP_GNUTLS_VERSION%.*}/gnutls-${APP_GNUTLS_VERSION}.tar.xz; \
    wget -q --show-progress --progress=bar:force https://www.gnupg.org/ftp/gcrypt/gnutls/v${APP_GNUTLS_VERSION%.*}/gnutls-${APP_GNUTLS_VERSION}.tar.xz.sig; \
    pv gnutls-${APP_GNUTLS_VERSION}.tar.xz | tar xJ; \
    mv gnutls-${APP_GNUTLS_VERSION} /gnutls;

  RUN set -ex; \
    cd /gnutls; \
    CFLAGS="-std=gnu17 -O2" \
      ./configure \
        --prefix=/usr/local \
        --enable-static \
        --disable-shared \
        --without-p11-kit \
        --disable-guile \
        --disable-doc \
        --disable-tests \
        --disable-cxx \
        --disable-tools \
        --without-p11-kit \
        --without-tpm \
        --without-tpm2 \
        --without-brotli \
        --without-zstd \
        --without-idn \
        --with-included-unistring;

  RUN set -ex; \
    cd /gnutls; \
    make -s -j $(nproc); \
    make install;

  RUN set -ex; \
    APP_LIBTASN1_VERSION=$(curl -fsSL 'https://codeberg.org/api/v1/repos/libtasn1/libtasn1/tags?limit=50' | jq -r '[.[].name | select(test("^v[0-9]+\\.[0-9]+(\\.[0-9]+)?$"))] | sort_by(ltrimstr("v") | split(".") | map(tonumber)) | last | ltrimstr("v")'); \
    wget -q --show-progress --progress=bar:force https://ftp.gnu.org/gnu/libtasn1/libtasn1-${APP_LIBTASN1_VERSION}.tar.gz; \
    tar xzf libtasn1-${APP_LIBTASN1_VERSION}.tar.gz; \
    cd libtasn1-${APP_LIBTASN1_VERSION}; \
    ./configure --prefix=/usr/local --enable-static --disable-shared --disable-doc; \
    make -s -j $(nproc); \
    make install;

# CHRONY
  FROM alpine AS build
  COPY --from=util-bin / /
  COPY --from=gnu-tls /usr/local/ /usr/local/
  ARG TARGETPLATFORM \
      TARGETOS \
      TARGETARCH \
      TARGETVARIANT \
      APP_VERSION \
      APP_UID \
      BUILD_ROOT \
      BUILD_BIN

  RUN set -ex; \
    apk add --update --no-cache \
      musl-dev \
      git \
      clang \
      bison \
      linux-headers \
      pps-tools-dev \
      pkgconf \
      nettle-dev \
      nettle-static \
      gmp-dev \
      gmp-static \
      zlib-dev \
      zlib-static \
      upx \
      build-base;

  RUN set -ex; \
    MAJOR_MINOR=$(echo "${APP_VERSION}" | awk -F '.' '{print $1"."$2}'); \
    git clone https://gitlab.com/chrony/chrony.git -b ${MAJOR_MINOR};

  RUN set -ex; \
    for l in gnutls gmp atomic hogweed nettle tasn1 z; do \
      f=$(find /usr/lib /usr/local/lib /usr/lib/gcc -name "lib$l.a" 2>/dev/null | head -n1); \
      echo "$l: ${f:-MISSING}"; \
      [ -n "$f" ] || MISSING=1; \
    done; \
    [ -z "$MISSING" ] || exit 1;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    echo "${APP_VERSION}" > version.txt; \
    printf '#!/bin/sh\nexec pkg-config --static "$@"\n' > /usr/local/bin/pkg-config-static; \
    chmod +x /usr/local/bin/pkg-config-static; \
    PKG_CONFIG_PATH=/usr/local/lib/pkgconfig \
    PKG_CONFIG=pkg-config-static \
    LDFLAGS="-static" \
      ./configure \
        --with-user=docker \
        --chronyrundir=/run/chrony \
        --without-tomcrypt \
        --disable-readline \
        --without-editline \
        --without-seccomp \
        --without-libcap \
        --enable-scfilter \
        --enable-ntp-signd \
        --with-pidfile=/run/chrony/chrony.pid; \
    make -s -j $(nproc) LDFLAGS="-static";

  RUN set -ex; \
    mkdir -p /distroless/usr/local/bin; \
    for BIN in ${BUILD_BIN}; do \
      eleven distroless ${BIN}; \
    done;

# ╔═════════════════════════════════════════════════════╗
# ║                       IMAGE                         ║
# ╚═════════════════════════════════════════════════════╝
  # :: HEADER
  FROM scratch

  # :: default arguments
    ARG TARGETPLATFORM \
        TARGETOS \
        TARGETARCH \
        TARGETVARIANT \
        APP_IMAGE \
        APP_NAME \
        APP_VERSION \
        APP_ROOT \
        APP_UID \
        APP_GID \
        APP_NO_CACHE

  # :: default environment
    ENV APP_IMAGE=${APP_IMAGE} \
        APP_NAME=${APP_NAME} \
        APP_VERSION=${APP_VERSION} \
        APP_ROOT=${APP_ROOT}

  # :: multi-stage
    COPY --from=distroless / /
    COPY --from=build /distroless/ /
    COPY --chown=${APP_UID}:${APP_GID} ./rootfs /

# :: PERSISTENT DATA
  VOLUME ["${APP_ROOT}/etc"]

# :: HEALTH
  HEALTHCHECK --interval=5s --timeout=2s --start-interval=5s \
    CMD ["/usr/local/bin/chronyc", "tracking", ">", "/dev/null"]

# :: EXECUTE
  USER ${APP_UID}:${APP_GID}
  ENTRYPOINT ["/usr/local/bin/chronyd"]
  CMD ["-4", "-L", "0", "-f", "/chrony/etc/default.conf", "-d", "-u", "docker", "-U", "-x"]