#!/usr/bin/env bash
#
# mayhem/build.sh — build dateutils: the sanitized fuzz target (dsort) AND the
# project's own test suite (run later by mayhem/test.sh).
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export CC CXX MAYHEM_JOBS

cd "$SRC"

# Generate the autotools build system (git checkout ships no configure).
autoreconf -fi

# ummulqura.tab is shipped in git but has a make rule regenerating it from an
# R script (no R in the image); git checkout mtimes can make it look stale.
touch "$SRC/data/ummulqura.tab"

# ---- 1) Test/oracle build: the project's NORMAL flags, out-of-tree. ----
# mayhem/test.sh runs `make check` here (893 automake tests: clitosis CLI
# known-answer tests + C unit tests) — it never compiles.
rm -rf "$SRC/build-tests"
mkdir -p "$SRC/build-tests"
( cd "$SRC/build-tests" \
  && "$SRC/configure" CFLAGS="-O2 $COVERAGE_FLAGS" \
  && make -j"$MAYHEM_JOBS" )

# Reuse the `yuck` CLI-parser generator built above (normal compiler) for the
# sanitized build: the bundled yuck relies on benign signed-integer wrapping
# (build-aux/yuck.c) and aborts at BUILD time when compiled with halting UBSan.
mkdir -p /tmp/ybin
cp "$SRC/build-tests/build-aux/yuck" /tmp/ybin/yuck
export PATH="/tmp/ybin:$PATH"

# ---- 2) Fuzz build: sanitized, out-of-tree. `dsort` is the fuzz target (raw CLI, stdin). ----
# `-fno-sanitize=signed-integer-overflow`: dateutils' hand-rolled integer parsers
# (lib/strops.c strtoi32/strtoi64) start their accumulator at INT_MIN and rely on
# wrapping, so halting signed-overflow UBSan aborts on ordinary numeric input and
# makes the target unfuzzable. ASan and the rest of UBSan stay halting.
SAN="${SANITIZER_FLAGS:+$SANITIZER_FLAGS -fno-sanitize=signed-integer-overflow}"
rm -rf "$SRC/build-san"
mkdir -p "$SRC/build-san"
( cd "$SRC/build-san" \
  && YUCK=/tmp/ybin/yuck "$SRC/configure" --with-included-yuck=no \
       CC="$CC" CFLAGS="$SAN $DEBUG_FLAGS" \
  && make -j"$MAYHEM_JOBS" )

# The Mayhem target binary (raw CLI, fuzzed over stdin) — also its own
# run-once reproducer (no libFuzzer runtime involved).
cp "$SRC/build-san/src/dsort" /mayhem/dsort
/mayhem/dsort --version
