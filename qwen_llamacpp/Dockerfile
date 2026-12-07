# Qwen3.5 Local Chat (llama.cpp) - Home Assistant app
#
# Base image: the official llama.cpp server image. It contains all CPU variants
# of the ggml backend and picks the best one for the host CPU when it starts
# (AVX2, AVX, SSE4.2, ...), so it also runs on old CPUs without AVX2.
#
# "server" is a rolling tag. To pin a specific llama.cpp build, use a build tag
# such as "server-b1234" (tag list:
# https://github.com/ggml-org/llama.cpp/pkgs/container/llama.cpp).
#
# The base image is written out explicitly because Supervisor 2026.04.0 and
# newer no longer passes BUILD_FROM to the build.
FROM ghcr.io/ggml-org/llama.cpp:server

USER root

LABEL org.opencontainers.image.title="Qwen3.5 Local Chat (llama.cpp)" \
      org.opencontainers.image.description="Qwen3.5-2B served locally by llama.cpp"

RUN apt-get update \
    && apt-get install -y --no-install-recommends jq curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY run.sh /run.sh
RUN chmod a+x /run.sh

# The base image defines its own ENTRYPOINT and HEALTHCHECK. Replace both: the
# first start downloads the model, during which /health cannot answer yet.
HEALTHCHECK --interval=15s --timeout=5s --start-period=60m --retries=3 CMD curl -fsS -o /dev/null http://127.0.0.1:8080/health || exit 1
ENTRYPOINT []
CMD ["/run.sh"]
