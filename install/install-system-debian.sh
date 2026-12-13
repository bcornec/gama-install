#!/bin/bash

# Kill potentially stuck apt commands
killall -q apt

set -e
set -u
set -o pipefail

# Script to customize a Debian distribution so it's ready for GAMA usage
# This first part is distribution specific and should be adapted based on its nature

PKGLIST="perl ansible openssh-server psmisc git jq"

# Base packages required
apt update
apt install -y $PKGLIST
