#!/bin/bash
#
# Configure and build MFEM, serial or parallel.
#
#   build_mfem.sh serial   [options] [-- extra cmake args]
#   build_mfem.sh parallel [options] [-- extra cmake args]
#
# The serial build uses $SERIAL_CC/$SERIAL_CXX and also builds GLVis
# when $DEV/glvis exists. The parallel build uses the MPI wrappers from
# the PETSc install together with its hypre and metis; MFEM's own PETSc
# interface is not enabled (PETSc is used purely as a dependency
# provider here). With STACK_PROFILE=cuda the parallel build is for CUDA,
# on the hypre of build_hypre_cuda.sh; with USE_CEED=1 either build has
# libCEED; with USE_SUNDIALS=1 the parallel build has SUNDIALS, in a
# build tree of its own (README: "GPU builds", "libCEED", "SUNDIALS").
# The patches in patches/mfem are applied to the source first.
# mfem_serial.sh and mfem_parallel.sh are thin wrappers that pick the mode.

set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/common.sh"

usage() {
    cat <<USAGE
Usage: $(basename "$0") serial|parallel [options] [-- extra cmake args]

Options (the examples, miniapps and unit tests are built by default;
GLVis is built in serial mode when \$DEV/glvis exists):
  -j, --jobs N        parallel build jobs (default: all cores, $(nproc))
      --no-examples   skip the examples
      --no-miniapps   skip the miniapps
      --no-tests      skip the unit tests
      --no-glvis      serial mode: do not build GLVis
  -g, --debug         Debug build type
      --release       Release build type
                      (default: the profile's for a parallel build,
                      Debug for STACK_PROFILE=debug and Release for opt;
                      Release for the shared serial build)
  -k, --keep          keep the existing build directory (incremental build)
  -n, --dry-run       print the resolved configuration and the cmake
                      command, build nothing
  -h, --help          this message

Paths and compilers come from common.sh and can be overridden from the
environment or local.env (DEV, PETSC_INSTALL, MPICC, MPICXX, ...).
Optional dependencies are switched on there too: STACK_PROFILE=cuda,
USE_CEED=1, USE_SUNDIALS=1 (README, "Optional dependencies").

Anything after -- is passed to cmake unchanged.
USAGE
}

NJOBS=$(nproc)
BUILD_EXAMPLES=1
BUILD_MINIAPPS=1
BUILD_TESTS=1
BUILD_GLVIS=1
BUILD_TYPE=
KEEP=0
DRY_RUN=0
EXTRA_ARGS=()

if [[ $# -eq 0 ]]; then usage; exit 1; fi
MODE=$1; shift
case $MODE in
    serial)
        BUILD_DIR=$MFEM_SERIAL_BUILD
        SHOW_CC=$SERIAL_CC SHOW_CXX=$SERIAL_CXX
        MODE_ARGS=(
            -DCMAKE_C_COMPILER="$SERIAL_CC"
            -DCMAKE_CXX_COMPILER="$SERIAL_CXX"
        )
        ;;
    parallel)
        BUILD_DIR=$MFEM_PARALLEL_BUILD
        SHOW_CC=$MPICC SHOW_CXX=$MPICXX
        MODE_ARGS=(
            -DCMAKE_C_COMPILER="$MPICC"
            -DCMAKE_CXX_COMPILER="$MPICXX"
            -DMFEM_USE_MPI=ON
            -DMFEM_USE_PETSC=OFF
            -DHYPRE_DIR="$PETSC_INSTALL"
            -DMETIS_DIR="$PETSC_INSTALL"
        )
        ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: first argument must be 'serial' or 'parallel', got '$MODE'" >&2; usage; exit 1 ;;
esac

