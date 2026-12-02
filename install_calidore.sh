#!/bin/bash
#
# Everything Calidore needs, then Calidore, in one go:
#
#   sources     cloned under $DEV when absent (PETSc, MFEM, Calidore;
#               GLVis with --glvis; the optional ones by their scripts)
#   CMake       a recent one in a venv when the system's is too old
#   PETSc       configure + make + install: MPI, hypre, metis
#   optional    SUNDIALS (--sundials), libCEED (--ceed), hypre for CUDA
#               (--profile cuda)
#   MFEM        serial and parallel
#   Calidore    serial and parallel, optionally tested and installed
#
# Each stage is one of the other scripts here, which stay the way to
# rebuild a single layer. -n shows the whole plan and builds nothing.

set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "$0")")

usage() {
    cat <<USAGE
Usage: $(basename "$0") [options]

What to build:
      --profile P     the parallel stack: debug, opt or cuda (default:
                      \$STACK_PROFILE, else debug). cuda builds the opt
                      PETSc, a hypre for CUDA, and MFEM and Calidore on it
      --sundials      with SUNDIALS (the adjoint by CVODES); the parallel
                      MFEM and Calidore go to build trees of their own,
                      named ..._sundials
      --ceed          with libCEED (with its CUDA backends under
                      --profile cuda)
      --glvis         clone GLVis too; it is built with the serial MFEM
                      whenever its source is there
      --serial-only   no MPI: MFEM and Calidore serial, no PETSc
      --parallel-only skip the serial MFEM and Calidore
      --mfem-extras   also build MFEM's examples, miniapps and unit tests

Around the build:
      --apt           first install the system packages (apt_setup.sh;
                      asks for sudo)
  -p, --poetry        make or update Calidore's poetry environment (its
                      Python tooling: meshes, benchmarks, earth data)
  -r, --run-tests     run Calidore's tests after each of its builds
      --prefix DIR    install Calidore there (cmake --install; the
                      parallel build, or the serial one with
                      --serial-only)

Reusing what is there:
      --reuse         skip a dependency that is already built or
                      installed, and build Calidore incrementally
      --skip-petsc    do not build PETSc (use the install as it is)
      --skip-mfem     do not build MFEM (nor the optional dependencies)
      --skip-calidore stop before Calidore

  -j, --jobs N        parallel build jobs (default: all cores, $(nproc))
  -n, --dry-run       print the configuration and the plan, build nothing
  -h, --help          this message

Paths, compilers and the versions cloned come from common.sh and can be
overridden from the environment or local.env (DEV, CUDA_DIR,
PETSC_VERSION, MFEM_VERSION, CALIDORE_VERSION, POETRY_PYTHON, ...).
A source directory that exists is used as it is, never updated.

Examples:
  $(basename "$0") --profile opt -p -j 16
  $(basename "$0") --profile cuda --ceed --reuse -j 16
  $(basename "$0") --serial-only --prefix ~/calidore
USAGE
}

NJOBS=$(nproc)
PROFILE=
WITH_SUNDIALS=0
WITH_CEED=0
WITH_GLVIS=0
DO_SERIAL=1
DO_PARALLEL=1
MFEM_EXTRAS=0
DO_APT=0
DO_POETRY=0
RUN_TESTS=0
PREFIX=
REUSE=0
DO_PETSC=1
DO_MFEM=1
DO_CALIDORE=1
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case $1 in
        --profile)       PROFILE=$2; shift ;;
        --sundials)      WITH_SUNDIALS=1 ;;
        --ceed)          WITH_CEED=1 ;;
        --glvis)         WITH_GLVIS=1 ;;
        --serial-only)   DO_PARALLEL=0 ;;
        --parallel-only) DO_SERIAL=0 ;;
        --mfem-extras)   MFEM_EXTRAS=1 ;;
        --apt)           DO_APT=1 ;;
        -p|--poetry)     DO_POETRY=1 ;;
        -r|--run-tests)  RUN_TESTS=1 ;;
        --prefix)        PREFIX=$2; shift ;;
        --reuse)         REUSE=1 ;;
        --skip-petsc)    DO_PETSC=0 ;;
        --skip-mfem)     DO_MFEM=0 ;;
        --skip-calidore) DO_CALIDORE=0 ;;
        -j|--jobs)       NJOBS=$2; shift ;;
        -n|--dry-run)    DRY_RUN=1 ;;
        -h|--help)       usage; exit 0 ;;
        *) echo "error: unknown option '$1'" >&2; usage; exit 1 ;;
    esac
    shift
