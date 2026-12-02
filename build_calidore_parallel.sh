#!/bin/bash
# Parallel Calidore build; see build_calidore.sh for the options.
exec "$(dirname "$(readlink -f "$0")")/build_calidore.sh" parallel "$@"
