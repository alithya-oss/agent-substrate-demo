<script setup lang="ts">
// LikeC4 view of docs/architecture/c4, e.g. <C4View id="self-healing-flow" />
withDefaults(defineProps<{ id: string; height?: string }>(), { height: '380px' })
</script>

<template>
  <likec4-demo-view
    :view-id="id"
    browser="false"
    :style="{ display: 'block', width: '100%', height }"
  />
</template>