done
if [[ $DO_SERIAL -eq 0 && $DO_PARALLEL -eq 0 ]]; then
    echo "error: --serial-only and --parallel-only together leave nothing" >&2
    exit 1
fi

# The options become the switches the other scripts read; common.sh then
# resolves every path from them (an option wins over the environment,
# and over a local.env that sets its defaults as VAR=${VAR:-value}).
[[ -n $PROFILE ]] && export STACK_PROFILE=$PROFILE
[[ $WITH_SUNDIALS -eq 1 ]] && export USE_SUNDIALS=1
[[ $WITH_CEED -eq 1 ]] && export USE_CEED=1
source "$SCRIPT_DIR/common.sh"
if [[ -n $PROFILE && $STACK_PROFILE != "$PROFILE" ]]; then
    echo "error: --profile $PROFILE, but local.env fixes STACK_PROFILE=$STACK_PROFILE" >&2
    exit 1
fi
if [[ $DO_PARALLEL -eq 0 ]]; then
    # Nothing of the parallel stack is built.
    DO_PETSC=0
    [[ $USE_SUNDIALS -eq 1 ]] && echo "note: SUNDIALS is for the parallel build; ignored with --serial-only"
    USE_SUNDIALS=0
fi
export STACK_PROFILE USE_SUNDIALS USE_CEED

# PETSc's source tree and build arch. PETSc's configure and make read
# these from the environment; petsc-configure.py reads DEV and
# PETSC_INSTALL there too (it cannot source local.env itself).
export PETSC_DIR=$DEV/petsc
export PETSC_ARCH DEV PETSC_INSTALL
export MAKE_NP=$NJOBS

CALIDORE_DIR=$DEV/Calidore
CALIDORE_PARALLEL_BUILD=$CALIDORE_DIR/build_parallel$STACK_BUILD_SUFFIX
CALIDORE_SERIAL_BUILD=$CALIDORE_DIR/build_serial

# ---------------------------------------------------------------- plan
# A stage has a name, a test of whether its product is there already,
# and a function that builds it. With --reuse a stage whose product is
# there is skipped.
PLAN=()        # lines for the summary
RUN_NAMES=()   # stages that run, in order
declare -A RUN_CMD

have_cmake() {
    command -v cmake >/dev/null || return 1
    local v
    v=$(cmake --version | awk 'NR==1 {print $3}')
    [[ $(printf '%s\n' 3.26 "$v" | sort -V | head -1) == 3.26 ]]
}

stage() {  # stage <name> <present: 0|1> <function>
    local name=$1 present=$2 fn=$3
    if [[ $REUSE -eq 1 && $present -eq 1 ]]; then
        PLAN+=("  reuse   $name")
    else
        PLAN+=("  build   $name")
        RUN_NAMES+=("$name")
        RUN_CMD[$name]=$fn
    fi
}
there() { [[ -e $1 ]] && echo 1 || echo 0; }

source_of() {  # source_of <name> <dir> <repo> <version>
    if [[ -d $2 ]]; then
        PLAN+=("  source  $1: $2 (present, used as it is)")
    else
        PLAN+=("  clone   $1: $3${4:+ at $4} -> $2")
        RUN_NAMES+=("clone $1")
        RUN_CMD["clone $1"]="clone_one $2 $3 $4"
    fi
}
clone_one() {  # clone_one <dir> <repo> [version]
    git clone ${3:+--branch "$3"} --depth 1 "$2" "$1"
}

MFEM_OPTS=(-j "$NJOBS")
[[ $MFEM_EXTRAS -eq 0 ]] && MFEM_OPTS+=(--no-examples --no-miniapps --no-tests)

do_apt()        { "$SCRIPT_DIR/apt_setup.sh"; }
do_cmake()      { "$SCRIPT_DIR/install_cmake.sh"; export PATH=$DEV/tools/cmake-venv/bin:$PATH; }
do_petsc()      { ( cd "$PETSC_DIR" && "$SCRIPT_DIR/petsc-configure.py" \
                    && make all MAKE_NP="$NJOBS" && make install ); }
do_sundials()   { "$SCRIPT_DIR/build_sundials.sh" -j "$NJOBS"; }
do_hypre_cuda() { "$SCRIPT_DIR/build_hypre_cuda.sh" -j "$NJOBS"; }
do_ceed()       { "$SCRIPT_DIR/build_libceed.sh" -j "$NJOBS"; }
do_mfem_s()     { "$SCRIPT_DIR/build_mfem.sh" serial "${MFEM_OPTS[@]}"; }
do_mfem_p()     { "$SCRIPT_DIR/build_mfem.sh" parallel "${MFEM_OPTS[@]}"; }

