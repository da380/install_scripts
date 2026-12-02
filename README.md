# install_scripts

Scripts for setting up a dev machine and building the numerical stack
(PETSc-provided dependencies → MFEM → Calidore / mfemElasticity), plus a
couple of laptop-specific extras.

## Layout assumptions

Everything lives under one root, by default `~/dev`:

```
$DEV/
  petsc/                 PETSc source (clone of gitlab.com/petsc/petsc)
  petsc-install/         PETSc prefix install (MPI, hypre, metis, parmetis)
  mfem/                  MFEM source
  mfem_serial_build/     serial MFEM build tree
  mfem_parallel_build/   parallel MFEM build tree
  glvis/                 GLVis source (optional)
  glvis_build/           GLVis build tree
  gmsh/                  Gmsh source (optional)
  Calidore/              project source; builds in build_serial/, build_parallel/ (debug), build_parallel_opt/ (opt)
  mfemElasticity/        project source; builds likewise
```

## Install order on a fresh machine

1. `./apt_setup.sh` — system packages (deliberately no MPI/hypre/metis:
   PETSc builds those).
2. PETSc: clone it, then `cd $DEV/petsc && ~/dev/install_scripts/petsc-configure.py`,
   followed by the `make` / `make install` commands configure prints.
3. MFEM: `./build_mfem.sh serial` and/or `./build_mfem.sh parallel`
   (or the `mfem_serial.sh` / `mfem_parallel.sh` wrappers). The serial
   build also builds GLVis when `$DEV/glvis` exists.
4. `./gmsh_setup.sh` — Gmsh from source with OCC/FLTK (optional).
   Optional dependencies (SUNDIALS, libCEED, CUDA) come before this
   step: see "Optional dependencies" below.
5. Projects: `./build_calidore_serial.sh`, `./build_calidore_parallel.sh`,
   `./build_elasticity_serial.sh`, `./build_elasticity_parallel.sh`
   (all thin wrappers around `build_project.sh`; `-h` shows the options).

### One-shot: `install_calidore.sh`

Everything Calidore needs, then Calidore, from one command: it clones
the sources that are missing, gets a recent CMake if the system's is too
old, and then runs the scripts above in order.

```sh
./install_calidore.sh --profile opt -p         # PETSc -> MFEM -> Calidore, serial
                                               # and parallel, with the Python tooling
./install_calidore.sh --profile opt --sundials --ceed -r
./install_calidore.sh --profile cuda --ceed --reuse   # the GPU stack beside it
./install_calidore.sh --serial-only --prefix ~/calidore
./install_calidore.sh -n ...                   # the plan, nothing built
```

| Option | Effect |
|---|---|
| `--profile debug\|opt\|cuda` | the parallel stack (`STACK_PROFILE`); `cuda` builds the opt PETSc, hypre for CUDA, and MFEM and Calidore on it |
| `--sundials`, `--ceed` | with SUNDIALS, with libCEED (`USE_SUNDIALS=1`, `USE_CEED=1`) |
| `--glvis` | clone GLVis too (built with the serial MFEM when its source is there) |
| `--serial-only`, `--parallel-only` | one of the two builds only; `--serial-only` needs no PETSc |
| `--mfem-extras` | MFEM's examples, miniapps and unit tests too (left out by default) |
| `--apt` | run `apt_setup.sh` first (sudo) |
| `-p`, `--poetry` | make or update Calidore's poetry environment |
| `-r`, `--run-tests` | run Calidore's tests after each of its builds |
| `--prefix DIR` | `cmake --install` Calidore there |
| `--reuse` | skip a dependency already built or installed; build Calidore incrementally |
| `--skip-petsc`, `--skip-mfem`, `--skip-calidore` | leave a layer out |