while [[ $# -gt 0 ]]; do
    case $1 in
        -j|--jobs)      NJOBS=$2; shift ;;
        --no-examples)  BUILD_EXAMPLES=0 ;;
        --no-miniapps)  BUILD_MINIAPPS=0 ;;
        --no-tests)     BUILD_TESTS=0 ;;
        --no-glvis)     BUILD_GLVIS=0 ;;
        -g|--debug)     BUILD_TYPE=Debug ;;
        --release)      BUILD_TYPE=Release ;;
        -k|--keep)      KEEP=1 ;;
        -n|--dry-run)   DRY_RUN=1 ;;
        -h|--help)      usage; exit 0 ;;
        --)             shift; EXTRA_ARGS=("$@"); break ;;
        *) echo "error: unknown option '$1'" >&2; usage; exit 1 ;;
    esac
    shift
done

# Build type: -g / --release, else the profile's for the parallel stack
# (STACK_PROFILE debug -> Debug, opt -> Release; common.sh). The serial
# build is shared by the profiles and defaults to Release.
if [[ -z $BUILD_TYPE ]]; then
    if [[ $MODE == parallel ]]; then BUILD_TYPE=$STACK_BUILD_TYPE; else BUILD_TYPE=Release; fi
fi

# The cuda profile: MFEM for CUDA on the CUDA hypre; MPI and metis still
# from the PETSc install. The CUDA compiler is CUDA_DIR's.
GPU_SUMMARY=
if [[ $MODE == parallel && $STACK_PROFILE == cuda ]]; then
    MODE_ARGS=(
        -DCMAKE_C_COMPILER="$MPICC"
        -DCMAKE_CXX_COMPILER="$MPICXX"
        -DMFEM_USE_MPI=ON
        -DMFEM_USE_PETSC=OFF
        -DHYPRE_DIR="$HYPRE_CUDA_INSTALL"
        -DMETIS_DIR="$PETSC_INSTALL"
        -DMFEM_USE_CUDA=YES
        -DCUDA_ARCH="$CUDA_ARCH"
        -DCMAKE_CUDA_COMPILER="$CUDA_DIR/bin/nvcc"
        -DCMAKE_CUDA_HOST_COMPILER="$MPICXX"
        -DCUDAToolkit_ROOT="$CUDA_DIR"
    )
    export PATH=$CUDA_DIR/bin:$PATH CUDA_HOME=$CUDA_DIR CUDACXX=$CUDA_DIR/bin/nvcc
    GPU_SUMMARY=" cuda: $CUDA_DIR ($CUDA_ARCH), hypre $HYPRE_CUDA_INSTALL"
    if [[ $DRY_RUN -eq 0 && ! -f $HYPRE_CUDA_INSTALL/include/HYPRE_config.h ]]; then
        echo "error: no CUDA hypre at $HYPRE_CUDA_INSTALL (run build_hypre_cuda.sh first)" >&2
        exit 1
    fi
fi
# SUNDIALS, the parallel build, when asked for.
if [[ $MODE == parallel && $USE_SUNDIALS -eq 1 ]]; then
    MODE_ARGS+=(-DMFEM_USE_SUNDIALS=YES -DSUNDIALS_DIR="$SUNDIALS_INSTALL")
    GPU_SUMMARY+=" SUNDIALS: $SUNDIALS_INSTALL"
    if [[ $DRY_RUN -eq 0 && ! -f $SUNDIALS_INSTALL/include/cvodes/cvodes.h ]]; then
        echo "error: no SUNDIALS at $SUNDIALS_INSTALL (run build_sundials.sh first)" >&2
        exit 1
    fi
fi
# libCEED, any mode, when asked for.
if [[ $USE_CEED -eq 1 ]]; then
    MODE_ARGS+=(-DMFEM_USE_CEED=YES -DCEED_DIR="$CEED_DIR")
    GPU_SUMMARY+=" libCEED: $CEED_DIR"
    if [[ $DRY_RUN -eq 0 && ! -f $CEED_DIR/include/ceed.h ]]; then
        echo "error: no libCEED at $CEED_DIR (run build_libceed.sh first)" >&2
        exit 1
    fi
fi