POETRY_PENDING=$DO_POETRY
calidore() {  # calidore serial|parallel <build dir>
    local opts=(-j "$NJOBS")
    [[ $REUSE -eq 1 && -f $2/CMakeCache.txt ]] && opts+=(--keep)
    # The poetry environment is the project's, not a build's: once.
    if [[ $POETRY_PENDING -eq 1 ]]; then opts+=(--poetry-install); POETRY_PENDING=0; fi
    "$SCRIPT_DIR/build_calidore.sh" "$1" "${opts[@]}"
    if [[ $RUN_TESTS -eq 1 ]]; then
        # The MPI tests take up to four ranks each.
        local tj=$NJOBS
        [[ $1 == parallel ]] && tj=$(( NJOBS / 4 ))
        ctest --test-dir "$2" -j "$(( tj > 0 ? tj : 1 ))" --output-on-failure
    fi
}
do_calidore_s() { calidore serial "$CALIDORE_SERIAL_BUILD"; }
do_calidore_p() { calidore parallel "$CALIDORE_PARALLEL_BUILD"; }
do_install()    {
    local b=$CALIDORE_PARALLEL_BUILD
    [[ $DO_PARALLEL -eq 0 ]] && b=$CALIDORE_SERIAL_BUILD
    cmake --install "$b" --prefix "$PREFIX"
}

[[ $DO_APT -eq 1 ]] && stage "system packages (apt, sudo)" 0 do_apt

if [[ $DO_PETSC -eq 1 ]]; then
    source_of PETSc "$PETSC_DIR" "$PETSC_REPO" "$PETSC_VERSION"
fi
if [[ $DO_MFEM -eq 1 ]]; then
    source_of MFEM "$DEV/mfem" "$MFEM_REPO" "$MFEM_VERSION"
    [[ $WITH_GLVIS -eq 1 && $DO_SERIAL -eq 1 ]] \
        && source_of GLVis "$DEV/glvis" "$GLVIS_REPO" "$GLVIS_VERSION"
fi
if [[ $DO_CALIDORE -eq 1 ]]; then
    source_of Calidore "$CALIDORE_DIR" "$CALIDORE_REPO" "$CALIDORE_VERSION"
fi

if ! have_cmake; then
    stage "CMake >= 3.26 in $DEV/tools/cmake-venv" 0 do_cmake
fi

if [[ $DO_PETSC -eq 1 ]]; then
    stage "PETSc ($PETSC_ARCH) -> $PETSC_INSTALL" "$(there "$PETSC_INSTALL/lib/libHYPRE.so")" do_petsc
fi
if [[ $DO_MFEM -eq 1 ]]; then
    [[ $USE_SUNDIALS -eq 1 ]] \
        && stage "SUNDIALS -> $SUNDIALS_INSTALL" "$(there "$SUNDIALS_INSTALL/include/cvodes/cvodes.h")" do_sundials
    [[ $DO_PARALLEL -eq 1 && $STACK_PROFILE == cuda ]] \
        && stage "hypre for CUDA -> $HYPRE_CUDA_INSTALL" "$(there "$HYPRE_CUDA_INSTALL/include/HYPRE_config.h")" do_hypre_cuda
    [[ $USE_CEED -eq 1 ]] \
        && stage "libCEED -> $CEED_DIR" "$(there "$CEED_DIR/lib/libceed.so")" do_ceed
    [[ $DO_SERIAL -eq 1 ]] \
        && stage "MFEM serial -> $MFEM_SERIAL_BUILD" "$(there "$MFEM_SERIAL_BUILD/MFEMConfig.cmake")" do_mfem_s
    [[ $DO_PARALLEL -eq 1 ]] \
        && stage "MFEM parallel -> $MFEM_PARALLEL_BUILD" "$(there "$MFEM_PARALLEL_BUILD/MFEMConfig.cmake")" do_mfem_p
fi
if [[ $DO_CALIDORE -eq 1 ]]; then
    [[ $DO_SERIAL -eq 1 ]]   && stage "Calidore serial -> $CALIDORE_SERIAL_BUILD" 0 do_calidore_s
    [[ $DO_PARALLEL -eq 1 ]] && stage "Calidore parallel -> $CALIDORE_PARALLEL_BUILD" 0 do_calidore_p
    [[ -n $PREFIX ]]         && stage "install Calidore -> $PREFIX" 0 do_install
fi

