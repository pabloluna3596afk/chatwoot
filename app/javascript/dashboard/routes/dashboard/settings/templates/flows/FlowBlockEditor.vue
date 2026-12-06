<script setup>
// The settings of the selected block (the right column of the builder): its text or question, the options of a choice,
// the files allowed and the condition that shows it. It never changes the block it receives: every edit goes out as a
// new block.
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';

import Button from 'dashboard/components-next/button/Button.vue';
import InfoChip from 'dashboard/components-next/ListCard/InfoChip.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import FilterSelect from 'dashboard/components-next/filter/inputs/FilterSelect.vue';
import { provideDropdownTeleport } from 'dashboard/components-next/dropdown-menu/base/provider';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import VariablePicker from 'dashboard/components-next/variable-picker/VariablePicker.vue';
import { writableFor } from 'dashboard/helper/templateVariableBindings';
import {
  INPUT_KINDS,
  LIMITS,
  OPTION_TYPES,
  SINGLE_CHOICE_TYPES,
  TEXT_TYPES,
  conditionSources,
  defaultCondition,
  fieldsOf,
  isAnswer,
  labelLimit,
  newOption,
  optionIdFor,
  textLimit,
  uniqueKey,
} from './flowDefinition';

const props = defineProps({
  modelValue: { type: Object, required: true },
  definition: { type: Object, required: true },
  screenIndex: { type: Number, required: true },
  blockIndex: { type: Number, required: true },
  errors: { type: Array, default: () => [] },
});

const emit = defineEmits(['update:modelValue']);
provideDropdownTeleport();

const { t, te } = useI18n();
const isText = computed(() => TEXT_TYPES.includes(props.modelValue.type));
const hasOptions = computed(() => OPTION_TYPES.includes(props.modelValue.type));
const isFile = computed(() =>
  ['photo', 'document'].includes(props.modelValue.type)
);
const hasHelper = computed(
  () => isAnswer(props.modelValue) && props.modelValue.type !== 'optin'
);

const patch = changes =>
  emit('update:modelValue', { ...props.modelValue, ...changes });

// Keep intermediate edits local: conditions must follow one complete, unique rename.
const KEY_FORMAT = /^[a-z][a-z0-9_]{0,39}$/;
const draftKey = ref(props.modelValue.key || '');
const keyError = ref('');
watch(
  () => props.modelValue.key,
  value => {
    draftKey.value = value || '';
    keyError.value = '';
  }
);
const editKey = value => {
  draftKey.value = value;
  keyError.value = '';
};
const commitKey = () => {
  if (draftKey.value === props.modelValue.key) return;
  const duplicate = fieldsOf(props.definition).some(
    field =>
      field.key === draftKey.value &&
      (field.screen !== props.screenIndex || field.block !== props.blockIndex)
  );
  if (!KEY_FORMAT.test(draftKey.value) || duplicate) {
    keyError.value = duplicate ? 'key_duplicate' : 'key_invalid';
    draftKey.value = props.modelValue.key || '';
    return;
  }
  patch({ key: draftKey.value });
};

const setSaveTo = target => {
  const block = { ...props.modelValue };
  if (target) block.save_to = { target };
  else delete block.save_to;
  emit('update:modelValue', block);
};

// Labels can change without breaking conditions that reference this answer.
const onLabel = value => {
  patch({
    label: value,
    ...(!props.modelValue.key && value ? { key: uniqueKey(value, []) } : {}),
  });
};

const onOptionTitle = (index, title) => {
  const options = props.modelValue.options.map((option, position) =>
    position === index
      ? { ...option, title, id: optionIdFor(title, props.modelValue, index) }
      : option
  );
  patch({ options });
};

const optionDialog = ref(null);
const optionTitle = ref('');
const openOptionDialog = () => {
  optionTitle.value = '';
  optionDialog.value.open();
};
const addOption = () => {
  if (
    !optionTitle.value.trim() ||
    optionTitle.value.trim().length > LIMITS.optionTitle
  )
    return;
  patch({
    options: [
      ...props.modelValue.options,
      { ...newOption(props.modelValue), title: optionTitle.value.trim() },
    ],
  });
  optionDialog.value.close();
};
const removeOption = index =>
  patch({
    options: props.modelValue.options.filter(
      (_, position) => position !== index
    ),
  });

// The questions a condition can look at: the pick-one questions before this block (and the one it already uses).
const sources = computed(() =>
  conditionSources(
    props.definition,
    props.screenIndex,
    props.blockIndex
  ).filter(
    field =>
      SINGLE_CHOICE_TYPES.includes(field.type) ||
      field.key === props.modelValue.visible_when?.key
  )
);
const hasCondition = computed(() => Boolean(props.modelValue.visible_when));
const condition = computed(() => props.modelValue.visible_when || {});
const source = computed(() =>
  sources.value.find(field => field.key === condition.value.key)
);