Sources are cloned under `$DEV` at the versions in `common.sh`
(`PETSC_VERSION`, `MFEM_VERSION`, `CALIDORE_VERSION`, ...; SUNDIALS,
libCEED and hypre by their own scripts); a source directory that is
there is used as it is and never updated. The plan is printed first and
what can be known to be missing (a compiler, `nvcc`, poetry) stops the
run before anything is built. Without `--reuse` every stage is built
afresh, PETSc included. mfemElasticity is not built by it.

### Seeing what a script will do

`build_mfem.sh`, `build_project.sh` (and its wrappers) and
`install_calidore.sh` all take `-n` / `--dry-run`: they print the resolved
configuration — paths, compilers, option defaults, and the exact cmake
command — and exit without building anything. `petsc-configure.py -n`
likewise prints the configure options and exits; without `-n` it prints
them before configuring.

## Build profiles: `STACK_PROFILE=debug|opt` (and `cuda`, below)

The parallel stack (PETSc's MPICH + hypre + metis/parmetis, and the
parallel MFEM on top) comes in two profiles, side by side:

| | `debug` (default) | `opt` |
|---|---|---|
| PETSc | `--with-debugging`, `-g -O` | `--with-debugging=0`, `-O3 -march=native` |
| MPICH device | `ch3:sock` (TCP, even within a node) + debug code | `ch3:nemesis` (shared memory) |
| hypre | `-g -O1` | `-O3 -march=native` |
| PETSc install | `$DEV/petsc-install` | `$DEV/petsc-opt-install` |
| PETSc arch | `arch-debug` | `arch-opt` |
| parallel MFEM | `$DEV/mfem_parallel_build` | `$DEV/mfem_parallel_opt_build` |

PETSc chooses the MPICH device from its debugging flag, so a debug
stack is slow for anything communication- or AMG-heavy: use `opt` for
benchmarks and timings, `debug` for gdb/valgrind through MPI and hypre.
Select it with `export STACK_PROFILE=opt` (shell or `local.env`; a
`local.env` default written as `export STACK_PROFILE=${STACK_PROFILE:-opt}`
still lets a single command choose, e.g. `STACK_PROFILE=debug
./build_calidore.sh parallel`); `petsc-configure.py` also takes `--opt` /
`--debug`. The serial MFEM does not depend on PETSc and is shared.

The profile also sets the CMake build type of the parallel MFEM and the
projects' parallel builds: Debug for `debug` (MFEM's `MFEM_DEBUG`
assertions on), Release for `opt`; `-g` / `--release` on
`build_mfem.sh` and `build_*.sh` override it. The shared serial builds
default to Release.

Under `opt` Calidore's parallel build is also configured with
`-DCALIDORE_NATIVE_KERNELS=ON`: its matrix-free kernels are then compiled
for this machine, like PETSc and hypre, and are two to three times
faster on tetrahedra.

The two profiles' project builds live side by side too: the parallel
build goes to `<project>/build_parallel/` (debug) or
`<project>/build_parallel_opt/` (opt), each against its own MFEM and
PETSc; the serial build (`build_serial/`) is shared. Set
`PROJECT_BUILD_DIR=<dir>` to build somewhere else.

## Optional dependencies

Calidore needs none of these; each adds something, and each is switched
on by a variable in the environment or `local.env`, read by every build
script:

| Switch | Adds | Built by | What Calidore gains |
|---|---|---|---|
| `STACK_PROFILE=opt` | an optimised PETSc/MPICH/hypre | `petsc-configure.py --opt` | timings worth having; its kernels compiled for this machine (`CALIDORE_NATIVE_KERNELS`) |
| `STACK_PROFILE=cuda` | hypre and MFEM for CUDA | `build_hypre_cuda.sh` | the devices `cuda` (and, with libCEED, `ceed-cuda`) |
| `USE_CEED=1` | libCEED | `build_libceed.sh` | its forms applied as libCEED operators (`ceed-cpu`, `ceed-cuda`) |
| `USE_SUNDIALS=1` | SUNDIALS (CVODES) | `build_sundials.sh` | the continuous adjoint by CVODES (`cvodes_adjoint.hpp`), a reference for the discrete ones |