echo "========================================================"
echo " Calidore and its dependencies"
echo " DEV: $DEV"
echo " profile: $STACK_PROFILE | SUNDIALS $USE_SUNDIALS | libCEED $USE_CEED"
echo " serial compilers: $SERIAL_CC / $SERIAL_CXX"
[[ $DO_PARALLEL -eq 1 ]] && echo " MPI compilers: $MPICC / $MPICXX"
[[ $STACK_PROFILE == cuda && $DO_PARALLEL -eq 1 ]] && echo " cuda: $CUDA_DIR ($CUDA_ARCH)"
echo " jobs: $NJOBS | poetry $DO_POETRY | tests $RUN_TESTS"
echo " plan:"
printf '%s\n' "${PLAN[@]}"
echo "========================================================"

# ---------------------------------------------------------- the checks
# Everything that can be known to be missing is found now, not an hour
# into the PETSc build.
missing=0
need() { echo "error: $*" >&2; missing=1; }
command -v git >/dev/null || need "git is not on the PATH"
if [[ $DO_PARALLEL -eq 1 && $DO_PETSC -eq 0 && $DO_MFEM -eq 1 ]]; then
    command -v "$MPICXX" >/dev/null || need "PETSc is not being built, and there is no MPI compiler wrapper at $MPICXX"
fi
if [[ $DO_PARALLEL -eq 1 && $STACK_PROFILE == cuda && $DO_MFEM -eq 1 ]]; then
    [[ -x $CUDA_DIR/bin/nvcc ]] || need "no nvcc at $CUDA_DIR/bin (set CUDA_DIR)"
fi
if [[ $DO_CALIDORE -eq 1 && $DO_MFEM -eq 0 ]]; then
    [[ $DO_SERIAL -eq 0 || -f $MFEM_SERIAL_BUILD/MFEMConfig.cmake ]] \
        || need "--skip-mfem, but no serial MFEM at $MFEM_SERIAL_BUILD"
    [[ $DO_PARALLEL -eq 0 || -f $MFEM_PARALLEL_BUILD/MFEMConfig.cmake ]] \
        || need "--skip-mfem, but no parallel MFEM at $MFEM_PARALLEL_BUILD"
fi
if [[ $DO_POETRY -eq 1 && $DO_CALIDORE -eq 1 ]]; then
    command -v poetry >/dev/null || need "--poetry needs poetry on the PATH"
    command -v "$POETRY_PYTHON" >/dev/null || need "no Python at POETRY_PYTHON=$POETRY_PYTHON"
fi
if ! have_cmake; then
    "$POETRY_PYTHON" -c 'import venv, ensurepip' 2>/dev/null \
        || need "CMake is older than 3.26, and POETRY_PYTHON=$POETRY_PYTHON cannot make the venv for a newer one (python3-venv)"
fi
if [[ $DO_CALIDORE -eq 1 ]] && ! command -v nc-config >/dev/null \
        && [[ ! -f /usr/include/netcdf.h ]]; then
    echo "warning: netCDF-C (libnetcdf-dev) not found where expected; Calidore's configure needs it" >&2
fi

if [[ $DRY_RUN -eq 1 ]]; then
    [[ $missing -eq 1 ]] && echo "(the errors above would stop a real run)"
    echo "(dry run: nothing built; each build script also takes -n)"
    exit 0
fi
[[ $missing -eq 1 ]] && exit 1

# ------------------------------------------------------------- the run
mkdir -p "$DEV"
for name in "${RUN_NAMES[@]}"; do
    echo "========================================================"
    echo " Stage: $name"
    echo "========================================================"
    ${RUN_CMD[$name]}
done

echo "========================================================"
echo " Done: ${#RUN_NAMES[@]} stage(s)."
if [[ $DO_CALIDORE -eq 1 ]]; then
    [[ $DO_SERIAL -eq 1 ]]   && echo " Calidore serial:   $CALIDORE_SERIAL_BUILD"
    [[ $DO_PARALLEL -eq 1 ]] && echo " Calidore parallel: $CALIDORE_PARALLEL_BUILD (mpiexec: $(dirname "$MPICXX")/mpiexec)"
    [[ -n $PREFIX ]]         && echo " installed in:      $PREFIX"
fi
LIBS=
[[ $STACK_PROFILE == cuda && $DO_PARALLEL -eq 1 ]] && LIBS+=$CUDA_DIR/lib64:
[[ $USE_CEED -eq 1 ]] && LIBS+=$CEED_DIR/lib:
if [[ -n $LIBS ]]; then
    echo " To run, the libraries have to be found:"
    echo "   export LD_LIBRARY_PATH=$LIBS\$LD_LIBRARY_PATH"
fi
echo "========================================================"
