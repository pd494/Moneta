#!/bin/sh
set -eu
echo "DEVELOPMENT_TEAM = $CI_TEAM_ID" > ../Team.xcconfig