They combine: the order is always PETSc, then the dependency's own
script, then `build_mfem.sh parallel`, then `build_calidore.sh parallel`,
with the same variables set throughout. `-n` on any script shows what it
would use. The sections below give the detail of each.

System packages Calidore itself needs beyond MFEM's are in
`apt_setup.sh`: netCDF-C (`libnetcdf-dev`) for the model files, Doxygen
for the documentation. Its Python tooling is a poetry environment
(`build_calidore.sh ... --poetry-install`, Notes below).

## GPU builds: `STACK_PROFILE=cuda`

A third profile, beside `debug` and `opt`, for an MFEM that runs on an
NVIDIA card. It reuses the `opt` PETSc install for MPI and metis, and
adds a hypre of its own, since PETSc's is a host build:

| | `cuda` |
|---|---|
| MPI, metis | the `opt` PETSc install, `$DEV/petsc-opt-install` |
| hypre | built for CUDA by `build_hypre_cuda.sh`, in `$DEV/hypre-cuda-install` (source `$DEV/hypre`, cloned at `$HYPRE_CUDA_VERSION`) |
| parallel MFEM | `MFEM_USE_CUDA`, `$DEV/mfem_parallel_cuda_build` |
| projects | `<project>/build_parallel_cuda/` |

```sh
export STACK_PROFILE=cuda CUDA_DIR=/usr/local/cuda-12.6
./build_hypre_cuda.sh -j 16
./build_mfem.sh parallel -j 16
./build_calidore.sh parallel -j 16
```

- `CUDA_DIR` is the toolkit to build with (default `/usr/local/cuda`).
  It need not be the newest installed: hypre has to compile against it,
  and hypre 3.2.0 does with CUDA 12.6 and does not with 13.5.
- `CUDA_ARCH` is the card's compute capability (`sm_86`, ...); it is
  asked of `nvidia-smi` when unset.
- A CUDA build of MFEM still runs on the host: the device is chosen at
  run time (`cpu`, `cuda`), and hypre follows it. So the projects' whole
  test suites run on this stack as on the others.
- The MFEM build for CUDA is slow (about 40 minutes at `-j 16`), the
  CUDA compiler being slow on MFEM's templated kernels.
- `build_project.sh` configures the projects with
  `CMAKE_NO_SYSTEM_FROM_IMPORTED=ON` under this profile. The MPI wrapper
  adds `-I<PETSc install>/include`, where PETSc's host hypre headers
  are, and a compiler searches `-I` before `-isystem`; without the
  setting a project is compiled against the wrong `HYPRE_config.h`,
  takes hypre to be on the host, and solves slowly with no error.
- Run-time: the CUDA libraries have to be found, e.g.
  `export LD_LIBRARY_PATH=$CUDA_DIR/lib64:$LD_LIBRARY_PATH`.

## libCEED: `USE_CEED=1`

Optional, with any profile. libCEED applies finite-element operators
with no matrix, on tensor-product and simplex elements, with backends
tuned for hosts and for GPUs; Calidore uses it, when MFEM has it, for its
partial-assembly operators.

```sh
./build_libceed.sh -j 16          # --cuda for its GPU backends
                                  # (the default under STACK_PROFILE=cuda)
USE_CEED=1 ./build_mfem.sh parallel -j 16
```

`build_libceed.sh` clones libCEED to `$CEED_DIR` (default
`$DEV/libCEED`) and builds it there, in its own tree; `USE_CEED=1`
makes `build_mfem.sh` configure MFEM with `MFEM_USE_CEED` against it,
and the projects pick that up from MFEM. A libCEED with CUDA backends
needs the CUDA runtime wherever it is loaded, host builds included, so
for a host-only stack build it with `--no-cuda`. Run-time: `libceed.so`
has to be found, e.g. `export LD_LIBRARY_PATH=$CEED_DIR/lib:$LD_LIBRARY_PATH`,
and the device is chosen as `ceed-cpu` or `ceed-cuda:/gpu/cuda/gen`.

