<script setup>
import { attributeErrorMessage } from './attributeError';
import { computed, onMounted, reactive, ref, useId, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useVuelidate } from '@vuelidate/core';
import { required } from '@vuelidate/validators';
import { useStore, useStoreGetters } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import { convertToAttributeSlug } from 'dashboard/helper/commons';
import { getRegexp, normalizeRegexPattern } from 'shared/helpers/Validators';
import SidePanel from 'dashboard/components-next/side-panel/SidePanel.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TagInput from 'dashboard/components-next/taginput/TagInput.vue';
import AttributeCategoryInput from './AttributeCategoryInput.vue';
import AttributeAnalyticsInput from './AttributeAnalyticsInput.vue';
import AttributeUnitInput from './AttributeUnitInput.vue';
import { ATTRIBUTE_MODELS, ATTRIBUTE_TYPES, FORMULA_OPS } from './constants';

const props = defineProps({
  selectedAttribute: { type: Object, default: null },
  selectedAttributeModelTab: { type: Number, default: 0 },
});
const emit = defineEmits(['close']);
const { t } = useI18n();
const store = useStore();
const getters = useStoreGetters();
const panel = ref(null);
const formId = useId();
const editing = !!props.selectedAttribute;
const original = props.selectedAttribute;
const form = reactive({
  displayName: original?.attribute_display_name || '',
  description: original?.attribute_description || '',
  attributeModel: editing
    ? ATTRIBUTE_MODELS.find(
        item =>
          item.key.toLowerCase() + '_attribute' === original.attribute_model
      ).id
    : props.selectedAttributeModelTab,
  attributeType: editing
    ? ATTRIBUTE_TYPES.find(
        item => item.key.toLowerCase() === original.attribute_display_type
      ).id
    : 0,
  attributeKey: original?.attribute_key || '',
  values: [...(original?.attribute_values || [])],
  category: original?.category || '',
  featured: !!original?.featured,
  regexEnabled: !!original?.regex_pattern,
  regexPattern: original?.regex_pattern
    ? getRegexp(original.regex_pattern).toString()
    : '',
  regexCue: original?.regex_cue || '',
  formulaEnabled: !!original?.formula?.op,
  formulaOp: original?.formula?.op || 'sum',
  formulaSourceKey: original?.formula?.source_attribute_key || '',
});
const analyticsMetadata = ref({
  ai_eligible: form.attributeType !== 9 && !!original?.ai_eligible,
  analytics_unit: [1, 2, 3].includes(form.attributeType)
    ? original?.analytics_unit || null
    : null,
  analytics_unit_attribute_id: [1, 2, 3].includes(form.attributeType)
    ? original?.analytics_unit_attribute_id || null
    : null,
});
const saving = ref(false);
const errorMessage = ref('');
const modelName = computed(
  () =>
    ATTRIBUTE_MODELS.find(
      item => item.id === form.attributeModel
    ).key.toLowerCase() + '_attribute'
);
const supportsFormula = computed(
  () => form.attributeModel === 1 && [1, 2, 3].includes(form.attributeType)
);
const isList = computed(() => [6, 9].includes(form.attributeType));
const v$ = useVuelidate(
  {
    displayName: { required },
    description: { required },
    attributeKey: {
      required,
      isKey: value => /^[\p{L}\p{N}_.-]+$/u.test(value),
    },
  },
  form
);
const currencyMissing = computed(
  () =>
    form.attributeType === 2 &&
    analyticsMetadata.value.ai_eligible &&
    !analyticsMetadata.value.analytics_unit &&
    !analyticsMetadata.value.analytics_unit_attribute_id
);
const listMissing = computed(() => isList.value && !form.values.length);
const modelOptions = computed(() =>
  ATTRIBUTE_MODELS.map(item => ({
    value: item.id,
    label: t(`ATTRIBUTES_MGMT.ATTRIBUTE_MODELS.${item.key}`),
  }))
);
const typeOptions = computed(() =>
  ATTRIBUTE_TYPES.map(item => ({
    value: item.id,
    label: t(`ATTRIBUTES_MGMT.ATTRIBUTE_TYPES.${item.key}`),
  }))
);
const formulaOptions = computed(() =>
  FORMULA_OPS.map(item => ({
    value: item.id,
    label: t(`ATTRIBUTES_MGMT.FORMULA.OP.${item.key}`),
  }))
);
const sourceOptions = computed(() =>
  getters['attributes/getAttributesByModel']
    .value('conversation_attribute')
    .filter(
      def =>
        ['number', 'currency'].includes(def.attribute_display_type) &&
        (!editing ||
          def.attribute_key !== original.attribute_key ||
          original.attribute_model !== 'conversation_attribute')
    )
    .map(def => ({
      value: def.attribute_key,
      label: def.attribute_display_name,
    }))
);
const categoryOptions = computed(() =>
  [
    ...new Set(
      getters['attributes/getAttributesByModel']
        .value(modelName.value)
        .map(def => (def.category || '').trim())
        .filter(Boolean)
    ),
  ].sort((a, b) => a.localeCompare(b))
);
const title = computed(() =>
  t(editing ? 'ATTRIBUTES_MGMT.EDIT.TITLE' : 'ATTRIBUTES_MGMT.ADD.TITLE')
);
const close = () => {
  if (!saving.value) panel.value.close();
};
watch(
  () => form.displayName,
  value => {
    if (!editing) form.attributeKey = convertToAttributeSlug(value);
  }
);
watch(
  () => form.attributeType,
  () => {
    form.values = [];
    form.regexEnabled = false;
    form.regexPattern = '';
    form.regexCue = '';
    form.formulaEnabled = false;
    form.formulaSourceKey = '';
    analyticsMetadata.value = {
      ai_eligible:
        form.attributeType !== 9 && analyticsMetadata.value.ai_eligible,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    };
  }
);
watch(
  () => form.attributeModel,
  () => {
    form.formulaEnabled = false;
    form.formulaSourceKey = '';
    analyticsMetadata.value = {
      ...analyticsMetadata.value,
      ai_eligible: false,
      analytics_unit_attribute_id: null,
    };
  }
);
const save = async () => {
  if (saving.value) return;
  const valid = await v$.value.$validate();
  if (!valid || currencyMissing.value || listMissing.value) {
    if (v$.value.attributeKey.$invalid) {
      document.getElementById(`${formId}-advanced`).open = true;
    }
    return;
  }
  saving.value = true;
  errorMessage.value = '';
  const payload = {
    attribute_display_name: form.displayName,
    attribute_description: form.description,
    attribute_values: isList.value ? form.values : [],
    regex_pattern:
      form.attributeType === 0 && form.regexEnabled
        ? normalizeRegexPattern(form.regexPattern)
        : null,
    regex_cue:
      form.attributeType === 0 && form.regexEnabled ? form.regexCue : null,
    ...analyticsMetadata.value,
    featured: form.featured,
    category: form.category,
    formula:
      supportsFormula.value && form.formulaEnabled && form.formulaSourceKey
        ? {
            op: form.formulaOp,
            source_attribute_key: form.formulaSourceKey,
            source_model: 'conversation',
          }
        : null,
  };
  try {
    await store.dispatch(editing ? 'attributes/update' : 'attributes/create', {
      ...payload,
      ...(editing
        ? { id: original.id }
        : {
            attribute_model: form.attributeModel,
            attribute_display_type: form.attributeType,
            attribute_key: form.attributeKey,
          }),
    });
    useAlert(
      t(
        editing
          ? 'ATTRIBUTES_MGMT.EDIT.API.SUCCESS_MESSAGE'
          : 'ATTRIBUTES_MGMT.ADD.API.SUCCESS_MESSAGE'
      )
    );
    panel.value.close();
  } catch (error) {
    errorMessage.value = attributeErrorMessage(
      error,
      t,
      editing
        ? 'ATTRIBUTES_MGMT.EDIT.API.ERROR_MESSAGE'
        : 'ATTRIBUTES_MGMT.ADD.API.ERROR_MESSAGE'
    );
  } finally {
    saving.value = false;
  }
};
onMounted(() => panel.value.open());
</script>

