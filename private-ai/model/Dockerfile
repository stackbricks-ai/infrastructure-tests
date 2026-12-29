# Ollama without the graphics card files (several GB), for a machine that has no graphics card
FROM debian:trixie-slim
RUN apt-get update -qq && apt-get install -y -qq curl ca-certificates zstd >/dev/null \
 && curl -fsSL https://ollama.com/download/ollama-linux-amd64.tar.zst -o /tmp/o.tar.zst \
 && tar --zstd -xf /tmp/o.tar.zst -C /usr --exclude='*cuda*' --exclude='*mlx*' --exclude='*vulkan*' --exclude='*rocm*' \
 && truncate -s 0 /tmp/o.tar.zst && du -sh /usr/lib/ollama && /usr/bin/ollama --version
ENV OLLAMA_HOST=0.0.0.0
EXPOSE 11434
ENTRYPOINT ["/usr/bin/ollama"]
CMD ["serve"]
