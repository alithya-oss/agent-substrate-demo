# syntax=docker/dockerfile:1.7
# TechDocs build environment: MkDocs with mkdocs-techdocs-core and mkdocs-likec4,
# LikeC4 CLI (Node 24) and graphviz. Used by CI and for local builds.
FROM node:24-trixie-slim@sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4

ARG VERSION=dev
ARG VCS_REF=unknown
ARG BUILD_DATE=1970-01-01T00:00:00Z

LABEL org.opencontainers.image.title="techdocs-build" \
      org.opencontainers.image.description="TechDocs build image with LikeC4 (Node 24, graphviz, mkdocs-likec4)" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.url="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.documentation="https://github.com/alithya-oss/agent-substrate-demo/tree/main/workspaces/backstage/techdocs-likec4" \
      org.opencontainers.image.authors="Alithya OSS" \
      org.opencontainers.image.vendor="Alithya" \
      org.opencontainers.image.licenses="Apache-2.0"

# Debian package versions follow the base image, pinned by digest above (DL3008).
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-venv graphviz git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

ENV VIRTUAL_ENV=/opt/venv PATH=/opt/venv/bin:$PATH
RUN python3 -m venv "$VIRTUAL_ENV" \
 && pip install --no-cache-dir mkdocs-techdocs-core==1.7.1 mkdocs-likec4==1.2.2

# Pinned and preinstalled so the build does not download the CLI at run time.
RUN npm install -g --no-fund --no-audit @techdocs/cli@1.15.0 likec4@1.61.1 \
 && npm cache clean --force

# UID 1000 is the `node` user of the base image (numeric for runAsNonRoot checks).
USER 1000:1000
WORKDIR /docs
ENTRYPOINT ["techdocs-cli"]
