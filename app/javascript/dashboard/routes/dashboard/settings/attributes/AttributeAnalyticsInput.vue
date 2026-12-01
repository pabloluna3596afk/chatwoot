<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStoreGetters } from 'dashboard/composables/store';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Input from 'dashboard/components-next/input/Input.vue';

const props = defineProps({
  attributeModel: { type: String, required: true },
  attributeType: { type: Number, required: true },
  definitionId: { type: Number, default: null },
});
const metadata = defineModel({ type: Object, required: true });
const { t } = useI18n();
const getters = useStoreGetters();
const eligible = computed(
  () =>
    ['contact_attribute', 'conversation_attribute'].includes(
      props.attributeModel
    ) && props.attributeType !== 9
);
const unitOptions = computed(() =>
  getters['attributes/getAttributesByModel']
    .value(props.attributeModel)
    .filter(
      def =>
        def.id !== props.definitionId &&
        def.ai_eligible &&
        def.attribute_display_type !== 'multi_list'
    )
    .map(def => ({ value: def.id, label: def.attribute_display_name }))
);
const update = patch => {
  metadata.value = { ...metadata.value, ...patch };
};
const selectedMode = ref(
  metadata.value.analytics_unit_attribute_id ? 'reference' : 'fixed'
);
watch(
  () => metadata.value.analytics_unit_attribute_id,
  value => {
    if (value) selectedMode.value = 'reference';
  }
);
watch(eligible, value => {
  if (!value) update({ ai_eligible: false });
});
watch(
  () => props.attributeModel,
  () => {
    update({
      ai_eligible: false,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    });
    selectedMode.value = 'fixed';
  }
);
const changeMode = value => {
  selectedMode.value = value;
  update({ analytics_unit: null, analytics_unit_attribute_id: null });
};
</script>

<template>
  <div class="flex flex-col gap-3 mb-4 min-w-0">
    <label class="flex items-center gap-2 text-sm text-n-slate-12">
      <input
        type="checkbox"
        class="!my-0"
        :checked="metadata.ai_eligible"
        :disabled="!eligible"
        @change="update({ ai_eligible: $event.target.checked })"
      />
      {{ t('ATTRIBUTES_MGMT.ANALYTICS.ELIGIBLE') }}
    </label>
    <p class="m-0 text-sm text-n-slate-11">
      {{
        eligible
          ? t('ATTRIBUTES_MGMT.ANALYTICS.HELP')
          : t('ATTRIBUTES_MGMT.ANALYTICS.UNSUPPORTED')
      }}
    </p>
    <template v-if="eligible && metadata.ai_eligible">
      <label class="text-sm text-n-slate-12">
        {{ t('ATTRIBUTES_MGMT.ANALYTICS.UNIT_MODE') }}
        <ComboBox
          :model-value="selectedMode"
          :aria-label="t('ATTRIBUTES_MGMT.ANALYTICS.UNIT_MODE')"
          :allow-deselect="false"
          :options="[
            { value: 'fixed', label: t('ATTRIBUTES_MGMT.ANALYTICS.FIXED') },
            {
              value: 'reference',
              label: t('ATTRIBUTES_MGMT.ANALYTICS.REFERENCE'),
            },
          ]"
          teleport
          @update:model-value="changeMode"
        />
      </label>
      <Input
        v-if="selectedMode === 'fixed'"
        :model-value="metadata.analytics_unit || ''"
        :label="t('ATTRIBUTES_MGMT.ANALYTICS.UNIT')"
        :placeholder="t('ATTRIBUTES_MGMT.ANALYTICS.UNIT_PLACEHOLDER')"
        :maxlength="64"
        @update:model-value="update({ analytics_unit: $event.trim() || null })"
      />
      <label v-else class="text-sm text-n-slate-12">
        {{ t('ATTRIBUTES_MGMT.ANALYTICS.REFERENCE') }}
        <ComboBox
          :model-value="metadata.analytics_unit_attribute_id"
          :aria-label="t('ATTRIBUTES_MGMT.ANALYTICS.REFERENCE')"
          :options="unitOptions"
          teleport
          @update:model-value="
            update({
              analytics_unit_attribute_id: $event === '' ? null : $event,
            })
          "
        />
      </label>
      <p v-if="attributeType === 2" class="m-0 text-sm text-n-slate-11">
        {{ t('ATTRIBUTES_MGMT.ANALYTICS.CURRENCY_HELP') }}
      </p>
    </template>
  </div>
</template>
