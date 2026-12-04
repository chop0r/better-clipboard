#!/bin/bash
# Numeric bundle build ordering: beta < stable, and the next patch > stable.
if [[ ! "$1" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-beta\.([0-9]+))?$ ]]; then
  echo 'Expected major.minor.patch[-beta.N]' >&2; exit 1
fi
BUNDLE_VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
revision="${BASH_REMATCH[5]:-99}"
BUILD_VERSION="$((10#${BASH_REMATCH[1]} * 100 + 10#${BASH_REMATCH[2]})).${BASH_REMATCH[3]}.$revision"
