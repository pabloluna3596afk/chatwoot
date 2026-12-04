<script setup>
import { nextTick, useId, useTemplateRef } from 'vue';
import { useChatCanvas } from 'dashboard/composables/useChatCanvas';
import RadioCard from 'dashboard/components-next/radioCard/RadioCard.vue';

const { currentCanvasId, canvasOptions, isSavingCanvas, updateChatCanvas } =
  useChatCanvas();
const previewId = useId();
const canvasGroup = useTemplateRef('canvasGroup');

const selectCanvas = async canvasId => {
  const group = canvasGroup.value;
  const { ownerDocument } = group;
  const hadFocus = group.contains(ownerDocument.activeElement);

  await updateChatCanvas(canvasId);
  await nextTick();

  // Disabling the fieldset blurs its radio. Restore focus if it was not moved elsewhere.
  if (hadFocus && ownerDocument.activeElement === ownerDocument.body) {
    group.querySelector('input:checked')?.focus();
  }
};

const restoreSavedSelection = event => {
  // The native radio changes before the asynchronous save is confirmed.
  event.currentTarget.querySelectorAll('input[type="radio"]').forEach(input => {
    input.checked = input.value === currentCanvasId.value;
  });
};
</script>

<template>
  <fieldset
    ref="canvasGroup"
    class="grid grid-cols-1 gap-3 w-full min-w-0 sm:grid-cols-2 xl:grid-cols-3 [&_input:not(:checked)]:border-n-slate-11 disabled:[&_label]:cursor-wait disabled:[&_input]:cursor-wait"
    :aria-label="
      $t('PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS.TITLE')
    "
    :aria-busy="isSavingCanvas"
    :disabled="isSavingCanvas"
    @change="restoreSavedSelection"
  >
    <RadioCard
      v-for="option in canvasOptions"
      :id="option.id"
      :key="option.id"
      name="chat_canvas"
      :label="option.label"
      :description="option.description"
      :is-active="currentCanvasId === option.id"
      @select="selectCanvas"
    >
      <svg
        v-if="option.previewTile"
        class="mt-1 w-full h-16 rounded-lg border border-n-weak"
        aria-hidden="true"
      >
        <defs>
          <pattern
            :id="previewId + '-' + option.id"
            patternUnits="userSpaceOnUse"
            :width="option.previewTile.width"
            :height="option.previewTile.height"
          >
            <image
              :href="option.preview"
              :width="option.previewTile.width"
              :height="option.previewTile.height"
            />
          </pattern>
        </defs>
        <rect
          width="100%"
          height="100%"
          :fill="'url(#' + previewId + '-' + option.id + ')'"
        />
      </svg>
      <img
        v-else
        :src="option.preview"
        alt=""
        class="mt-1 w-full h-16 rounded-lg border border-n-weak object-center"
        :class="option.stretchPreview ? 'object-fill' : 'object-cover'"
      />
    </RadioCard>
  </fieldset>
</template>
