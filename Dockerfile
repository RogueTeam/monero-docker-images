# Builds monerod and monero-wallet-rpc from a signed Monero release tag.
#   docker buildx build --build-arg MONERO_COMMIT=<commit> --target monerod .
# MONERO_COMMIT comes from the vendor/monero submodule (the only place the
# version is pinned). Nothing is compiled unless verify.sh accepts the tag.

# Official Debian 13 "trixie" slim image. The tag floats by the owner's choice:
# every build gets the newest one. The workflow resolves it to a digest once per
# run, uses that digest for all stages and records it in the Release.
# Debian, not Alpine: Monero's x86_64-linux-gnu target links against glibc and is
# what upstream builds and tests; Alpine uses musl, which Monero does not target.
ARG BASE=debian:trixie-slim

FROM ${BASE} AS build
# Each Debian image names, in comments in its debian.sources, the snapshot.debian.org
# archive it was made from. Install from that snapshot, so rebuilding from the
# same base digest installs the exact same compiler and tools and gives
# bit-for-bit identical binaries. The image's Signed-By key is kept, so apt
# still checks Debian's signatures. Stops if the file format ever changes.
RUN sed -i -E -e '/^# http:\/\/snapshot\.debian\.org\//{s/^# //;h;d;}' -e '/^URIs: /{g;s/^/URIs: /;}' \
      /etc/apt/sources.list.d/debian.sources \
 && grep -q '^URIs: http://snapshot\.debian\.org/' /etc/apt/sources.list.d/debian.sources \
 && ! grep -q 'deb\.debian\.org' /etc/apt/sources.list.d/debian.sources \
 && apt-get -o Acquire::Check-Valid-Until=false update \
 && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
      automake autotools-dev bsdextrautils build-essential ca-certificates \
      cmake curl git gnupg gperf libtool pkg-config \
 && rm -rf /var/lib/apt/lists/*

COPY verify.sh /verify/
COPY keys /verify/keys
# Generic path: it is the only build path that can end up inside the binaries.
WORKDIR /build
# Fresh clone of the pinned commit, so the Git metadata is there for the tag
# check and for the "-release" version string.
ARG MONERO_COMMIT
RUN test -n "$MONERO_COMMIT" \
 && git clone --quiet https://github.com/monero-project/monero.git . \
 && git checkout --quiet --detach "$MONERO_COMMIT" \
 && /verify/verify.sh /build > /verify/result \
 && cat /verify/result

# The two commands of `make depends target=x86_64-linux-gnu` in Monero's
# Makefile, limited to the two programs we ship and without Trezor support
# (not used by a server; upstream's USE_DEVICE_TREZOR_MANDATORY=1 is read by
# no CMake file in v0.18.5.4, so it is dropped). contrib/depends checks the
# SHA-256 of every source archive it downloads and stops on any mismatch.
# SOURCE_DATE_EPOCH = commit time of the tag; -ffile-prefix-map turns /build
# into "." in embedded source paths.
RUN export SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)" \
 && make -C contrib/depends HOST=x86_64-linux-gnu -j"$(nproc)" \
 && mkdir -p build/x86_64-linux-gnu/release \
 && cd build/x86_64-linux-gnu/release \
 && CFLAGS=-ffile-prefix-map=/build=. CXXFLAGS=-ffile-prefix-map=/build=. \
    cmake -DCMAKE_TOOLCHAIN_FILE=/build/contrib/depends/x86_64-linux-gnu/share/toolchain.cmake \
      -DUSE_DEVICE_TREZOR=OFF ../../.. \
 && make -j"$(nproc)" daemon wallet_rpc_server \
 && mkdir /out \
 && cp bin/monerod bin/monero-wallet-rpc /verify/result /out/ \
 && strip --strip-all /out/monerod /out/monero-wallet-rpc

# Runtime images: the same Debian image (same digest) as the build stage, one
# binary each, unprivileged user.
# UID/GID 10001 has no entry in /etc/passwd and owns nothing in the image.
FROM ${BASE} AS monerod
COPY --from=build /out/monerod /usr/local/bin/
USER 10001:10001
ENTRYPOINT ["monerod", "--non-interactive", "--config-file=/etc/monero/monerod.conf"]

FROM ${BASE} AS monero-wallet-rpc
COPY --from=build /out/monero-wallet-rpc /usr/local/bin/
USER 10001:10001
# Working directory = wallet volume: the auto-generated RPC login file goes here.
WORKDIR /wallets
ENTRYPOINT ["monero-wallet-rpc", "--config-file=/etc/monero/monero-wallet-rpc.conf"]
