<script setup>
import { computed, useId } from 'vue';
import { useI18n } from 'vue-i18n';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  attributeModel: { type: String, required: true },
  attributeType: { type: Number, required: true },
});
const metadata = defineModel({ type: Object, required: true });
const { t } = useI18n();
const labelId = useId();
const helpId = useId();
const eligible = computed(
  () =>
    ['contact_attribute', 'conversation_attribute'].includes(
      props.attributeModel
    ) && props.attributeType !== 9
);
</script>

<template>
  <div v-if="eligible" class="flex items-start justify-between gap-4 py-3">
    <div class="min-w-0">
      <label
        :id="labelId"
        :for="`${labelId}-switch`"
        class="flex items-center gap-2 text-heading-3 text-n-slate-12"
      >
        <Icon
          icon="i-woot-copilot"
          class="size-4 shrink-0"
          aria-hidden="true"
        />
        {{ t('ATTRIBUTES_MGMT.ANALYTICS.COPILOT_LABEL') }}
      </label>
      <p :id="helpId" class="mt-1 mb-0 text-sm text-n-slate-11">
        {{ t('ATTRIBUTES_MGMT.ANALYTICS.COPILOT_HELP') }}
      </p>
    </div>
    <div class="flex h-11 items-center shrink-0">
      <Switch
        :id="`${labelId}-switch`"
        :model-value="metadata.ai_eligible"
        :aria-labelledby="labelId"
        :aria-describedby="helpId"
        @update:model-value="metadata = { ...metadata, ai_eligible: $event }"
      />
    </div>
  </div>
  <p v-else class="m-0 py-3 text-sm text-n-slate-11">
    {{ t('ATTRIBUTES_MGMT.ANALYTICS.UNSUPPORTED') }}
  </p>
</template>
