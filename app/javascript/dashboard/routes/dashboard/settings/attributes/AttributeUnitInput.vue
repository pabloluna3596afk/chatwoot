<script setup>
import { computed, ref, useId } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStoreGetters } from 'dashboard/composables/store';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import { MEASURE_UNITS, measureForUnit } from './attributeUnits';

const props = defineProps({
  attributeModel: { type: String, required: true },
  attributeType: { type: Number, required: true },
  definitionId: { type: Number, default: null },
});
const metadata = defineModel({ type: Object, required: true });
const { t, locale } = useI18n();
const referenceSwitchId = useId();
const getters = useStoreGetters();
const measure = ref(measureForUnit(metadata.value.analytics_unit));
const useReference = ref(!!metadata.value.analytics_unit_attribute_id);
const update = patch => {
  metadata.value = { ...metadata.value, ...patch };
};
const currencyOptions = computed(() => {
  const names = new Intl.DisplayNames([locale.value], { type: 'currency' });
  const codes = Intl.supportedValuesOf('currency');
  const existing = metadata.value.analytics_unit;
  const options = codes.map(code => ({
    value: code,
    label: `${code} — ${names.of(code)}`,
  }));
  if (existing && !codes.includes(existing))
    options.push({ value: existing, label: existing });
  return options;
});
const measureOptions = computed(() =>
  Object.keys(MEASURE_UNITS).map(value => ({
    value,
    label: t(`ATTRIBUTES_MGMT.UNITS.MEASURES.${value.toUpperCase()}`),
  }))
);
const unitOptions = computed(() =>
  MEASURE_UNITS[measure.value].map(value => ({
    value,
    label: t(`ATTRIBUTES_MGMT.UNITS.LABELS.${value.replace('³', '3')}`),
  }))
);
const references = computed(() =>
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
const changeMeasure = value => {
  measure.value = value;
  update({ analytics_unit: MEASURE_UNITS[value][0] || null });
};
const changeReference = value => {
  useReference.value = value;
  update({ analytics_unit: null, analytics_unit_attribute_id: null });
  measure.value = 'quantity';
};
</script>

<template>
  <div v-if="[1, 2, 3].includes(attributeType)" class="flex flex-col gap-3">
    <template v-if="!useReference">
      <ComboBox
        v-if="attributeType === 2"
        :model-value="metadata.analytics_unit || ''"
        :label="t('ATTRIBUTES_MGMT.UNITS.CURRENCY')"
        :placeholder="t('ATTRIBUTES_MGMT.UNITS.CURRENCY_PLACEHOLDER')"
        :options="currencyOptions"
        teleport
        :allow-deselect="false"
        @update:model-value="update({ analytics_unit: $event })"
      />
      <div
        v-else-if="attributeType === 1"
        class="grid grid-cols-1 sm:grid-cols-2 gap-4"
      >
        <ComboBox
          :model-value="measure"
          :label="t('ATTRIBUTES_MGMT.UNITS.MEASURE')"
          :options="measureOptions"
          teleport
          :allow-deselect="false"
          @update:model-value="changeMeasure"
        />
        <Input
          v-if="measure === 'other'"
          :model-value="metadata.analytics_unit || ''"
          :label="t('ATTRIBUTES_MGMT.UNITS.CUSTOM')"
          :placeholder="t('ATTRIBUTES_MGMT.UNITS.CUSTOM_PLACEHOLDER')"
          :maxlength="64"
          @update:model-value="
            update({ analytics_unit: $event.trim() || null })
          "
        />
        <ComboBox
          v-else-if="measure !== 'quantity'"
          :model-value="metadata.analytics_unit || ''"
          :label="t('ATTRIBUTES_MGMT.UNITS.UNIT')"
          :options="unitOptions"
          teleport
          :allow-deselect="false"
          @update:model-value="update({ analytics_unit: $event })"
        />
      </div>
      <p v-else class="m-0 text-sm text-n-slate-11">
        {{ t('ATTRIBUTES_MGMT.UNITS.PERCENT') }}
      </p>
    </template>
    <ComboBox
      v-else
      :model-value="metadata.analytics_unit_attribute_id || ''"
      :label="t('ATTRIBUTES_MGMT.UNITS.REFERENCE')"
      :options="references"
      teleport
      @update:model-value="
        update({ analytics_unit_attribute_id: $event || null })
      "
    />
    <p
      v-if="attributeType !== 3 && !useReference && metadata.analytics_unit"
      class="m-0 text-sm text-n-slate-11"
    >
      {{
        t('ATTRIBUTES_MGMT.UNITS.EXAMPLE', {
          value: attributeType === 2 ? 150 : 15,
          unit: metadata.analytics_unit,
        })
      }}
    </p>
    <details
      v-if="attributeType !== 3 || useReference"
      :open="useReference"
      class="text-sm"
    >
      <summary class="cursor-pointer py-2 text-n-slate-11">
        {{ t('ATTRIBUTES_MGMT.UNITS.ADVANCED') }}
      </summary>
      <div class="flex items-center justify-between gap-4 py-2">
        <label :for="referenceSwitchId" class="mb-0 text-sm text-n-slate-12">{{
          t('ATTRIBUTES_MGMT.UNITS.VARIABLE')
        }}</label>
        <Switch
          :id="referenceSwitchId"
          :model-value="useReference"
          @update:model-value="changeReference"
        />
      </div>
      <p class="m-0 text-sm text-n-slate-11">
        {{ t('ATTRIBUTES_MGMT.UNITS.REFERENCE_HELP') }}
      </p>
    </details>
    <p
      v-if="
        attributeType === 2 &&
        metadata.ai_eligible &&
        !metadata.analytics_unit &&
        !metadata.analytics_unit_attribute_id
      "
      role="status"
      class="m-0 text-sm text-n-ruby-11"
    >
      {{ t('ATTRIBUTES_MGMT.ANALYTICS.CURRENCY_REQUIRED') }}
    </p>
  </div>
</template>
