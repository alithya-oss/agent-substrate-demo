# Decks

Slidev decks of the demo, in French. Each deck is a folder with its
`slides.md`; `shared/` is a local Slidev addon used by every deck.

| Deck | Length | Entry |
| --- | --- | --- |
| Remédiation autonome d'incidents | 10 to 15 min, 16 slides | `self-healing/slides.md` |

## Run

Needs Node 24.

```sh
npm ci
npm run dev      # http://localhost:3030
npm run build    # self-healing/dist
npm run check    # renders every slide of the build, fails if a LikeC4 view is not drawn
npm run export   # PDF (needs playwright-chromium)
```

`npm run check` needs Chromium: `npx playwright install --with-deps chromium`.
It writes one screenshot per slide to `self-healing/check/`.

## LikeC4 views

`shared/` loads the LikeC4 model of `docs/architecture/c4` (the same one as
TechDocs) through the LikeC4 Vite plugin, and registers the views as the web
component `<likec4-demo-view>`. In a slide:

```md
<C4View id="self-healing-flow" height="420px" />
```

View ids: `context`, `containers`, `self-healing-flow`, `backstage-components`,
`argo-components`, `workloads`.

## Add a deck

Create `<name>/slides.md` with `addons: [slidev-addon-likec4-demo]` in its
headmatter, and add its scripts to `package.json`.

## Before the talk

- The live demo slide is a placeholder until the rehearsal on kind.
- The two card slides use screenshots of the `backstage/e2e` screen test
  (fake Argo server), in `self-healing/public/demo/`. Replace them with
  screenshots of the kind rehearsal.
- The agent reasoning is presented as simulated (fixed policy table, no LLM)
  until decided otherwise.
