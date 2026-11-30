import { defineAppSetup } from '@slidev/types'
// @ts-expect-error virtual module of the LikeC4 Vite plugin
import { defineWebcomponent } from 'likec4:webcomponents/agent-substrate-demo'

export default defineAppSetup(() => {
  if (typeof window !== 'undefined' && !customElements.get('likec4-demo-view')) {
    defineWebcomponent('likec4-demo-view')
  }
})
