# Decks

Slidev decks of the demo, in French. Each deck is a folder with its
`slides.md`; `shared/` is a local Slidev addon used by every deck.

| Deck | Length | Entry |
| --- | --- | --- |
| Remédiation autonome d'incidents | 10 to 15 min, 17 slides + 7 in an appendix after "Questions ?" | `self-healing/slides.md` |

## Run

Needs Node 24.

```sh
npm ci
npm run dev      # http://localhost:3030
npm run build    # self-healing/dist
npm run check    # renders every slide of the build, fails if a LikeC4 view is not drawn
npm run export   # PDF (needs playwright-chromium)
```

`npm run check` also zooms and pans each view and fails if the view does not
move or the slide changes (`ZOOM_SLIDE` sets the slide whose before / after
screenshots are kept). It needs Chromium: `npx playwright install --with-deps chromium`.
It writes one screenshot per slide to `self-healing/check/`.

## LikeC4 views

`shared/` loads the LikeC4 model of `docs/architecture/c4` (the same one as
TechDocs) through the LikeC4 Vite plugin. `<C4View>` renders the React view of
the plugin with pan and zoom: mouse wheel, pinch or double click zooms, drag
pans. The events stop at the view, so they never change the slide. Leave and
come back to the slide to fit the view again. In a slide:

```md
<C4View id="self-healing-flow" height="420px" />
```

View ids: `context`, `containers`, `self-healing-flow`, `backstage-components`,
`argo-components`, `workloads`, `lab-architecture`,
`substrate-in-kind`, `agent-delivery-pipeline`.

The full LikeC4 viewer (`likec4 build` of the same model) is generated into
`self-healing/public/viewer/` by `npm run viewer`, which `dev` and `build` run
first, and shown in an `<iframe src="./viewer/index.html">`. Keys and wheel
events stay in the frame: click outside it to drive the slides again.

## Publication on GitHub Pages

The workflow `.github/workflows/decks-pages.yml` builds `self-healing` with
`--base /<repository name>/` and deploys it with the official Pages actions
(`upload-pages-artifact`, `deploy-pages`). It runs on a push to `main` that
changes `docs/decks/**`, `docs/architecture/c4/**` or the workflow, and on
`workflow_dispatch`.

Expected URL: <https://alithya-oss.github.io/agent-substrate-demo/>

Settings > Pages > Source must be **GitHub Actions** (repository setting,
done once by an administrator). The `decks` workflow keeps checking the deck on
pull requests; this one only publishes.

## Add a deck

Create `<name>/slides.md` with `addons: [slidev-addon-likec4-demo]` in its
headmatter, and add its scripts to `package.json`.

## Before the talk

- The live demo slide and the two card slides use the kind rehearsal of
  2026-11-30 (`.task/ate`): timings and screenshots in `self-healing/public/demo/`.
  Update them after a new rehearsal.
- The agent has two modes (`workspaces/agent/README.md`): `policy` (default, fixed
  table, deterministic) and `llm` (Amazon Bedrock, `ca-central-1`). The deck
  presents both; `policy` is the mode for the live demo. The `llm` slide uses
  the kind run of 2026-12-01 (`kind-llm-card-*.png`); the model may choose
  differently on another run.
- The Bedrock API key expires on 2026-12-07 20:09 (Montréal): see
  `task aws:status` and `task aws:key:rotate` before a later talk.
- The agent is not an actor on Agent Substrate yet; the deck says so.
