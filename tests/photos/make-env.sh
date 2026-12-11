#!/bin/bash
# The env file the photo harness serves the functions with: a random
# PHOTO_PURGE_TOKEN, made fresh per run (as tests/push/make-env.sh makes its
# secret), so no token is ever written into the repo.
#
#   bash tests/photos/make-env.sh > /tmp/photos.env
echo "PHOTO_PURGE_TOKEN=$(openssl rand -hex 32)"
