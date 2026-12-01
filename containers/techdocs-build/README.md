# TechDocs build image

`Dockerfile`: `node:24-trixie-slim` (pinned by digest), `mkdocs-techdocs-core` 1.7.1,
`mkdocs-likec4` 1.2.2, `likec4` and `@techdocs/cli` (pinned), `graphviz`. Runs as UID 1000 (`node`).

```bash
workspaces/backstage/techdocs-build/build.sh [output-dir]   # needs Docker only
```

The script builds the image, generates the site from a copy of the repository (the generator
rewrites `mkdocs.yml`), and fails if the LikeC4 bundle is missing or if the number of
rendered `<agent-substrate-demo-view>` elements differs from the number of `likec4-view`
blocks in `docs/`. CI: `.github/workflows/techdocs.yml` (uploads the site as an artifact).

`--defaultPlugin likec4` is required: the TechDocs CLI removes plugins that are not on its
allow-list (see `../techdocs-likec4/README.md`).
