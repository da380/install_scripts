#!/bin/bash
#
# Shared configuration for the build scripts. Sourced, not executed.
#
# Every value is a default that can be overridden from the environment,
# so nothing here needs editing on another machine:
#
#   export DEV=/scratch/david MPICC=mpicc MPICXX=mpicxx
#   build_mfem.sh parallel
#
# Alternatively put the exports in local.env next to this file; it is
# sourced automatically and gitignored.

_common_dir=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
if [[ -f $_common_dir/local.env ]]; then
    # shellcheck source=/dev/null
    source "$_common_dir/local.env"
fi
unset _common_dir

# Root under which the sources and builds live.
: "${DEV:=$HOME/dev}"

# Build profile of the parallel stack (PETSc-provided MPICH + hypre +
# metis, and the parallel MFEM built on them):
#
#   debug  PETSc --with-debugging (COPTFLAGS -g -O). PETSc then builds
#          MPICH with the ch3:sock device (TCP sockets, even between
#          ranks on one node) and its debug/meminit code, and hypre at
#          -O1; the parallel MFEM and the projects' parallel builds are
#          CMake Debug (MFEM_DEBUG assertions). Good for gdb/valgrind
#          through the stack; slow to time.
#   opt    PETSc --with-debugging=0, -O3 -march=native. MPICH gets the
#          ch3:nemesis device (shared memory on a node); MFEM and the
#          projects are CMake Release. Use for benchmarking and
#          production runs.
##   cuda   The opt profile's PETSc install (for its MPI and metis) with a
#          hypre of its own built for CUDA (build_hypre_cuda.sh), a
#          parallel MFEM with MFEM_USE_CUDA on that hypre, and the
#          projects against it; all CMake Release. See "GPU builds" in
#          the README.
#
# The profiles live side by side: debug keeps the historical paths
# (petsc-install, mfem_parallel_build, <project>/build_parallel); opt uses
# petsc-opt-install, mfem_parallel_opt_build and <project>/build_parallel_opt;
# cuda uses hypre-cuda-install, mfem_parallel_cuda_build and
# <project>/build_parallel_cuda.
# The serial MFEM and the projects' serial builds do not depend on PETSc
# and are shared.
: "${STACK_PROFILE:=debug}"
# _petsc_profile: the profile whose PETSc install provides MPI and metis
# (cuda borrows opt's).
case $STACK_PROFILE in
    debug) _stack_suffix=;      _petsc_profile=debug ;;
    opt)   _stack_suffix=_opt;  _petsc_profile=opt ;;
    cuda)  _stack_suffix=_cuda; _petsc_profile=opt ;;
    *) echo "error: STACK_PROFILE must be 'debug', 'opt' or 'cuda', got '$STACK_PROFILE'" >&2
       return 1 2>/dev/null || exit 1 ;;
esac

# PETSc prefix install; also provides MPI, hypre and metis for the
# parallel MFEM build (the cuda profile takes MPI and metis from it and
# hypre from HYPRE_CUDA_INSTALL).
case $_petsc_profile in
    debug) : "${PETSC_INSTALL:=$DEV/petsc-install}" ;;
    opt)   : "${PETSC_INSTALL:=$DEV/petsc-opt-install}" ;;
esac
# PETSc build arch inside the source tree, one per PETSc profile.
: "${PETSC_ARCH:=arch-$_petsc_profile}"
unset _petsc_profile

# Compilers. On a machine with its own MPI (e.g. a cluster) override
# MPICC/MPICXX with the system wrappers.
: "${SERIAL_CC:=gcc}"
: "${SERIAL_CXX:=g++}"
: "${MPICC:=$PETSC_INSTALL/bin/mpicc}"
: "${MPICXX:=$PETSC_INSTALL/bin/mpic++}"

