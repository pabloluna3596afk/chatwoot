<script setup>
import { useId } from 'vue';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';

defineProps({
  title: { type: String, required: true },
  status: { type: String, default: '' },
  description: { type: String, default: '' },
  expanded: Boolean,
  disabled: Boolean,
});
const contentId = useId();
</script>

<template>
  <SettingsToggleSection
    :header="title"
    :description="description"
    hide-toggle
    class="min-w-0"
    :class="{ 'opacity-60': disabled, '[&>div:last-child]:hidden': !expanded }"
  >
    <template #header>
      <span class="flex flex-wrap items-center gap-2">
        {{ title }}
        <span
          v-if="status"
          class="rounded-md bg-n-alpha-2 px-2 py-0.5 text-xs font-normal text-n-slate-11"
          data-testid="settings-section-status"
          >{{ status }}</span
        >
      </span>
    </template>
    <template #hiddenToggle>
      <div class="flex shrink-0 items-center gap-2">
        <slot name="actions" :content-id="contentId" :expanded="expanded" />
      </div>
    </template>
    <template #editor>
      <div
        v-show="expanded"
        :id="contentId"
        class="flex min-w-0 flex-col gap-3"
        :aria-expanded="expanded"
      >
        <slot />
      </div>
    </template>
  </SettingsToggleSection>
</template>
