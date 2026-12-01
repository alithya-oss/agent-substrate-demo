# Architecture

The views are rendered from the LikeC4 model in `docs/architecture/c4` (architecture as code).

## Viewer

The full LikeC4 viewer: list of views on the left, navigation between views,
search (`Ctrl` + `K`), element details, zoom and pan. In the `Self-healing
flow` view, the `Diagram` / `Sequence` switch at the top shows the sequence
diagram.

<div data-likec4-viewer="architecture/viewer/index.html" data-likec4-title="LikeC4 viewer of the self-healing platform"></div>

## Views

One page per view. Click a view to open it full screen in the LikeC4 browser:
zoom with the mouse wheel, a pinch or the `+` / `-` buttons, drag to pan, and
press `Esc` to close.

- [Context](context.md)
- [Containers](containers.md)
- [Self-healing flow](self-healing-flow.md) (sequence diagram and diagram)
- [Backstage components](backstage-components.md)
- [Argo Workflows components](argo-components.md)
- [Workloads](workloads.md)
