# syntax=docker/dockerfile:1.7
#
# Commit image for savantenvs/carla: LibCarla (the Unreal-independent C++ core of CARLA) built with
# ASan+UBSan into libFuzzer harnesses. Build from the repo root:
#   DOCKER_BUILDKIT=1 docker build -f mayhem/Dockerfile --build-arg COMMIT=$(git rev-parse HEAD) -t carla .
FROM ghcr.io/savantenvs/base:20261023

ARG COMMIT
ARG REPO_URL
ARG SOURCE_DATE_EPOCH
ARG SANITIZER_FLAGS
ARG COVERAGE_FLAGS=
ARG MAYHEM_JOBS=

# LibCarla's CMake superbuild FetchContent-downloads its dependencies at configure time. The ones the
# fuzzed code needs are pre-fetched here from the same pinned sources (SPEC §6.2 item 19) so
# mayhem/build.sh runs offline:
#   pugixml v1.16 (CMake/Dependencies.cmake pins this tarball + sha256) -> static, uninstrumented lib
#   boost 1.90.0 (CARLA_BOOST_TAG) -> headers only (geometry/rtree/container are header-only)
#   carla-simulator/rpclib branch `carla` @ bbfe141 -> headers only (carla/MsgPack.h needs rpc/msgpack.hpp)
#   googletest v1.14.0 (CARLA_GTEST_TAG in CMake/Options.cmake) -> static libgtest, for upstream's
#     LibCarla gtest suite that mayhem/test.sh runs
USER root
ARG PUGIXML_VER=1.16
ARG PUGIXML_SHA256=357bcab8877dc9943f355d3a72daba1b053238ba955f50fa81586afb65090219
ARG BOOST_VER=1.90.0
ARG BOOST_SHA256=49551aff3b22cbc5c5a9ed3dbc92f0e23ea50a0f7325b0d198b705e8ee3fc305
ARG RPCLIB_REV=bbfe141f4b5c1396cedb91071f8a839a6fa9de35
ARG RPCLIB_SHA256=0ea2146120f8960499b63cf64230599e5d7af3d2b91c5ef08ecf64c79e2bc00a
ARG GTEST_VER=1.14.0
ARG GTEST_SHA256=8ad598c73ad796e0d8280b082cebd82a630d73e73cd3c70057938a6501bba5d7
RUN set -eux; \
    d=/opt/toolchains/deps/pugixml-${PUGIXML_VER}; mkdir -p "$d/src" "$d/include" "$d/lib"; \
    curl -fsSL -o /tmp/pugixml.tgz https://github.com/zeux/pugixml/archive/refs/tags/v${PUGIXML_VER}.tar.gz; \
    echo "${PUGIXML_SHA256}  /tmp/pugixml.tgz" | sha256sum -c -; \
    tar -xzf /tmp/pugixml.tgz --strip-components=1 -C "$d/src"; \
    cp "$d/src/src/pugixml.hpp" "$d/src/src/pugiconfig.hpp" "$d/include/"; \
    mkdir -p /tmp/pugi-build; cd /tmp/pugi-build; \
    clang++ -std=c++17 -O2 -g -gdwarf-3 -c "$d/src/src/pugixml.cpp" -o pugixml.o; \
    llvm-ar rcs "$d/lib/libpugixml.a" pugixml.o; \
    cd /; rm -rf /tmp/pugi-build /tmp/pugixml.tgz; \
    d=/opt/toolchains/deps/boost-${BOOST_VER}; mkdir -p "$d/include"; \
    curl -fsSL -o /tmp/boost.tar.bz2 https://archives.boost.io/release/${BOOST_VER}/source/boost_$(echo ${BOOST_VER} | tr . _).tar.bz2; \
    echo "${BOOST_SHA256}  /tmp/boost.tar.bz2" | sha256sum -c -; \
    tar -xjf /tmp/boost.tar.bz2 --strip-components=1 -C "$d/include" "boost_$(echo ${BOOST_VER} | tr . _)/boost"; \
    rm -f /tmp/boost.tar.bz2; \
    d=/opt/toolchains/deps/rpclib-${RPCLIB_REV}; mkdir -p "$d/src"; \
    curl -fsSL -o /tmp/rpclib.tgz https://codeload.github.com/carla-simulator/rpclib/tar.gz/${RPCLIB_REV}; \
    echo "${RPCLIB_SHA256}  /tmp/rpclib.tgz" | sha256sum -c -; \
    tar -xzf /tmp/rpclib.tgz --strip-components=1 -C "$d/src"; \
    ln -s src/include "$d/include"; \
    rm -f /tmp/rpclib.tgz; \
    d=/opt/toolchains/deps/googletest-${GTEST_VER}; mkdir -p "$d/src" "$d/lib"; \
    curl -fsSL -o /tmp/gtest.tgz https://github.com/google/googletest/archive/refs/tags/v${GTEST_VER}.tar.gz; \
    echo "${GTEST_SHA256}  /tmp/gtest.tgz" | sha256sum -c -; \
    tar -xzf /tmp/gtest.tgz --strip-components=1 -C "$d/src"; \
    ln -s src/googletest/include "$d/include"; \
    mkdir -p /tmp/gtest-build; cd /tmp/gtest-build; \
    clang++ -std=c++17 -O2 -g -gdwarf-3 -I"$d/src/googletest/include" -I"$d/src/googletest" -c "$d/src/googletest/src/gtest-all.cc" -o gtest-all.o; \
    llvm-ar rcs "$d/lib/libgtest.a" gtest-all.o; \
    cd /; rm -rf /tmp/gtest-build /tmp/gtest.tgz; \
    chmod -R a+rX,go-w /opt/toolchains/deps
USER mayhem

USER mayhem
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

RUN if [ -x /opt/mayhem/ccache/prefill ]; then /opt/mayhem/ccache/prefill bash mayhem/build.sh; \
    else bash mayhem/build.sh; fi

RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh — repo ships no functional tests"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
