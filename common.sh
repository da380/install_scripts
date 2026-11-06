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
#
# The two profiles live side by side: debug keeps the historical paths
# (petsc-install, mfem_parallel_build, <project>/build_parallel); opt uses
# petsc-opt-install, mfem_parallel_opt_build and <project>/build_parallel_opt.
# The serial MFEM and the projects' serial builds do not depend on PETSc
# and are shared.
: "${STACK_PROFILE:=debug}"
case $STACK_PROFILE in
    debug) _stack_suffix= ;;
    opt)   _stack_suffix=_opt ;;
    *) echo "error: STACK_PROFILE must be 'debug' or 'opt', got '$STACK_PROFILE'" >&2
       return 1 2>/dev/null || exit 1 ;;
esac

# PETSc prefix install; also provides MPI, hypre and metis for the
# parallel MFEM build.
: "${PETSC_INSTALL:=$DEV/petsc${_stack_suffix//_/-}-install}"
# PETSc build arch inside the source tree, one per profile.
: "${PETSC_ARCH:=arch-$STACK_PROFILE}"

# Compilers. On a machine with its own MPI (e.g. a cluster) override
# MPICC/MPICXX with the system wrappers.
: "${SERIAL_CC:=gcc}"
: "${SERIAL_CXX:=g++}"
: "${MPICC:=$PETSC_INSTALL/bin/mpicc}"
: "${MPICXX:=$PETSC_INSTALL/bin/mpic++}"

# CMake build type of the profile's parallel MFEM and project builds
# (build_mfem.sh, build_project.sh; -g / --release override).
case $STACK_PROFILE in
    debug) STACK_BUILD_TYPE=Debug ;;
    opt)   STACK_BUILD_TYPE=Release ;;
esac

# Suffix of the profile's parallel project build directory
# (build_project.sh): "" for debug, "_opt" for opt.
STACK_BUILD_SUFFIX=$_stack_suffix

# MFEM build trees that the downstream projects compile against.
: "${MFEM_SERIAL_BUILD:=$DEV/mfem_serial_build}"
: "${MFEM_PARALLEL_BUILD:=$DEV/mfem_parallel${_stack_suffix}_build}"
unset _stack_suffix

# The Python for the project's poetry environment (the root project,
# AdGIA's layout). Poetry needs >= 3.12 and does not pick a newer
# interpreter by itself: on a machine whose python3 is older, set
# POETRY_PYTHON=python3.12 (or a full path) here or in local.env.
: "${POETRY_PYTHON:=python3}"

# Build tools installed without root by install_cmake.sh (a recent
# CMake and Ninja in a venv), for machines whose system CMake is older
# than a project requires. Put first on the PATH when present.
if [[ -x $DEV/tools/cmake-venv/bin/cmake && :$PATH: != *":$DEV/tools/cmake-venv/bin:"* ]]; then
    export PATH=$DEV/tools/cmake-venv/bin:$PATH
fi
