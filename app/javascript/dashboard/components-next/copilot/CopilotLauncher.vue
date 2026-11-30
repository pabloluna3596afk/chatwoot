<script setup>
import { computed, watch } from 'vue';
import Button from 'dashboard/components-next/button/Button.vue';
import CopilotNudge from './CopilotNudge.vue';
import {
  useCopilotDot,
  COPILOT_OPEN_SOURCES,
} from 'dashboard/composables/useCopilotDot';
import ButtonGroup from 'dashboard/components-next/buttonGroup/ButtonGroup.vue';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useCopilotEntryPoints } from 'dashboard/composables/useCopilotEntryPoints';
import { useCopilotAskBar } from 'dashboard/composables/useCopilotAskBar';
import { useRoute } from 'vue-router';
const route = useRoute();
const { showAskBar } = useCopilotAskBar();
const { uiSettings } = useUISettings();
const { showCopilotLauncher } = useCopilotEntryPoints();
const isCopilotPanelOpen = computed(
  () => uiSettings.value.is_copilot_panel_open
);
const { showDot, trackDotShown, openCopilot } = useCopilotDot();
watch(
  () =>
    showCopilotLauncher.value &&
    !showAskBar.value &&
    !isCopilotPanelOpen.value &&
    route.name !== 'copilot_index' &&
    showDot.value,
  visible => {
    if (visible) trackDotShown(COPILOT_OPEN_SOURCES.LAUNCHER);
  },
  { immediate: true }
);
</script>

<template>
  <div
    v-if="
      showCopilotLauncher &&
      !showAskBar &&
      !isCopilotPanelOpen &&
      route.name !== 'copilot_index'
    "
    class="fixed ltr:right-4 rtl:left-4 bottom-[calc(env(safe-area-inset-bottom)+1rem)] z-[70]"
  >
    <ButtonGroup
      class="relative rounded-full bg-n-alpha-2 backdrop-blur-lg p-1 shadow hover:shadow-md"
    >
      <CopilotNudge :show="showDot">
        <Button
          id="copilot-launcher-button"
          :aria-label="$t('CAPTAIN.COPILOT.OPEN')"
          :aria-expanded="isCopilotPanelOpen"
          aria-controls="copilot-panel"
          intent="secondary"
          no-animation
          class="!rounded-full !bg-n-solid-3 dark:!bg-n-alpha-2 !text-n-slate-12 text-xl transition-all duration-200 ease-out hover:brightness-110"
          lg
          @click="openCopilot(COPILOT_OPEN_SOURCES.LAUNCHER)"
        >
          <template #icon>
            <i class="inline-block i-woot-copilot" />
          </template>
        </Button>
      </CopilotNudge>
      <span
        v-if="uiSettings.copilot_unread_count"
        class="absolute -top-1 -right-1 flex min-w-4 h-4 items-center justify-center rounded-full bg-n-ruby-9 px-1 text-[10px] font-medium text-white"
        aria-live="polite"
      >
        {{
          uiSettings.copilot_unread_count > 9
            ? $t('CAPTAIN.COPILOT.MANY_UNREAD')
            : uiSettings.copilot_unread_count
        }}
      </span>
    </ButtonGroup>
  </div>
  <template v-else />
</template>
