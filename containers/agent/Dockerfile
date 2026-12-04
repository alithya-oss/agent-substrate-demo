# syntax=docker/dockerfile:1.7
FROM python:3.13-alpine@sha256:9ef1a599f863231c3d91e941389bfdc4a2d6070557243d54df1a4e57015b960e

ARG VERSION=dev
ARG VCS_REF=unknown
ARG BUILD_DATE=1970-01-01T00:00:00Z

LABEL org.opencontainers.image.title="alert-receiver-agent" \
      org.opencontainers.image.description="Alertmanager webhook receiver and remediation agent (self-healing demo)" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.url="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.documentation="https://github.com/alithya-oss/agent-substrate-demo/tree/main/containers/agent" \
      org.opencontainers.image.authors="Alithya OSS" \
      org.opencontainers.image.vendor="Alithya" \
      org.opencontainers.image.licenses="Apache-2.0"

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
# grpcio: relay.py calls SuspendActor on the Agent Substrate API (actor mode only).
RUN pip install --no-cache-dir pyyaml==6.0.2 grpcio==1.86.0
WORKDIR /app
COPY workspaces/agent/app/agent.py workspaces/agent/app/relay.py workspaces/agent/app/kubeproxy.py /app/

USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD ["python", "-c", "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8080/healthz',timeout=2)"]
ENTRYPOINT ["python", "/app/agent.py"]
