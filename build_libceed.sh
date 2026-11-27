#!/bin/bash
#
# Build libCEED, for an MFEM with MFEM_USE_CEED (USE_CEED=1).
#
#   build_libceed.sh [options]
#
# libCEED builds in its own source tree, $CEED_DIR (cloned when absent),
# and MFEM is pointed at that tree. It is a serial library with no MPI of
# its own. With --cuda, or under STACK_PROFILE=cuda, its CUDA backends
# are built too, against the toolkit at $CUDA_DIR; that library then
# needs the CUDA runtime wherever it is loaded, host builds of MFEM
# included.

set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/common.sh"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  -j, --jobs N     parallel build jobs (default: all cores, $(nproc))
      --cuda       build the CUDA backends (the default under
                   STACK_PROFILE=cuda)
      --no-cuda    host backends only
  -k, --keep       keep the previous build (incremental)
  -n, --dry-run    print the configuration and the make command, build
                   nothing
  -h, --help       this message

From common.sh / the environment / local.env: CEED_DIR, CUDA_DIR,
SERIAL_CC, SERIAL_CXX.
USAGE
}

NJOBS=$(nproc)
KEEP=0
DRY_RUN=0
WITH_CUDA=0
[[ $STACK_PROFILE == cuda ]] && WITH_CUDA=1
while [[ $# -gt 0 ]]; do
    case $1 in
        -j|--jobs)    NJOBS=$2; shift ;;
        --cuda)       WITH_CUDA=1 ;;
        --no-cuda)    WITH_CUDA=0 ;;
        -k|--keep)    KEEP=1 ;;
        -n|--dry-run) DRY_RUN=1 ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "error: unknown option '$1'" >&2; usage; exit 1 ;;
    esac
    shift
done

MAKE_ARGS=(CC="$SERIAL_CC" CXX="$SERIAL_CXX" OPT="-O3 -march=native -g")
# An empty CUDA_DIR is how libCEED's Makefile is told "no CUDA".
if [[ $WITH_CUDA -eq 1 ]]; then
    MAKE_ARGS+=(CUDA_DIR="$CUDA_DIR")
else
    MAKE_ARGS+=(CUDA_DIR=)
fi

echo "========================================================"
echo " libCEED"
echo " cuda backends: $( [[ $WITH_CUDA -eq 1 ]] && echo "$CUDA_DIR" || echo no )"
echo " compilers: $SERIAL_CC / $SERIAL_CXX"
echo " source and build: $CEED_DIR"
echo "========================================================"

if [[ $DRY_RUN -eq 1 ]]; then
    echo "make command (in $CEED_DIR):"
    printf '  make -j %s' "$NJOBS"; printf ' %q' "${MAKE_ARGS[@]}"; printf '\n'
    echo "(dry run: nothing built)"
    exit 0
fi

if [[ $WITH_CUDA -eq 1 && ! -x $CUDA_DIR/bin/nvcc ]]; then
    echo "error: no nvcc at $CUDA_DIR/bin (set CUDA_DIR)" >&2
    exit 1
fi
if [[ ! -d $CEED_DIR ]]; then
    git clone https://github.com/CEED/libCEED.git "$CEED_DIR"
fi

[[ $WITH_CUDA -eq 1 ]] && export PATH=$CUDA_DIR/bin:$PATH
cd "$CEED_DIR"
if [[ $KEEP -eq 0 ]]; then
    make clean >/dev/null 2>&1 || true
fi
make -j "$NJOBS" "${MAKE_ARGS[@]}"

echo "Done. libCEED is in $CEED_DIR (lib/, include/)"
