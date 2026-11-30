import { fileURLToPath } from 'node:url'
import { LikeC4VitePlugin } from 'likec4/vite-plugin'
import { defineConfig } from 'vite'

// The LikeC4 model of the repository, shared with TechDocs.
const workspace = fileURLToPath(new URL('../../architecture/c4', import.meta.url))

export default defineConfig({
  plugins: [LikeC4VitePlugin({ workspace, throwIfInvalid: true })],
  slidev: {
    vue: {
      template: {
        compilerOptions: {
          isCustomElement: (tag: string) => tag === 'likec4-demo-view',
        },
      },
    },
  },
})