if [[ $DRY_RUN -eq 0 ]]; then
    if [[ ! -d $DEV/mfem ]]; then
        echo "error: no MFEM source at $DEV/mfem (clone it there first)" >&2
        exit 1
    fi
    if [[ $MODE == parallel && ! -x $MPICXX ]]; then
        echo "error: MPI compiler wrapper $MPICXX not found (build PETSc first," >&2
        echo "       or point MPICC/MPICXX at a system MPI)" >&2
        exit 1
    fi
fi

CMAKE_ARGS=(
    -S "$DEV/mfem" -B "$BUILD_DIR"
    -DCMAKE_BUILD_TYPE="$BUILD_TYPE"
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
    "${MODE_ARGS[@]}"
    "${EXTRA_ARGS[@]}"
)

echo "========================================================"
echo " MFEM ($MODE, $BUILD_TYPE)"
echo " jobs $NJOBS | examples $BUILD_EXAMPLES | miniapps $BUILD_MINIAPPS | tests $BUILD_TESTS$(
    [[ $MODE == serial ]] && echo " | glvis $BUILD_GLVIS")"
echo " compilers: $SHOW_CC / $SHOW_CXX"
[[ -n $GPU_SUMMARY ]] && echo "$GPU_SUMMARY"
echo " source: $DEV/mfem"
echo " build dir: $BUILD_DIR$( [[ $KEEP -eq 1 ]] && echo ' (kept)' || echo ' (fresh)')"
echo "========================================================"

if [[ $DRY_RUN -eq 1 ]]; then
    echo "cmake configure command:"
    printf '  cmake'; printf ' %q' "${CMAKE_ARGS[@]}"; printf '\n'
    echo "(dry run: nothing built)"
    exit 0
fi

# Local patches to the MFEM source (patches/mfem/*.patch, README.md):
# each is applied to $DEV/mfem unless it is there already.
PATCH_DIR=$(dirname "$(readlink -f "$0")")/patches/mfem
for patch in "$PATCH_DIR"/*.patch; do
    [[ -e $patch ]] || continue
    if git -C "$DEV/mfem" apply --reverse --check "$patch" 2>/dev/null; then
        echo "patch $(basename "$patch"): already applied"
    elif git -C "$DEV/mfem" apply --check "$patch" 2>/dev/null; then
        git -C "$DEV/mfem" apply "$patch"
        echo "patch $(basename "$patch"): applied"
    else
        echo "error: $(basename "$patch") does not apply to $DEV/mfem." >&2
        echo "       If MFEM now has the fix, remove the patch from $PATCH_DIR." >&2
        exit 1
    fi
done

if [[ $KEEP -eq 0 ]]; then
    rm -rf "$BUILD_DIR"
fi

cmake "${CMAKE_ARGS[@]}"

cmake --build "$BUILD_DIR" -j "$NJOBS"
[[ $BUILD_EXAMPLES -eq 1 ]] && cmake --build "$BUILD_DIR" -t examples -j "$NJOBS"
[[ $BUILD_MINIAPPS -eq 1 ]] && cmake --build "$BUILD_DIR" -t miniapps -j "$NJOBS"
[[ $BUILD_TESTS    -eq 1 ]] && cmake --build "$BUILD_DIR" -t tests    -j "$NJOBS"

if [[ $MODE == serial && $BUILD_GLVIS -eq 1 ]]; then
    if [[ -d $DEV/glvis ]]; then
        GLVIS_BUILD=$DEV/glvis_build
        echo "========================================================"
        echo " GLVis"
        echo " build dir: $GLVIS_BUILD$( [[ $KEEP -eq 1 ]] && echo ' (kept)' || echo ' (fresh)')"
        echo "========================================================"
        if [[ $KEEP -eq 0 ]]; then
            rm -rf "$GLVIS_BUILD"
        fi
        cmake -S "$DEV/glvis" -B "$GLVIS_BUILD" \
              -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
              -DMFEM_DIR="$BUILD_DIR"
        cmake --build "$GLVIS_BUILD" -j "$NJOBS"
    else
        echo "note: no GLVis source at $DEV/glvis, skipping GLVis"
    fi
fi

echo "Done. Build files are in $BUILD_DIR"
