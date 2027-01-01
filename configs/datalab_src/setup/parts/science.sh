# shellcheck shell=bash disable=SC2154,SC2034
# Python packages from requirements.txt, for the Python of the system: every venv made with
# --system-site-packages sees them

install() {
    pip install --no-cache-dir -r "$SETUP/requirements.txt"
}
