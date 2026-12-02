#!/bin/bash
#
# Build and install SUNDIALS, for a parallel MFEM with MFEM_USE_SUNDIALS
# (USE_SUNDIALS=1).
#
#   build_sundials.sh [options] [-- extra cmake args]
#
# The source is cloned to $SUNDIALS_SOURCE at $SUNDIALS_VERSION when
# absent, built in $SUNDIALS_BUILD with the MPI wrappers of the stack
# ($MPICC) and installed to $SUNDIALS_INSTALL. One install serves every
# profile whose MPI is the same; a debug stack beside an opt one has a
# different MPICH, so give it an install of its own (SUNDIALS_BUILD and
# SUNDIALS_INSTALL in the environment).

set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/common.sh"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [options] [-- extra cmake args]

Options:
  -j, --jobs N     parallel build jobs (default: all cores, $(nproc))
  -k, --keep       keep the existing build directory (incremental)
  -n, --dry-run    print the configuration and the cmake command, build
                   nothing
  -h, --help       this message

From common.sh / the environment / local.env: SUNDIALS_SOURCE,
SUNDIALS_VERSION, SUNDIALS_BUILD, SUNDIALS_INSTALL, MPICC.
USAGE
}

NJOBS=$(nproc)
KEEP=0
DRY_RUN=0
EXTRA_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        -j|--jobs)    NJOBS=$2; shift ;;
        -k|--keep)    KEEP=1 ;;
        -n|--dry-run) DRY_RUN=1 ;;
        -h|--help)    usage; exit 0 ;;
        --)           shift; EXTRA_ARGS=("$@"); break ;;
        *) echo "error: unknown option '$1'" >&2; usage; exit 1 ;;
    esac
    shift
done

CMAKE_ARGS=(
    -S "$SUNDIALS_SOURCE" -B "$SUNDIALS_BUILD"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$SUNDIALS_INSTALL"
    -DCMAKE_C_COMPILER="$MPICC"
    -DENABLE_MPI=ON
    -DBUILD_SHARED_LIBS=ON
    -DEXAMPLES_ENABLE_C=OFF
    -DEXAMPLES_INSTALL=OFF
    "${EXTRA_ARGS[@]}"
)

echo "========================================================"
echo " SUNDIALS $SUNDIALS_VERSION"
echo " compiler: $MPICC"
echo " source: $SUNDIALS_SOURCE"
echo " build dir: $SUNDIALS_BUILD$( [[ $KEEP -eq 1 ]] && echo ' (kept)' || echo ' (fresh)')"
echo " install: $SUNDIALS_INSTALL"
echo "========================================================"

if [[ $DRY_RUN -eq 1 ]]; then
    echo "cmake configure command:"
    printf '  cmake'; printf ' %q' "${CMAKE_ARGS[@]}"; printf '\n'
    echo "(dry run: nothing built)"
    exit 0
fi

if [[ ! -x $MPICC ]] && ! command -v "$MPICC" >/dev/null; then
    echo "error: MPI compiler wrapper $MPICC not found (build PETSc first," >&2
    echo "       or point MPICC at a system MPI)" >&2
    exit 1
fi
if [[ ! -d $SUNDIALS_SOURCE ]]; then
    git clone --branch "$SUNDIALS_VERSION" --depth 1 \
        https://github.com/LLNL/sundials.git "$SUNDIALS_SOURCE"
fi

if [[ $KEEP -eq 0 ]]; then
    rm -rf "$SUNDIALS_BUILD"
fi

cmake "${CMAKE_ARGS[@]}"
cmake --build "$SUNDIALS_BUILD" -j "$NJOBS"
cmake --install "$SUNDIALS_BUILD"

echo "Done. SUNDIALS is installed in $SUNDIALS_INSTALL"
