#!/usr/bin/env bash
#
# mayhem/build.sh — build the LibCarla fuzz harnesses (ASan+UBSan, libFuzzer + standalone) and the
# functional self-test (normal flags). LibCarla's own CMake superbuild needs Unreal Engine and
# downloads its deps at configure time, so this compiles the Unreal-independent LibCarla sources the
# harnesses reach directly, with ninja (dependency-tracked, so a re-run is incremental), against the
# deps the Dockerfile pre-fetched into /opt/toolchains/deps. Output goes under Build/ (gitignored).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"

DEPS=/opt/toolchains/deps
PUGI=$DEPS/pugixml-1.16
BOOST=$DEPS/boost-1.90.0
RPCLIB=$DEPS/rpclib-bbfe141f4b5c1396cedb91071f8a839a6fa9de35
GTEST=$DEPS/googletest-1.14.0

cd "$SRC"
S=LibCarla/source
OUT="$SRC/Build/mayhem"
mkdir -p "$OUT"

# The LibCarla sources the harnesses reach: the OpenDRIVE parser, the road map + mesh generation,
# geometry, the OSM -> OpenDRIVE converter, and the sensor-data deserializers (sensor/data/*.cpp is
# client-side actor plumbing that Deserialize never reaches, so it is left out).
LIBSRCS=$(ls $S/carla/opendrive/*.cpp $S/carla/opendrive/parser/*.cpp $S/carla/road/*.cpp \
  $S/carla/road/element/*.cpp $S/carla/geom/*.cpp $S/carla/StringUtil.cpp $S/osm2odr/*.cpp \
  $S/third-party/odrSpiral/odrSpiral.cpp $S/carla/sensor/*.cpp $S/carla/sensor/s11n/*.cpp \
  $S/carla/Buffer.cpp | LC_ALL=C sort)

# Upstream's LibCarla gtest suites (LibCarla/CMakeLists.txt), built with normal flags; mayhem/test.sh
# runs them.
#  * libcarla_test_server, which upstream CI runs: test/*.cpp + test/common/*.cpp + test/server/*.cpp,
#    linked against the rest of the carla-server sources (rpc, streaming, multigpu). Left out:
#    test/server/test_ros2_middleware.cpp (needs Fast-CDR/Fast-DDS, built only with ENABLE_ROS2).
#  * libcarla_test_client, the client-side test files that need nothing beyond the sources above
#    (plus client/detail/EpisodeState.cpp): test_road_regression_9565.cpp (in-memory OpenDRIVE through
#    the parser + road map), test_episode_state.cpp (the episode-state sensor deserializer + delta
#    snapshots), test_recurrent_shared_future.cpp. Left out, each for its own reason:
#      test_opendrive.cpp      reads the opendrive-test-files repo CI git-clones at test time (OpenDrive.cpp)
#      test_rpc.cpp            starts an rpclib server + client (needs rpclib built, a network stack)
#      test_agents.cpp         carla/agents/navigation: the client World/Map/Actor library and an rpc client
#      test_in_memory_map.cpp, test_localization_stage.cpp, test_traffic_manager.cpp
#                              the Traffic Manager: even TrafficManagerGeometry.cpp needs SimpleWaypoint ->
#                              client::Waypoint -> client::Map, i.e. the client library and rpc client
#      test_image.cpp          carla/image/ImageIO: libpng/libjpeg/libtiff, not in this build
SERVERSRCS=$(ls $S/carla/rpc/*.cpp $S/carla/streaming/detail/*.cpp $S/carla/streaming/detail/tcp/*.cpp \
  $S/carla/multigpu/*.cpp | LC_ALL=C sort)
GTESTSRCS=$(ls $S/test/*.cpp $S/test/common/*.cpp $S/test/server/*.cpp | grep -v '/test_ros2_middleware\.cpp$' | LC_ALL=C sort)
CLIENTSRCS="$S/carla/client/detail/EpisodeState.cpp"
GTESTCLIENTSRCS="$S/test/client/test_road_regression_9565.cpp $S/test/client/test_episode_state.cpp $S/test/client/test_recurrent_shared_future.cpp"

INCS="-I$SRC/mayhem/gen -I$SRC/$S -I$SRC/$S/osm2odr -I$PUGI/include -isystem $BOOST/include -isystem $RPCLIB/include"
# Logging off (log_error/log_warning on every bad input only slows fuzzing). The assert level is left
# to carla/Debug.h: without NDEBUG it defaults to LIBCARLA_ASSERT_LEVEL_DEBUG, so every DEBUG_ASSERT
# (the null checks in road/, the header-size checks in sensor/data/) stays on in both builds.
DEFS="-DLIBCARLA_LOG_LEVEL=LIBCARLA_LOG_LEVEL_NONE"
# SanitizerCoverage on the LibCarla objects and harnesses (the link-only -fsanitize=fuzzer adds none).
: "${FUZZ_COVERAGE_FLAGS:=-fsanitize=fuzzer-no-link}"
FUZZ_CXXFLAGS="-std=c++20 -O1 $SANITIZER_FLAGS $FUZZ_COVERAGE_FLAGS $DEBUG_FLAGS $DEFS $INCS"
TEST_CXXFLAGS="-std=c++20 -O1 $COVERAGE_FLAGS $DEFS $INCS"
GTEST_CXXFLAGS="$TEST_CXXFLAGS -DLIBCARLA_WITH_GTEST -I$SRC/$S/test -I$SRC/$S/third-party -isystem $GTEST/include"

HARNESSES="fuzz_opendrive_load fuzz_osm2odr fuzz_road_mesh fuzz_multigpu_frame fuzz_sensor_deserialize"

gen() {
  echo "ninja_required_version = 1.5"
  echo "cxx = $CXX"
  echo "cc = $CC"
  echo "fuzzflags = $FUZZ_CXXFLAGS"
  echo "testflags = $TEST_CXXFLAGS"
  echo "sanflags = $SANITIZER_FLAGS $DEBUG_FLAGS"
  echo "rule cxx_fuzz"
  echo "  command = \$cxx \$fuzzflags -MD -MF \$out.d -c \$in -o \$out"
  echo "  depfile = \$out.d"
  echo "  deps = gcc"
  echo "rule cxx_test"
  echo "  command = \$cxx \$testflags -MD -MF \$out.d -c \$in -o \$out"
  echo "  depfile = \$out.d"
  echo "  deps = gcc"
  echo "gtestflags = $GTEST_CXXFLAGS"
  echo "rule cxx_gtest"
  echo "  command = \$cxx \$gtestflags -MD -MF \$out.d -c \$in -o \$out"
  echo "  depfile = \$out.d"
  echo "  deps = gcc"
  echo "rule cc_san"
  echo "  command = \$cc \$sanflags -c \$in -o \$out"
  echo "rule link_fuzz"
  echo "  command = \$cxx \$sanflags $LIB_FUZZING_ENGINE \$in $PUGI/lib/libpugixml.a -lpthread -o \$out"
  echo "rule link_standalone"
  echo "  command = \$cxx \$sanflags \$in $PUGI/lib/libpugixml.a -lpthread -o \$out"
  echo "rule link_test"
  echo "  command = \$cxx $COVERAGE_FLAGS \$in $PUGI/lib/libpugixml.a -lpthread -o \$out"
  fuzzobjs=""; testobjs=""
  for f in $LIBSRCS; do
    o=$(echo "$f" | sed 's|^LibCarla/source/||; s|/|__|g; s|\.cpp$|.o|')
    echo "build fuzz/$o: cxx_fuzz $SRC/$f"
    echo "build test/$o: cxx_test $SRC/$f"
    fuzzobjs="$fuzzobjs fuzz/$o"; testobjs="$testobjs test/$o"
  done
  echo "build fuzz/lsan_off.o: cxx_fuzz $SRC/mayhem/lsan_off.cc"
  echo "build fuzz/standalone_main.o: cc_san $STANDALONE_FUZZ_MAIN"
  for h in $HARNESSES; do
    echo "build fuzz/$h.o: cxx_fuzz $SRC/mayhem/harnesses/$h.cpp"
    echo "build $SRC/mayhem/bin/$h: link_fuzz fuzz/$h.o fuzz/lsan_off.o $fuzzobjs"
    echo "build $SRC/mayhem/bin/$h-standalone: link_standalone fuzz/$h.o fuzz/standalone_main.o fuzz/lsan_off.o $fuzzobjs"
  done
  echo "build test/carla_selftest.o: cxx_test $SRC/mayhem/selftest/carla_selftest.cpp"
  echo "build $SRC/Build/mayhem/carla_selftest: link_test test/carla_selftest.o $testobjs"
  serverobjs=""
  for f in $SERVERSRCS; do
    o=$(echo "$f" | sed 's|^LibCarla/source/||; s|/|__|g; s|\.cpp$|.o|')
    echo "build test/$o: cxx_test $SRC/$f"
    serverobjs="$serverobjs test/$o"
  done
  gtestobjs="gtest/gtest_main.o"
  echo "build gtest/gtest_main.o: cxx_gtest $GTEST/src/googletest/src/gtest_main.cc"
  for f in $GTESTSRCS; do
    o=$(echo "$f" | sed 's|^LibCarla/source/||; s|/|__|g; s|\.cpp$|.o|')
    echo "build gtest/$o: cxx_gtest $SRC/$f"
    gtestobjs="$gtestobjs gtest/$o"
  done
  echo "build $SRC/Build/mayhem/libcarla_test_server: link_test $gtestobjs $testobjs $serverobjs $GTEST/lib/libgtest.a"
  clientobjs=""
  for f in $CLIENTSRCS; do
    o=$(echo "$f" | sed 's|^LibCarla/source/||; s|/|__|g; s|\.cpp$|.o|')
    echo "build test/$o: cxx_test $SRC/$f"
    clientobjs="$clientobjs test/$o"
  done
  gtestclientobjs="gtest/gtest_main.o"
  for f in $(ls $S/test/*.cpp) $GTESTCLIENTSRCS; do
    o=$(echo "$f" | sed 's|^LibCarla/source/||; s|/|__|g; s|\.cpp$|.o|')
    case "$f" in $S/test/client/*) echo "build gtest/$o: cxx_gtest $SRC/$f" ;; esac
    gtestclientobjs="$gtestclientobjs gtest/$o"
  done
  echo "build $SRC/Build/mayhem/libcarla_test_client: link_test $gtestclientobjs $testobjs $clientobjs $serverobjs $GTEST/lib/libgtest.a"
}
gen > "$OUT/build.ninja.new"
# Only replace the ninja file when it changed, so an unchanged re-run is a no-op.
if ! cmp -s "$OUT/build.ninja.new" "$OUT/build.ninja"; then mv "$OUT/build.ninja.new" "$OUT/build.ninja"; else rm -f "$OUT/build.ninja.new"; fi
mkdir -p "$SRC/mayhem/bin"
ninja -C "$OUT" -j"$MAYHEM_JOBS"
ls -l "$SRC/mayhem/bin"
