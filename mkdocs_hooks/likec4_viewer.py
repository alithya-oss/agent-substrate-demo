"""MkDocs hook: build the full LikeC4 viewer into the site, after the pages.

TechDocs fetches the docs from GitHub and builds them in the Backstage container, so the
viewer (`likec4 build`, see docs/architecture/build-viewer.sh) must be produced by the
docs build itself rather than baked into an image. Needs the likec4 CLI (Node 24), as
the mkdocs-likec4 plugin does. TechDocs keeps this key only with
techdocs.generator.mkdocs.dangerouslyAllowAdditionalKeys: [hooks]
(techdocs-cli: --dangerouslyAllowAdditionalKeys hooks).
"""
import os
import subprocess


def on_post_build(config, **kwargs):
    root = os.path.dirname(os.path.abspath(config.config_file_path))
    script = os.path.join(root, "docs", "architecture", "build-viewer.sh")
    out = os.path.join(config.site_dir, "architecture", "viewer")
    # Fixed argv, no shell: the only input is the site directory chosen by MkDocs.
    subprocess.run(["sh", script, out], check=True)
