<script setup lang="ts">
// LikeC4 view of docs/architecture/c4, e.g. <C4View id="self-healing-flow" />
//
// Renders the React view of the LikeC4 Vite plugin with pan and zoom enabled:
// mouse wheel, pinch or double click zooms, drag pans. No toolbar, so the slide
// stays clean; leave and come back to the slide to fit the view again. Pointer, wheel and key events stop here, so they never reach the
// Slidev navigation (keyboard arrows, touch swipe).
import { createElement } from 'react'
import { createRoot, type Root } from 'react-dom/client'
// @ts-expect-error virtual module of the LikeC4 Vite plugin
import { LikeC4View } from 'likec4:react/agent-substrate-demo'
import { onBeforeUnmount, onMounted, ref, watch } from 'vue'

const props = withDefaults(
  defineProps<{ id: string; height?: string; variant?: 'diagram' | 'sequence' }>(),
  { height: '380px', variant: undefined },
)

const mount = ref<HTMLDivElement>()
let root: Root | undefined

function render() {
  root?.render(
    createElement(LikeC4View, {
      viewId: props.id,
      // Dynamic views only: 'sequence' shows the sequence diagram.
      ...(props.variant ? { dynamicViewVariant: props.variant } : {}),
      pannable: true,
      zoomable: true,
      controls: false,
      browser: false,
      keepAspectRatio: false,
      style: { width: '100%', height: '100%' },
    }),
  )
}

onMounted(() => {
  if (!mount.value) return
  root = createRoot(mount.value)
  render()
})
watch(() => [props.id, props.variant], render)
onBeforeUnmount(() => root?.unmount())
</script>

<template>
  <div
    ref="mount"
    class="c4-view"
    :data-view-id="id"
    :style="{ width: '100%', height }"
    @wheel.stop
    @pointerdown.stop
    @touchstart.stop
    @keydown.stop
  />
</template>