<template>
  <SidePanel
    ref="panel"
    width="3xl"
    :title="title"
    :description="t('ATTRIBUTES_MGMT.FORM.INTRO')"
    full-screen-on-mobile
    :close-on-click-outside="false"
    @after-leave="emit('close')"
  >
    <form :id="formId" class="flex flex-col gap-6" @submit.prevent="save">
      <section class="flex flex-col gap-4">
        <h4 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('ATTRIBUTES_MGMT.FORM.DETAILS') }}
        </h4>
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
          <Input
            v-model="form.displayName"
            :label="t('ATTRIBUTES_MGMT.ADD.FORM.NAME.LABEL')"
            :placeholder="t('ATTRIBUTES_MGMT.ADD.FORM.NAME.PLACEHOLDER')"
            :message="
              v$.displayName.$error
                ? t('ATTRIBUTES_MGMT.ADD.FORM.NAME.ERROR')
                : ''
            "
            :message-type="v$.displayName.$error ? 'error' : 'info'"
            required
            autofocus
            @blur="form.displayName && v$.displayName.$touch()"
          />
          <ComboBox
            v-model="form.attributeModel"
            :label="t('ATTRIBUTES_MGMT.ADD.FORM.MODEL.LABEL')"
            :options="modelOptions"
            :disabled="editing"
            :allow-deselect="false"
            teleport
          />
          <ComboBox
            v-model="form.attributeType"
            :label="t('ATTRIBUTES_MGMT.ADD.FORM.TYPE.LABEL')"
            :options="typeOptions"
            :disabled="editing"
            :allow-deselect="false"
            teleport
            data-testid="attribute-type"
          />
          <AttributeCategoryInput
            v-model="form.category"
            :label="t('ATTRIBUTES_MGMT.FORM.CATEGORY.LABEL')"
            :help="t('ATTRIBUTES_MGMT.FORM.CATEGORY.HELP')"
            :placeholder="t('ATTRIBUTES_MGMT.FORM.CATEGORY.PLACEHOLDER')"
            :options="categoryOptions"
          />
        </div>
        <AttributeUnitInput
          :key="`${modelName}-${form.attributeType}`"
          v-model="analyticsMetadata"
          :attribute-model="modelName"
          :attribute-type="form.attributeType"
          :definition-id="original?.id"
        />
        <div v-if="isList" class="flex flex-col gap-1">
          <label
            :for="`${formId}-values`"
            class="text-heading-3 text-n-slate-12"
            >{{ t('ATTRIBUTES_MGMT.ADD.FORM.TYPE.LIST.LABEL') }}</label
          >
          <div class="rounded-xl border border-n-weak px-3 py-2">
            <TagInput
              :id="`${formId}-values`"
              v-model="form.values"
              :placeholder="t('ATTRIBUTES_MGMT.ADD.FORM.TYPE.LIST.PLACEHOLDER')"
              allow-create
            />
          </div>
          <p v-if="v$.$dirty && listMissing" class="m-0 text-sm text-n-ruby-11">
            {{ t('ATTRIBUTES_MGMT.ADD.FORM.TYPE.LIST.ERROR') }}
          </p>
        </div>
        <div class="flex flex-col gap-1">
          <label
            :for="`${formId}-description`"
            class="text-heading-3 text-n-slate-12"
            >{{ t('ATTRIBUTES_MGMT.ADD.FORM.DESC.LABEL') }}</label
          >
          <textarea
            :id="`${formId}-description`"
            v-model="form.description"
            rows="2"
            required
            class="!mb-0 w-full min-h-20 resize-y rounded-lg border-0 bg-n-solid-2 !px-3 !py-2 text-sm text-n-slate-12 outline outline-1 outline-n-weak focus:outline-n-brand"
            :placeholder="t('ATTRIBUTES_MGMT.ADD.FORM.DESC.PLACEHOLDER')"
            :aria-invalid="v$.description.$error"
            :aria-describedby="
              v$.description.$error ? `${formId}-description-error` : undefined
            "
            @blur="form.description && v$.description.$touch()"
          />
          <p
            v-if="v$.description.$error"
            :id="`${formId}-description-error`"
            class="m-0 text-sm text-n-ruby-11"
          >
            {{ t('ATTRIBUTES_MGMT.ADD.FORM.DESC.ERROR') }}
          </p>
        </div>
      </section>
      <section class="border-t border-n-weak pt-4">
        <h4 class="m-0 mb-1 text-heading-3 text-n-slate-12">
          {{ t('ATTRIBUTES_MGMT.FORM.USAGE') }}
        </h4>
        <div class="flex items-start justify-between gap-4 py-3">
          <div>
            <label
              :for="`${formId}-featured`"
              class="mb-0 text-heading-3 text-n-slate-12"
              >{{ t('ATTRIBUTES_MGMT.FEATURED.LABEL') }}</label
            >
            <p class="mt-1 mb-0 text-sm text-n-slate-11">
              {{ t('ATTRIBUTES_MGMT.FEATURED.HELP') }}
            </p>
          </div>
          <div class="flex h-11 items-center shrink-0">
            <Switch :id="`${formId}-featured`" v-model="form.featured" />
          </div>
        </div>
        <AttributeAnalyticsInput
          v-model="analyticsMetadata"
          :attribute-model="modelName"
          :attribute-type="form.attributeType"
        />
        <template v-if="supportsFormula">
          <div class="flex items-start justify-between gap-4 py-3">
            <div>
              <label
                :for="`${formId}-formula`"
                class="mb-0 text-heading-3 text-n-slate-12"
                >{{ t('ATTRIBUTES_MGMT.FORMULA.ENABLE') }}</label
              >
              <p class="mt-1 mb-0 text-sm text-n-slate-11">
                {{ t('ATTRIBUTES_MGMT.FORMULA.HELP') }}
              </p>
            </div>
            <div class="flex h-11 items-center shrink-0">
              <Switch :id="`${formId}-formula`" v-model="form.formulaEnabled" />
            </div>
          </div>
          <div
            v-if="form.formulaEnabled"
            class="grid grid-cols-1 sm:grid-cols-2 gap-4 pb-3"
          >
            <ComboBox
              v-model="form.formulaOp"
              :label="t('ATTRIBUTES_MGMT.FORMULA.OP.LABEL')"
              :options="formulaOptions"
              :allow-deselect="false"
              teleport
            />
            <ComboBox
              v-model="form.formulaSourceKey"
              :label="t('ATTRIBUTES_MGMT.FORMULA.SOURCE.LABEL')"
              :placeholder="t('ATTRIBUTES_MGMT.FORMULA.SOURCE.PLACEHOLDER')"
              :options="sourceOptions"
              :allow-deselect="false"
              teleport
            />
          </div>
        </template>
      </section>
      <details
        :id="`${formId}-advanced`"
        class="border-t border-n-weak pt-4"
        :open="form.regexEnabled"
      >
        <summary class="cursor-pointer text-heading-3 text-n-slate-12">
          {{ t('ATTRIBUTES_MGMT.FORM.ADVANCED') }}
        </summary>
        <div class="flex flex-col gap-4 pt-4">
          <Input
            v-model="form.attributeKey"
            :label="t('ATTRIBUTES_MGMT.ADD.FORM.KEY.LABEL')"
            :help="t('ATTRIBUTES_MGMT.FORM.KEY_HELP')"
            :readonly="editing"
            :message="
              v$.attributeKey.$error
                ? t('ATTRIBUTES_MGMT.ADD.FORM.KEY.IN_VALID')
                : ''
            "
            :message-type="v$.attributeKey.$error ? 'error' : 'info'"
          />
          <template v-if="form.attributeType === 0">
            <div class="flex items-center justify-between gap-4 min-h-11">
              <label
                :for="`${formId}-regex`"
                class="mb-0 text-sm text-n-slate-12"
                >{{ t('ATTRIBUTES_MGMT.ADD.FORM.ENABLE_REGEX.LABEL') }}</label
              >
              <Switch :id="`${formId}-regex`" v-model="form.regexEnabled" />
            </div>
            <template v-if="form.regexEnabled">
              <Input
                v-model="form.regexPattern"
                :label="t('ATTRIBUTES_MGMT.ADD.FORM.REGEX_PATTERN.LABEL')"
              />
              <Input
                v-model="form.regexCue"
                :label="t('ATTRIBUTES_MGMT.ADD.FORM.REGEX_CUE.LABEL')"
              />
            </template>
          </template>
        </div>
      </details>
      <p v-if="errorMessage" role="alert" class="m-0 text-sm text-n-ruby-11">
        {{ errorMessage }}
      </p>
    </form>
    <template #footer>
      <div class="flex justify-end gap-2">
        <Button
          intent="secondary"
          :label="t('ATTRIBUTES_MGMT.ADD.CANCEL_BUTTON_TEXT')"
          :disabled="saving"
          @click="close"
        />
        <Button
          intent="primary"
          type="submit"
          :form="formId"
          :label="
            t(
              editing
                ? 'ATTRIBUTES_MGMT.EDIT.UPDATE_BUTTON_TEXT'
                : 'ATTRIBUTES_MGMT.ADD.SUBMIT'
            )
          "
          :is-loading="saving"
          :disabled="saving || currencyMissing || listMissing"
        />
      </div>
    </template>
  </SidePanel>
</template>
