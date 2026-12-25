# shellcheck shell=bash disable=SC2034
# dev-sandbox config for the level 2 tests: a small image with its own names, so
# your images, volumes and ~/.dev-sandbox/<profile> are not touched.
# Loaded by lib.sh (dev-sandbox.sh --config …/test-profile.sh).

SANDBOX_BASE="${DSTEST_DIR:?run tests/podman/run.sh}/build"
BASE_IMAGE_NAME="dstest-base"
BASE_OS="${DSTEST_BASE_OS:-$BASE_OS}"
BASE_DNF_PACKAGES=(
    tini util-linux sudo procps-ng findutils diffutils hostname which
    openssh-server openssl nftables iproute curl python3
)
BASE_EXTERNAL_TOOLS=()

PROFILE_dstest_DESCRIPTION="level 2 tests"
PROFILE_dstest_USE_KRUN="${DSTEST_KRUN:-false}"
PROFILE_dstest_RAM=1024
ALL_PROFILES=(dstest)
