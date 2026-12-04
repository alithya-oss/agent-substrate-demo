# syntax=docker/dockerfile:1.7
FROM oven/bun:1.4.5-alpine@sha256:da816670775f4c2b4e990b6b1847cf5540dcdc721a42033dd331ce7a88ba6a3b
ARG VERSION=dev
ARG VCS_REF=unknown
ARG BUILD_DATE=1970-01-01T00:00:00Z
LABEL org.opencontainers.image.title="actor-lifecycle" \
      org.opencontainers.image.description="Alertmanager to atenet-router relay for the agent actor, with idle suspend (self-healing demo)" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.url="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.documentation="https://github.com/alithya-oss/agent-substrate-demo/tree/main/workspaces/actor-lifecycle/containers/actor-lifecycle" \
      org.opencontainers.image.authors="Alithya OSS" \
      org.opencontainers.image.vendor="Alithya" \
      org.opencontainers.image.licenses="Apache-2.0"
# No runtime dependency: Bun runs the TypeScript sources directly. The transpiler cache is off
# because the root filesystem is read-only in the cluster.
ENV NODE_ENV=production BUN_RUNTIME_TRANSPILER_CACHE_PATH=0
WORKDIR /app
COPY workspaces/actor-lifecycle/package.json /app/
COPY workspaces/actor-lifecycle/src /app/src
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD ["bun", "-e", "const r = await fetch('http://127.0.0.1:8080/healthz'); process.exit(r.ok ? 0 : 1)"]
ENTRYPOINT ["bun", "src/main.ts"]
