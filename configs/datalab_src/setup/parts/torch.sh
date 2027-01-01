# shellcheck shell=bash disable=SC2154,SC2034
# PyTorch for the CPU (the packages on PyPI bring several GB for NVIDIA cards)

install() {
    pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu \
        "torch==$TORCH_VER" "torchvision==$TORCHVISION_VER"
    python3 -c 'import torch, torchvision; print("torch", torch.__version__, "torchvision", torchvision.__version__)'
}