# SUNDIALS (optional, the parallel builds of any profile; README,
# "SUNDIALS"). USE_SUNDIALS=1 builds the parallel MFEM with
# MFEM_USE_SUNDIALS against the install at SUNDIALS_INSTALL
# (build_sundials.sh makes it), in build trees of its own beside the
# plain ones: mfem_parallel<profile>_sundials_build and
# <project>/build_parallel<profile>_sundials.
: "${USE_SUNDIALS:=0}"
: "${SUNDIALS_SOURCE:=$DEV/sundials}"
: "${SUNDIALS_VERSION:=v7.9.0}"
: "${SUNDIALS_BUILD:=$DEV/sundials-build}"
: "${SUNDIALS_INSTALL:=$DEV/sundials-install}"
[[ $USE_SUNDIALS -eq 1 ]] && _stack_suffix+=_sundials

# CMake build type of the profile's parallel MFEM and project builds
# (build_mfem.sh, build_project.sh; -g / --release override).
case $STACK_PROFILE in
    debug) STACK_BUILD_TYPE=Debug ;;
    opt)   STACK_BUILD_TYPE=Release ;;
    cuda)  STACK_BUILD_TYPE=Release ;;
esac

# Suffix of the profile's parallel project build directory
# (build_project.sh): "" for debug, "_opt" for opt, "_cuda" for cuda,
# each followed by "_sundials" under USE_SUNDIALS=1.
STACK_BUILD_SUFFIX=$_stack_suffix

# Sources that install_calidore.sh clones when they are absent: where
# from, and at which tag or branch (empty: the default branch).
: "${PETSC_REPO:=https://gitlab.com/petsc/petsc.git}"
: "${PETSC_VERSION:=v3.26.0}"
: "${MFEM_REPO:=https://github.com/mfem/mfem.git}"
: "${MFEM_VERSION:=v4.10}"
: "${GLVIS_REPO:=https://github.com/GLVis/glvis.git}"
: "${GLVIS_VERSION:=v4.4}"
: "${CALIDORE_REPO:=https://github.com/da380/Calidore.git}"
: "${CALIDORE_VERSION:=}"

# MFEM build trees that the downstream projects compile against.
: "${MFEM_SERIAL_BUILD:=$DEV/mfem_serial_build}"
: "${MFEM_PARALLEL_BUILD:=$DEV/mfem_parallel${_stack_suffix}_build}"
unset _stack_suffix

# GPU builds (STACK_PROFILE=cuda; README, "GPU builds").
#   CUDA_DIR            the CUDA toolkit to build with. Not always the
#                       newest installed: hypre has to compile against it.
#   CUDA_ARCH           the card's compute capability as sm_XY; asked of
#                       nvidia-smi when unset.
#   HYPRE_CUDA_SOURCE   hypre's source (build_hypre_cuda.sh clones it).
#   HYPRE_CUDA_VERSION  the tag it clones.
#   HYPRE_CUDA_INSTALL  where the CUDA hypre is installed.
: "${CUDA_DIR:=/usr/local/cuda}"
if [[ -z ${CUDA_ARCH:-} ]]; then
    _cap=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null | head -1)
    CUDA_ARCH=sm_${_cap//./}
    [[ $CUDA_ARCH == sm_ ]] && CUDA_ARCH=sm_70
    unset _cap
fi
: "${HYPRE_CUDA_SOURCE:=$DEV/hypre}"
: "${HYPRE_CUDA_VERSION:=v3.2.0}"
: "${HYPRE_CUDA_INSTALL:=$DEV/hypre-cuda-install}"

# libCEED (optional, any profile; README, "libCEED"). USE_CEED=1 builds
# MFEM with MFEM_USE_CEED against the libCEED at CEED_DIR
# (build_libceed.sh builds it there, in its own tree).
: "${USE_CEED:=0}"
: "${CEED_DIR:=$DEV/libCEED}"

# The Python for the project's poetry environment (the root project,
# Calidore's layout). Poetry needs >= 3.12 and does not pick a newer
# interpreter by itself: on a machine whose python3 is older, set
# POETRY_PYTHON=python3.12 (or a full path) here or in local.env.
: "${POETRY_PYTHON:=python3}"

# Build tools installed without root by install_cmake.sh (a recent
# CMake and Ninja in a venv), for machines whose system CMake is older
# than a project requires. Put first on the PATH when present.
if [[ -x $DEV/tools/cmake-venv/bin/cmake && :$PATH: != *":$DEV/tools/cmake-venv/bin:"* ]]; then
    export PATH=$DEV/tools/cmake-venv/bin:$PATH
fi