## SUNDIALS: `USE_SUNDIALS=1`

Optional, for the parallel builds of any profile. Calidore uses it, when
MFEM has it, for the continuous adjoint integrated by CVODES; without
it that class is left out and its test says so.

```sh
export USE_SUNDIALS=1
./build_sundials.sh -j 16
./build_mfem.sh parallel -j 16        # -> $DEV/mfem_parallel_opt_sundials_build
./build_calidore.sh parallel -j 16    # -> Calidore/build_parallel_opt_sundials
```

`build_sundials.sh` clones SUNDIALS at `$SUNDIALS_VERSION` to
`$SUNDIALS_SOURCE` (default `$DEV/sundials`), builds it in
`$SUNDIALS_BUILD` with the stack's MPI wrapper and installs it to
`$SUNDIALS_INSTALL` (default `$DEV/sundials-install`). Unlike libCEED,
the switch gives MFEM and the projects build trees of their own, named
with `_sundials` after the profile's suffix, so the plain builds stay as
they are and the two can be compared. The serial builds are not
affected. One SUNDIALS install serves the profiles that share an MPI
(`opt` and `cuda`); the `debug` profile has another MPICH and needs its
own (`SUNDIALS_BUILD`, `SUNDIALS_INSTALL`).

## An old system CMake: `install_cmake.sh`

Calidore needs CMake ≥ 3.26. Where the system CMake is older and cannot be
upgraded, `./install_cmake.sh` puts a recent CMake and Ninja (pip
wheels) in a venv at `$DEV/tools/cmake-venv`; `common.sh` then puts its
`bin/` first on the PATH of every build script automatically. For an
interactive shell, add it to `PATH` yourself.

## Using these scripts on another machine

All paths and compilers are defaults in `common.sh`, overridable from
the environment — nothing needs editing:

```sh
export DEV=/scratch/david          # root directory
export MPICC=mpicc MPICXX=mpicxx   # e.g. use the cluster's MPI instead
                                   # of PETSc's MPICH
./build_mfem.sh parallel
```

Overridables: `DEV`, `STACK_PROFILE`, `PETSC_INSTALL`, `PETSC_ARCH`, `SERIAL_CC`, `SERIAL_CXX`,
`MPICC`, `MPICXX`, `MFEM_SERIAL_BUILD`, `MFEM_PARALLEL_BUILD`; for GPU
builds `CUDA_DIR`, `CUDA_ARCH`, `HYPRE_CUDA_SOURCE`, `HYPRE_CUDA_VERSION`,
`HYPRE_CUDA_INSTALL`; for libCEED `USE_CEED`, `CEED_DIR`; for SUNDIALS
`USE_SUNDIALS`, `SUNDIALS_SOURCE`, `SUNDIALS_VERSION`, `SUNDIALS_BUILD`,
`SUNDIALS_INSTALL`.
`petsc-configure.py` honours `DEV`, `PETSC_INSTALL` and
`PETSC_EXTRA_OPTIONS` too. For persistent per-machine settings, use
`local.env` (next section).

### Extra PETSc packages without editing the script

`petsc-configure.py` takes additional configure options two ways:

- One-off, on the command line (anything it does not recognise is
  forwarded to PETSc configure unchanged):

  ```sh
  cd $DEV/petsc && ~/dev/install_scripts/petsc-configure.py --download-hdf5=1
  ```

- Persistently, via `PETSC_EXTRA_OPTIONS` — a space-separated list,
  with shell quoting for options that contain spaces:

  ```sh
  export PETSC_EXTRA_OPTIONS="--download-netcdf=1 --download-hdf5=1"
  ```

  Put the export in `local.env` and `install_calidore.sh` picks it up
  automatically; when running `petsc-configure.py` by hand, export it
  in the shell (the script does not read `local.env` itself). Check
  with `petsc-configure.py -n`, which marks the extra options in the
  printed list.

