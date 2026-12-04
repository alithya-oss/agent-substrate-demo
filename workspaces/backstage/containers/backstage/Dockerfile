# syntax=docker/dockerfile:1
#
# Backstage image of the demo: agent remediation card and LikeC4 in TechDocs.
# Build from the repository root (the image ships the demo catalog and docs):
#
#   docker build -f workspaces/backstage/containers/backstage/Dockerfile -t agent-substrate-demo/backstage .

ARG NODE_VERSION=24
# Multi-arch index digest of node:24-trixie-slim (amd64 and arm64). Update both together.
ARG NODE_DIGEST=sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4

# ---- Stage 1: build ---------------------------------------------------------
FROM node:${NODE_VERSION}-trixie-slim@${NODE_DIGEST} AS build

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Build tools for the native modules (better-sqlite3, isolated-vm). Debian
# package versions follow the pinned base image.
# hadolint ignore=DL3008
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update \
    && apt-get install -y --no-install-recommends python3 g++ make libsqlite3-dev

USER 1000:1000
WORKDIR /home/node/app

COPY --chown=1000:1000 workspaces/backstage/ ./
RUN --mount=type=cache,target=/home/node/.yarn/berry,sharing=locked,uid=1000,gid=1000 \
    yarn install --immutable

RUN yarn tsc \
    && yarn build:backend \
    && mkdir packages/backend/dist/skeleton packages/backend/dist/bundle \
    && tar xzf packages/backend/dist/skeleton.tar.gz -C packages/backend/dist/skeleton \
    && tar xzf packages/backend/dist/bundle.tar.gz -C packages/backend/dist/bundle

# ---- Stage 2: runtime -------------------------------------------------------
FROM node:${NODE_VERSION}-trixie-slim@${NODE_DIGEST}

ARG LIKEC4_VERSION=1.61.1
ARG MKDOCS_TECHDOCS_CORE_VERSION=1.7.1
ARG MKDOCS_LIKEC4_VERSION=1.2.2

ARG VERSION=dev
ARG VCS_REF=unknown
ARG BUILD_DATE=1970-01-01T00:00:00Z

LABEL org.opencontainers.image.title="agent-substrate-demo/backstage" \
      org.opencontainers.image.description="Backstage with the agent remediation card and LikeC4 in TechDocs" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.url="https://github.com/alithya-oss/agent-substrate-demo" \
      org.opencontainers.image.documentation="https://github.com/alithya-oss/agent-substrate-demo/tree/main/workspaces/backstage/containers/backstage" \
      org.opencontainers.image.authors="Alithya OSS" \
      org.opencontainers.image.vendor="Alithya" \
      org.opencontainers.image.licenses="Apache-2.0"

# TechDocs is generated in the container (runIn: local): mkdocs, the LikeC4
# plugin, its CLI and graphviz. Python and npm packages are pinned above.
# hadolint ignore=DL3008
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update \
    && apt-get install -y --no-install-recommends libsqlite3-dev python3 python3-venv graphviz \
    && python3 -m venv /opt/mkdocs \
    && /opt/mkdocs/bin/pip install --no-cache-dir \
       "mkdocs-techdocs-core==${MKDOCS_TECHDOCS_CORE_VERSION}" \
       "mkdocs-likec4==${MKDOCS_LIKEC4_VERSION}" \
    && npm install --global "likec4@${LIKEC4_VERSION}" \
    && npm cache clean --force \
    && rm -rf /var/lib/apt/lists/*
ENV PATH=/opt/mkdocs/bin:$PATH

USER 1000:1000
WORKDIR /app

COPY --from=build --chown=1000:1000 /home/node/app/.yarn ./.yarn
COPY --from=build --chown=1000:1000 /home/node/app/.yarnrc.yml /home/node/app/backstage.json ./
COPY --from=build --chown=1000:1000 /home/node/app/yarn.lock /home/node/app/package.json /home/node/app/packages/backend/dist/skeleton/ ./

RUN --mount=type=cache,target=/home/node/.yarn/berry,sharing=locked,uid=1000,gid=1000 \
    yarn workspaces focus --all --production

COPY --from=build --chown=1000:1000 /home/node/app/packages/backend/dist/bundle/ ./
COPY --from=build --chown=1000:1000 /home/node/app/app-config.yaml /home/node/app/app-config.production.yaml ./
COPY --from=build --chown=1000:1000 /home/node/app/examples ./examples

# Demo catalog: the services, the agent, its actor-mode components and the documentation of this repository.
COPY --chown=1000:1000 catalog-info.yaml mkdocs.yml ./demo/
COPY --chown=1000:1000 docs ./demo/docs
# Full LikeC4 viewer, embedded on the Architecture page of TechDocs.
RUN sh ./demo/docs/architecture/build-viewer.sh ./demo/docs/architecture/viewer
COPY --chown=1000:1000 workspaces/services/catalog-info.yaml workspaces/services/runbooks ./demo/services/
COPY --chown=1000:1000 workspaces/agent/catalog-info.yaml ./demo/agent/
COPY --chown=1000:1000 workspaces/actor-lifecycle/catalog-info.yaml ./demo/actor-lifecycle/
COPY --chown=1000:1000 workspaces/actor-kube-apiserver-proxy/catalog-info.yaml ./demo/actor-kube-apiserver-proxy/

ENV NODE_ENV=production
EXPOSE 7007

CMD ["node", "packages/backend", "--config", "app-config.yaml", "--config", "app-config.production.yaml"]
