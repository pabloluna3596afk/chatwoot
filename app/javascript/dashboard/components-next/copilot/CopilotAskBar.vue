<script setup>
import { ref, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import { resolveAssistantAvatar } from 'dashboard/helper/assistantAvatar';
import Button from '../button/Button.vue';

const { t } = useI18n();
const question = ref('');
const prompts = computed(() => [
  {
    label: t('CAPTAIN.COPILOT.PROMPTS.OPEN_BY_AGENT.LABEL'),
    content: t('CAPTAIN.COPILOT.PROMPTS.OPEN_BY_AGENT.CONTENT'),
  },
  {
    label: t('CAPTAIN.COPILOT.PROMPTS.VIP_CONTACTS.LABEL'),
    content: t('CAPTAIN.COPILOT.PROMPTS.VIP_CONTACTS.CONTENT'),
  },
  {
    label: t('CAPTAIN.COPILOT.PROMPTS.PROPOSE_URGENT.LABEL'),
    content: t('CAPTAIN.COPILOT.PROMPTS.PROPOSE_URGENT.CONTENT'),
  },
]);
const avatar = computed(() =>
  resolveAssistantAvatar('/assets/images/dashboard/copilot/copilot-light.svg')
);
const ask = message => {
  if (!message.trim()) return;
  emitter.emit(BUS_EVENTS.ASK_COPILOT, message);
  question.value = '';
};
</script>

<template>
  <div class="w-full max-w-xl px-6">
    <img
      :src="avatar"
      :alt="$t('CAPTAIN.COPILOT.COPILOT_LABEL')"
      class="mx-auto mb-6 size-16 object-contain"
    />
    <form
      class="flex items-center gap-2 rounded-2xl border border-n-strong bg-n-surface-2 p-2 shadow-md focus-within:ring-2 focus-within:ring-n-brand"
      @submit.prevent="ask(question)"
    >
      <input
        v-model="question"
        type="text"
        :aria-label="$t('CAPTAIN.COPILOT.ASK_PLACEHOLDER')"
        :placeholder="$t('CAPTAIN.COPILOT.ASK_PLACEHOLDER')"
        class="reset-base min-w-0 flex-1 bg-transparent px-2 text-sm text-n-slate-12 outline-none placeholder:text-n-slate-10"
        @keydown.enter="event => event.isComposing && event.preventDefault()"
      />
      <Button
        type="button"
        intent="tertiary"
        icon="i-lucide-history"
        :aria-label="$t('CAPTAIN.COPILOT.OPEN')"
        @click="emitter.emit(BUS_EVENTS.OPEN_COPILOT_PAGE)"
      />
      <Button
        type="submit"
        intent="primary"
        icon="i-lucide-arrow-up"
        :disabled="!question.trim()"
        :aria-label="$t('CAPTAIN.COPILOT.SEND')"
      />
    </form>
    <div class="mt-3 flex flex-col gap-1">
      <Button
        v-for="prompt in prompts"
        :key="prompt.label"
        intent="tertiary"
        justify="between"
        trailing-icon
        icon="i-lucide-arrow-up-right"
        class="!h-auto !whitespace-normal !text-start"
        :label="prompt.label"
        @click="ask(prompt.content)"
      />
    </div>
  </div>
</template>
