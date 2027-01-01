# shellcheck shell=bash disable=SC2154,SC2034
# JupyterLab, in the Python of the system, like science

install() {
    pip install --no-cache-dir "jupyterlab==$JUPYTERLAB_VER" "ipykernel==$IPYKERNEL_VER"
}
