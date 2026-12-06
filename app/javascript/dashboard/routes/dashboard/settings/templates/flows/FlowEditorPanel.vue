<script setup>
import { ref } from 'vue';
import SidePanel from 'dashboard/components-next/side-panel/SidePanel.vue';

defineProps({
  desktop: { type: Boolean, required: true },
  title: { type: String, required: true },
});
const drawer = ref(null);
defineExpose({
  open: () => drawer.value?.open(),
  close: () => drawer.value?.close(),
});
</script>

<template>
  <aside
    v-if="desktop"
    class="h-full min-w-0 min-h-0 overflow-y-auto p-3 rounded-xl border border-n-weak bg-n-solid-1"
    :aria-label="title"
  >
    <slot />
  </aside>
  <SidePanel
    v-else
    ref="drawer"
    width="md"
    :title="title"
    full-screen-on-mobile
  >
    <slot />
  </SidePanel>
</template>
