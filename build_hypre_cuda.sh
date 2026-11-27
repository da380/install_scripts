#!/bin/bash
#
# Build hypre for CUDA, for the cuda profile's parallel MFEM.
#
#   build_hypre_cuda.sh [options]
#
# PETSc's hypre (in the PETSc install) is a host build; a GPU MFEM needs
# one configured with CUDA. This builds it apart, with the PETSc
# install's MPI wrappers, into $HYPRE_CUDA_INSTALL. The source is
# $HYPRE_CUDA_SOURCE, cloned at $HYPRE_CUDA_VERSION when absent; keep
# that the version of PETSc's hypre, so both MFEMs see one hypre.
#
# hypre has to compile against the toolkit at $CUDA_DIR, and a hypre can
# be older than a toolkit allows: 3.2.0 builds with CUDA 12.6 and not
# with 13.5 (its Thrust calls). Point CUDA_DIR at one it builds with.

set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/common.sh"

usage() {
    cat <<USAGE
Usage: $(basename "$0") [options]

Options:
  -j, --jobs N     parallel build jobs (default: all cores, $(nproc))
  -k, --keep       keep the source tree's previous build (incremental)
  -n, --dry-run    print the configuration and the configure command,
                   build nothing
  -h, --help       this message

From common.sh / the environment / local.env: CUDA_DIR, CUDA_ARCH,
HYPRE_CUDA_SOURCE, HYPRE_CUDA_VERSION, HYPRE_CUDA_INSTALL, MPICC, MPICXX.
USAGE
}

NJOBS=$(nproc)
KEEP=0
DRY_RUN=0
while [[ $# -gt 0 ]]; do
    case $1 in
        -j|--jobs)    NJOBS=$2; shift ;;
        -k|--keep)    KEEP=1 ;;
        -n|--dry-run) DRY_RUN=1 ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "error: unknown option '$1'" >&2; usage; exit 1 ;;
    esac
    shift
done

CONFIGURE_ARGS=(
    --prefix="$HYPRE_CUDA_INSTALL"
    CC="$MPICC" CXX="$MPICXX"
    CFLAGS="-O3 -fPIC" CXXFLAGS="-O3 -fPIC"
    --with-MPI
    --with-cuda --with-cuda-home="$CUDA_DIR"
    --with-gpu-arch="${CUDA_ARCH#sm_}"
    --without-umpire
)

echo "========================================================"
echo " hypre for CUDA ($HYPRE_CUDA_VERSION)"
echo " cuda: $CUDA_DIR ($CUDA_ARCH)"
echo " compilers: $MPICC / $MPICXX"
echo " source: $HYPRE_CUDA_SOURCE"
echo " install: $HYPRE_CUDA_INSTALL"
echo "========================================================"

if [[ $DRY_RUN -eq 1 ]]; then
    echo "configure command (in $HYPRE_CUDA_SOURCE/src):"
    printf '  ./configure'; printf ' %q' "${CONFIGURE_ARGS[@]}"; printf '\n'
    echo "(dry run: nothing built)"
    exit 0
fi

if [[ ! -x $CUDA_DIR/bin/nvcc ]]; then
    echo "error: no nvcc at $CUDA_DIR/bin (set CUDA_DIR)" >&2
    exit 1
fi
if [[ ! -x $MPICXX ]]; then
    echo "error: MPI compiler wrapper $MPICXX not found (build PETSc first," >&2
    echo "       or point MPICC/MPICXX at a system MPI)" >&2
    exit 1
fi
if [[ ! -d $HYPRE_CUDA_SOURCE ]]; then
    git clone --branch "$HYPRE_CUDA_VERSION" --depth 1 \
        https://github.com/hypre-space/hypre.git "$HYPRE_CUDA_SOURCE"
fi

export PATH=$CUDA_DIR/bin:$PATH CUDA_HOME=$CUDA_DIR
cd "$HYPRE_CUDA_SOURCE/src"
if [[ $KEEP -eq 0 ]]; then
    make distclean >/dev/null 2>&1 || true
    rm -rf "$HYPRE_CUDA_INSTALL"
fi
./configure "${CONFIGURE_ARGS[@]}"
make -j "$NJOBS"
make install

echo "Done. hypre for CUDA is in $HYPRE_CUDA_INSTALL"
