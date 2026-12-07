FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends motion curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*
CMD ["motion", "-n", "-c", "/etc/motion/motion.conf"]
