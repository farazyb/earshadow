FROM python:3.12-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
# The CUDA 12 runtime libraries ctranslate2 needs come from pip, so the image
# needs no CUDA base; the NVIDIA container toolkit supplies the driver.
RUN pip install --no-cache-dir -r requirements.txt \
    nvidia-cublas-cu12 "nvidia-cudnn-cu12==9.*"
ENV LD_LIBRARY_PATH=/usr/local/lib/python3.12/site-packages/nvidia/cublas/lib:/usr/local/lib/python3.12/site-packages/nvidia/cudnn/lib

COPY shadowing_service ./shadowing_service
# yt-dlp is replaced in place under TOOLS_DIR (on the volume) by
# POST /tools/update-yt-dlp or after a failed fetch; rebuilding also refreshes it.
ENV DATA_DIR=/data WHISPER_CACHE=/data/models TOOLS_DIR=/data/tools
VOLUME /data
EXPOSE 8765
CMD ["python", "-m", "shadowing_service.main"]
