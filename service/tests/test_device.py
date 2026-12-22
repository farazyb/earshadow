"""Bug guarded (review of the processing service): with the default device `auto` on a
machine without CUDA the service asked ctranslate2 for float16, which the CPU does
not offer, so every job failed although the docs promise "GPU when available".

The cuda counts are what ctranslate2.get_cuda_device_count() returns on a machine
with the GTX 1660 Ti and on one without a GPU.
"""
import pytest

from shadowing_service.transcribe import choose_device


@pytest.mark.parametrize("setting, cuda_devices, expected", [
    ("auto", 1, ("cuda", "float16")),
    ("auto", 0, ("cpu", "int8")),
    ("cuda", 1, ("cuda", "float16")),
    ("cpu", 1, ("cpu", "int8")),
])
def test_device_and_compute_type(setting, cuda_devices, expected):
    assert choose_device(setting, cuda_devices) == expected