## Persistent per-machine settings: `local.env`

Exporting variables in the shell works for one-off overrides, but they
are gone with the shell session. For settings a machine should always
use, create a file called `local.env` next to `common.sh` (i.e. in this
directory) and put the exports there:

```sh
# local.env on the cluster — plain shell, sourced not executed
export DEV=/scratch/david     # everything lives here instead of ~/dev
export MPICC=mpicc            # use the system MPI wrappers instead of
export MPICXX=mpic++          # the ones from the PETSc install
export POETRY_PYTHON=python3.12   # when the system python3 is older
                              # (poetry does not pick one up by itself)
```

How it works:

- `common.sh` sources `local.env` automatically (when it exists) at the
  start of every `build_*.sh` run, so there is nothing to activate.
- It is in `.gitignore`, so each machine keeps its own copy and `git
  pull` never touches or conflicts with it. It is also why a fresh clone
  has no `local.env` — create it only on machines that need overrides.
- Any of the overridables listed above can go in it. Anything left out
  falls back to the defaults in `common.sh`.
- Precedence quirk: `local.env` is sourced *before* the defaults are
  applied, so its exports also win over variables exported in the shell.
  `DEV=/tmp/x ./build_mfem.sh serial` will NOT override a `DEV` set in
  `local.env` — comment the line out there instead.
- `petsc-configure.py` is Python and does not read `local.env` itself;
  it only sees `DEV`/`PETSC_INSTALL` already exported in the
  environment. Export them in the shell when running it by hand, or run
  it via `install_calidore.sh`, which sources `local.env` and passes them on.
- To check what a script will actually use, run it with `-n`/`--dry-run`
  (see above): it prints the resolved paths and compilers and exits.

## Notes

- Calidore requires MFEM >= 4.9 and its configure fails on anything older
  (v4.10 is its reference version), so keep the `$DEV/mfem` clone
  reasonably current.
- Calidore's Python tooling (`meshes/`, `benchmarks/`, `earth_data/`)
  shares one poetry environment, the project of the repository root;
  the build scripts discover it and pass it to CMake, and
  `build_calidore_*.sh --poetry-install` makes or updates it first, with
  `$POETRY_PYTHON` (set `POETRY_PYTHON=python3.12` in `local.env` on a
  machine whose `python3` is older — poetry does not pick a newer
  interpreter by itself). Without the environment the benchmark and
  earth-data launchers fall back on `python3` and refuse to run. The
  resolution of the generated meshes can be changed with
  `build_calidore_*.sh --mesh-scale X` (smaller is finer).
- PETSc is used purely as a dependency provider (MPI, hypre, metis,
  parmetis); the parallel MFEM build sets `MFEM_USE_PETSC=OFF`, so MFEM
  is not coupled to the PETSc version. Optional I/O packages (netcdf,
  hdf5, gslib, ...) are commented out in `petsc-configure.py` — the MFEM
  builds don't enable the corresponding `MFEM_USE_*` options.
- `build_*.sh` wipe the build directory by default; pass `-k`/`--keep`
  for an incremental build.
- `patches/mfem/*.patch` are local patches to MFEM. `build_mfem.sh`
  applies each to `$DEV/mfem` before it configures, unless it is there
  already, and stops if one no longer applies; the clone then shows the
  change as an uncommitted diff. A patch is removed from the directory
  when the MFEM in use has the fix. Now:
  `psubmesh-shared-entity-order.patch`, which makes the ranks of a
  `ParSubMesh` hold their shared vertices and edges in one order (without
  it the spaces on a SubMesh of part of a mesh read from parts can be
  wrong on some partitions).
- Laptop-specific: `eduroam.sh` (Cambridge eduroam via nmcli; prompts
  for the username and token, never store them in the file).
