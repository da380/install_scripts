#!/bin/bash
#
# A recent CMake and Ninja without root: pip wheels in a venv at
# $DEV/tools/cmake-venv. common.sh puts its bin/ first on the PATH of
# every build script when it exists, so nothing else needs changing.
# For machines whose system CMake is older than a project requires
# (Calidore needs >= 3.26) and where the system one cannot be upgraded.
#
#   install_cmake.sh [version spec]     default: 'cmake>=3.28,<4'
#
# For an interactive shell add the same directory to PATH yourself:
#   export PATH=$DEV/tools/cmake-venv/bin:$PATH

set -euo pipefail

source "$(dirname "$(readlink -f "$0")")/common.sh"

SPEC=${1:-'cmake>=3.28,<4'}
VENV=$DEV/tools/cmake-venv

"$POETRY_PYTHON" -m venv "$VENV"
"$VENV/bin/pip" install -q --upgrade pip
"$VENV/bin/pip" install -q "$SPEC" ninja
echo "cmake: $("$VENV/bin/cmake" --version | head -1) at $VENV/bin"
echo "ninja: $("$VENV/bin/ninja" --version) at $VENV/bin"
