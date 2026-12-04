<script setup>
import { nextTick } from 'vue';
import { useChatCanvas } from 'dashboard/composables/useChatCanvas';
import RadioCard from 'dashboard/components-next/radioCard/RadioCard.vue';
import ChatCanvasPreview from './ChatCanvasPreview.vue';

const {
  currentCanvasId,
  currentCanvasColorId,
  canvasOptions,
  colorOptions,
  isSavingCanvas,
  updateChatCanvas,
  updateChatCanvasColor,
} = useChatCanvas();

const radioGroupClass =
  'grid gap-3 w-full min-w-0 [&_input:not(:checked)]:border-n-slate-11 disabled:[&_label]:cursor-wait disabled:[&_input]:cursor-wait';

const selectOption = async (
  { currentTarget: group, target },
  savedId,
  update
) => {
  const { ownerDocument } = group;
  const hadFocus = group.contains(ownerDocument.activeElement);
  const selectedId = target.value;

  // Keep the confirmed choice checked until the server accepts the change.
  group.querySelectorAll('input[type="radio"]').forEach(input => {
    input.checked = input.value === savedId;
  });

  await update(selectedId);
  await nextTick();

  // A disabled fieldset blurs its radio. Restore focus only in the initiating group.
  if (hadFocus && ownerDocument.activeElement === ownerDocument.body) {
    group.querySelector('input:checked')?.focus();
  }
};
</script>

<template>
  <div class="grid w-full gap-6">
    <fieldset
      class="grid-cols-2 sm:grid-cols-3 [&_p:empty]:hidden"
      :class="radioGroupClass"
      :aria-busy="isSavingCanvas"
      :disabled="isSavingCanvas"
      @change="
        selectOption($event, currentCanvasColorId, updateChatCanvasColor)
      "
    >
      <legend class="mb-2 text-sm font-medium text-n-slate-12">
        {{
          $t('PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS.COLOR_TITLE')
        }}
      </legend>
      <RadioCard
        v-for="option in colorOptions"
        :id="option.id"
        :key="option.id"
        name="chat_canvas_color"
        :label="option.label"
        description=""
        :is-active="currentCanvasColorId === option.id"
      >
        <ChatCanvasPreview :appearance="option.appearance" class="h-8" />
      </RadioCard>
    </fieldset>

    <fieldset
      class="grid-cols-1 sm:grid-cols-2 xl:grid-cols-3"
      :class="radioGroupClass"
      :aria-busy="isSavingCanvas"
      :disabled="isSavingCanvas"
      @change="selectOption($event, currentCanvasId, updateChatCanvas)"
    >
      <legend class="mb-2 text-sm font-medium text-n-slate-12">
        {{
          $t(
            'PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS.PATTERN_TITLE'
          )
        }}
      </legend>
      <RadioCard
        v-for="option in canvasOptions"
        :id="option.id"
        :key="option.id"
        name="chat_canvas"
        :label="option.label"
        :description="option.description"
        :is-active="currentCanvasId === option.id"
      >
        <ChatCanvasPreview :appearance="option.appearance" class="mt-1 h-16" />
      </RadioCard>
    </fieldset>
  </div>
</template>