const showOptions = computed(() => [
  { value: '', label: t('WHATSAPP_FLOWS.EDITOR.SHOW_ALWAYS') },
  ...sources.value.map(field => ({
    value: field.key,
    label: t('WHATSAPP_FLOWS.EDITOR.SHOW_IF', {
      question: field.definition.label || field.key,
    }),
  })),
]);

const setShow = key => {
  if (!key) {
    const rest = { ...props.modelValue };
    delete rest.visible_when;
    emit('update:modelValue', rest);
    return;
  }
  const field = sources.value.find(item => item.key === key);
  // A field that can be hidden cannot be required (Meta refuses it).
  if (field)
    patch({
      visible_when: defaultCondition(field),
      ...(hasCondition.value ? {} : { required: false }),
    });
};
const setCondition = changes =>
  patch({ visible_when: { ...condition.value, ...changes } });

const operatorOptions = computed(() => [
  { value: 'equals', label: t('WHATSAPP_FLOWS.EDITOR.OPS.equals') },
  { value: 'not_equals', label: t('WHATSAPP_FLOWS.EDITOR.OPS.not_equals') },
]);
const valueOptions = computed(() =>
  (source.value?.definition.options || []).map(option => ({
    value: option.id,
    label: option.title || option.id,
  }))
);
const kindOptions = computed(() =>
  INPUT_KINDS.map(kind => ({
    value: kind,
    label: t(`WHATSAPP_FLOWS.EDITOR.KINDS.${kind}`),
  }))
);

const errorText = error => {
  const key = `WHATSAPP_FLOWS.ERRORS.${error.code}`;
  return te(key) ? t(key, error.details || {}) : error.code;
};

const sectionErrors = computed(() => ({
  condition: props.errors.some(error => error.code.startsWith('condition_')),
  destination: props.errors.some(error => error.code.startsWith('save_to_')),
  key: props.errors.some(error => error.code.startsWith('key_')),
}));

const keepValue = (apply, value) => {
  if (value) apply(value);
};
</script>

