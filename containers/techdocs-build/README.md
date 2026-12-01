# TechDocs build image (`techdocs-build`)

Builds the TechDocs site of this repository with the LikeC4 views, outside Backstage (CI and local
checks). Contains `@techdocs/cli` 1.15.0, `mkdocs-techdocs-core` 1.7.1, `mkdocs-likec4` 1.2.2,
`likec4` 1.61.1 and graphviz on `node:24-trixie-slim` (pinned by digest). User `1000:1000`.
Entrypoint: `techdocs-cli`.

## Environment variables

None of its own. `build.sh` sets `HOME=/tmp` for the container user.

## Commands

```bash
# Build the image, generate the site into ./site, and check the LikeC4 views (needs Docker only)
containers/techdocs-build/build.sh [output-dir]

# Build the image alone
docker build -f containers/techdocs-build/Dockerfile -t techdocs-build:local .
```

`build.sh` generates the site from a copy of the repository (the generator rewrites `mkdocs.yml`)
and fails if the LikeC4 bundle is missing or if the number of rendered `<agent-substrate-demo-view>`
elements differs from the number of `likec4-view` blocks in `docs/`. Before the build it generates
the full LikeC4 viewer through the MkDocs hook `mkdocs_hooks/likec4_viewer.py` (allowed with
`--dangerouslyAllowAdditionalKeys hooks`), and
fails if the viewer, its scripts or its placeholder on the Architecture page are missing. CI:
`.github/workflows/techdocs.yml` (uploads the site as an artifact).

`--defaultPlugin likec4` is required: the TechDocs CLI removes plugins that are not on its
allow-list (see [`workspaces/backstage/techdocs-likec4/README.md`](../../workspaces/backstage/techdocs-likec4/README.md)).
Not deployed on kind.
