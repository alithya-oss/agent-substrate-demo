<script setup lang="ts">
// Kubernetes icon (unlabeled SVG of kubernetes/community, see README.md of the decks).
// <K8sIcon name="deploy" /> reads self-healing/public/k8s-icons/<name>.svg.
defineProps<{ name: 'ns' | 'deploy' | 'pod' | 'svc' | 'cm' | 'secret' | 'sa' | 'netpol' | 'role' }>()
const base = import.meta.env.BASE_URL
</script>

<template>
  <img :src="`${base}k8s-icons/${name}.svg`" alt="" class="k8s-icon" />
</template>

<style scoped>
.k8s-icon {
  display: inline-block;
  height: 1.5em;
  width: auto;
  vertical-align: -0.4em;
  margin-right: 0.25em;
}
</style>