<template>
  <div class="flex min-w-0 flex-col gap-3" data-testid="flow-block">
    <Dialog
      ref="optionDialog"
      width="sm"
      :title="$t('WHATSAPP_FLOWS.EDITOR.ADD_OPTION')"
      :confirm-button-label="$t('WHATSAPP_FLOWS.EDITOR.ADD_OPTION')"
      :disable-confirm-button="
        !optionTitle.trim() || optionTitle.trim().length > LIMITS.optionTitle
      "
      data-testid="flow-option-dialog"
      @confirm="addOption"
    >
      <Input
        v-model="optionTitle"
        autofocus
        :label="$t('WHATSAPP_FLOWS.EDITOR.OPTION_PLACEHOLDER')"
        :maxlength="LIMITS.optionTitle"
        data-testid="flow-new-option-title"
      />
      <template #footer>
        <div class="flex justify-end gap-2">
          <Button
            type="button"
            intent="secondary"
            :label="$t('DIALOG.BUTTONS.CANCEL')"
            @click="optionDialog.close()"
          />
          <Button
            type="button"
            intent="primary"
            :label="$t('WHATSAPP_FLOWS.EDITOR.ADD_OPTION')"
            :disabled="
              !optionTitle.trim() ||
              optionTitle.trim().length > LIMITS.optionTitle
            "
            @click="addOption"
          />
        </div>
      </template>
    </Dialog>
    <details
      open
      class="group border-b border-n-weak pb-3"
      data-testid="flow-basic-settings"
    >
      <summary
        class="flex items-center justify-between gap-2 text-sm font-medium cursor-pointer list-none text-n-slate-12"
      >
        {{ $t('WHATSAPP_FLOWS.EDITOR.BASIC_SETTINGS') }}
        <span class="i-lucide-chevron-down size-4 group-open:rotate-180" />
      </summary>
      <div class="grid gap-3 pt-3">
        <TextArea
          v-if="isText"
          :model-value="modelValue.text"
          :label="$t('WHATSAPP_FLOWS.EDITOR.TEXT_LABEL')"
          :max-length="textLimit(modelValue.type)"
          :placeholder="$t('WHATSAPP_FLOWS.EDITOR.TEXT_PLACEHOLDER')"
          @update:model-value="patch({ text: $event })"
        />

        <template v-if="!isText">
          <Input
            :model-value="modelValue.label"
            :label="$t('WHATSAPP_FLOWS.EDITOR.FIELD_TITLE')"
            :placeholder="$t('WHATSAPP_FLOWS.EDITOR.LABEL_PLACEHOLDER')"
            :max-length="labelLimit(modelValue.type)"
            data-testid="flow-block-label"
            @update:model-value="onLabel"
          />
          <div v-if="hasHelper" class="grid gap-1">
            <Input
              :model-value="modelValue.helper || ''"
              :label="$t('WHATSAPP_FLOWS.EDITOR.HELPER')"
              size="sm"
              :placeholder="$t('WHATSAPP_FLOWS.EDITOR.HELPER_PLACEHOLDER')"
              :max-length="LIMITS.helper"
              @update:model-value="patch({ helper: $event })"
            />
          </div>

          <div
            class="grid gap-3 min-[1200px]:grid-cols-[minmax(0,1fr)_auto] min-[1200px]:items-end"
          >
            <div v-if="modelValue.type === 'short_text'" class="grid gap-1">
              <span class="text-xs text-n-slate-11">
                {{ $t('WHATSAPP_FLOWS.EDITOR.INPUT_KIND') }}
              </span>
              <ComboBox
                :model-value="modelValue.input || 'text'"
                :options="kindOptions"
                @update:model-value="
                  keepValue(value => patch({ input: value }), $event)
                "
              />
            </div>

            <Input
              v-if="isFile"
              size="sm"
              type="number"
              :label="$t('WHATSAPP_FLOWS.EDITOR.MAX_FILES')"
              :model-value="String(modelValue.max_files || 1)"
              @update:model-value="patch({ max_files: Number($event) || 1 })"
            />

            <div class="flex min-h-10 items-center gap-2">
              <Switch
                :model-value="modelValue.required === true"
                @update:model-value="patch({ required: $event })"
              />
              <span class="text-sm text-n-slate-12">
                {{ $t('WHATSAPP_FLOWS.EDITOR.REQUIRED') }}
              </span>
            </div>
          </div>
        </template>
      </div>
    </details>
    <details
      v-if="hasOptions"
      open
      class="group border-b border-n-weak pb-3"
      data-testid="flow-option-settings"
    >
      <summary
        class="flex items-center justify-between gap-2 text-sm font-medium cursor-pointer list-none text-n-slate-12"
      >
        {{ $t('WHATSAPP_FLOWS.EDITOR.OPTIONS') }}
        <span class="i-lucide-chevron-down size-4 group-open:rotate-180" />
      </summary>
      <div class="pt-3">
        <div class="grid gap-2" data-testid="flow-options">
          <div
            v-for="(option, index) in modelValue.options"
            :key="index"
            class="flex items-center gap-2"
          >
            <Input
              class="flex-1"
              size="sm"
              :model-value="option.title"
              :max-length="LIMITS.optionTitle"
              :placeholder="$t('WHATSAPP_FLOWS.EDITOR.OPTION_PLACEHOLDER')"
              @update:model-value="onOptionTitle(index, $event)"
            />
            <Button
              type="button"
              ghost
              slate
              xs
              icon="i-lucide-x"
              :disabled="modelValue.options.length <= 1"
              :aria-label="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_OPTION')"
              @click="removeOption(index)"
            />
          </div>
          <div>
            <Button
              type="button"
              slate
              xs
              icon="i-lucide-plus"
              :label="$t('WHATSAPP_FLOWS.EDITOR.ADD_OPTION')"
              data-testid="flow-option-add"
              @click="openOptionDialog"
            />
          </div>
          <div
            v-if="modelValue.type === 'checkbox'"
            class="grid grid-cols-2 gap-2"
          >
            <Input
              size="sm"
              type="number"
              :label="$t('WHATSAPP_FLOWS.EDITOR.MIN_CHOICES')"
              :model-value="String(modelValue.min || '')"
              @update:model-value="patch({ min: Number($event) || 0 })"
            />
            <Input
              size="sm"
              type="number"
              :label="$t('WHATSAPP_FLOWS.EDITOR.MAX_CHOICES')"
              :model-value="String(modelValue.max || '')"
              @update:model-value="patch({ max: Number($event) || 0 })"
            />
          </div>
        </div>
      </div>
    </details>
    <details
      v-if="!isText && !isFile"
      :open="Boolean(modelValue.save_to) || sectionErrors.destination"
      class="group border-b border-n-weak pb-3"
      data-testid="flow-destination-settings"
    >
      <summary
        class="flex flex-wrap items-center justify-between gap-2 text-sm font-medium cursor-pointer list-none text-n-slate-12"
      >
        <span>{{ $t('WHATSAPP_FLOWS.EDITOR.SAVE_CRM') }}</span>
        <span class="flex items-center gap-1">
          <InfoChip v-if="modelValue.save_to">{{
            $t('WHATSAPP_FLOWS.EDITOR.HAS_DESTINATION')
          }}</InfoChip>
          <span class="i-lucide-chevron-down size-4 group-open:rotate-180" />
        </span>
      </summary>
      <div class="min-w-0 pt-3">
        <VariablePicker
          value-format="path"
          mode="write"
          :model-value="modelValue.save_to?.target || ''"
          :scopes="['system', 'contact']"
          :filter="binding => writableFor(binding, modelValue)"
          :aria-label="$t('WHATSAPP_FLOWS.EDITOR.SAVE_TO')"
          allow-none
          data-testid="flow-save-to"
          @update:model-value="setSaveTo"
        />
      </div>
    </details>
    <details
      :open="hasCondition || sectionErrors.condition"
      class="group border-b border-n-weak pb-3"
      data-testid="flow-condition-settings"
    >
      <summary
        class="flex flex-wrap items-center justify-between gap-2 text-sm font-medium cursor-pointer list-none text-n-slate-12"
      >
        <span>{{ $t('WHATSAPP_FLOWS.EDITOR.CONDITIONS') }}</span>
        <span class="flex items-center gap-1">
          <InfoChip v-if="hasCondition">{{
            $t('WHATSAPP_FLOWS.EDITOR.HAS_CONDITION')
          }}</InfoChip>
          <span class="i-lucide-chevron-down size-4 group-open:rotate-180" />
        </span>
      </summary>
      <div class="pt-3">
        <div class="grid gap-2" data-testid="flow-condition">
          <span class="text-sm font-medium text-n-slate-12">
            {{ $t('WHATSAPP_FLOWS.EDITOR.SHOW_FIELD') }}
          </span>
          <ComboBox
            :model-value="condition.key || ''"
            :options="showOptions"
            data-testid="flow-show"
            @update:model-value="setShow($event || '')"
          />
          <p
            v-if="!sources.length"
            class="text-xs text-n-slate-11"
            data-testid="flow-condition-hint"
          >
            {{ $t('WHATSAPP_FLOWS.EDITOR.SHOW_NEEDS_QUESTION') }}
          </p>
          <template v-if="hasCondition">
            <div
              class="flex flex-wrap items-center gap-2 rounded-lg border border-n-weak p-2"
            >
              <FilterSelect
                :model-value="condition.op"
                :options="operatorOptions"
                variant="ghost"
                data-testid="flow-condition-operator"
                @update:model-value="
                  keepValue(value => setCondition({ op: value }), $event)
                "
              />
              <ComboBox
                :model-value="condition.value"
                :options="valueOptions"
                data-testid="flow-show-value"
                class="min-w-0 flex-1"
                @update:model-value="
                  keepValue(value => setCondition({ value }), $event)
                "
              />
            </div>
          </template>
        </div>
      </div>
    </details>
    <details
      v-if="!isText"
      :open="Boolean(keyError) || sectionErrors.key"
      class="group border-b border-n-weak pb-3"
      data-testid="flow-advanced-settings"
    >
      <summary
        class="flex items-center justify-between gap-2 text-sm font-medium cursor-pointer list-none text-n-slate-12"
      >
        {{ $t('WHATSAPP_FLOWS.EDITOR.ADVANCED') }}
        <span class="i-lucide-chevron-down size-4 group-open:rotate-180" />
      </summary>
      <div class="grid gap-3 pt-3">
        <Input
          size="sm"
          :model-value="draftKey"
          :label="$t('WHATSAPP_FLOWS.EDITOR.KEY')"
          :message="keyError ? $t(`WHATSAPP_FLOWS.ERRORS.${keyError}`) : ''"
          :message-type="keyError ? 'error' : 'info'"
          data-testid="flow-block-key"
          @update:model-value="editKey"
          @blur="commitKey"
          @enter="commitKey"
        />
        <p
          class="m-0 -mt-2 text-xs text-n-slate-11"
          data-testid="flow-key-help"
        >
          {{ $t('WHATSAPP_FLOWS.EDITOR.KEY_HELP') }}
        </p>
      </div>
    </details>
    <ul
      v-if="errors.length"
      class="grid gap-1 m-0 px-3 py-2 text-xs list-none text-n-ruby-11"
      data-testid="flow-block-errors"
    >
      <li v-for="error in errors" :key="`${error.code}-${error.path}`">
        {{ errorText(error) }}
      </li>
    </ul>
  </div>
</template>
