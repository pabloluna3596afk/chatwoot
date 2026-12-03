<script setup>
import { computed, nextTick, ref, useId } from 'vue';
import { useI18n } from 'vue-i18n';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import VariablePicker from 'dashboard/components-next/variable-picker/VariablePicker.vue';
import googleCalendarIcon from 'dashboard/assets/images/integrations/google-calendar.svg';
import {
  INVITATION_TOKENS,
  unknownTokens,
} from 'dashboard/helper/invitationText';

const props = defineProps({
  modelValue: { type: String, default: '' },
  preview: { type: String, default: '' },
  previewTitle: { type: String, default: '' },
  previewRecipient: { type: String, default: '' },
  disabled: { type: Boolean, default: false },
  maxLength: { type: Number, default: 4000 },
  sample: { type: Boolean, default: false },
});
const emit = defineEmits(['update:modelValue']);
const { t } = useI18n();
const id = useId();
const editor = ref(null);
const unknown = computed(() => unknownTokens(props.modelValue));
const bindings = computed(() =>
  INVITATION_TOKENS.map(name => ({
    id: `calendar_invitation.${name}`,
    name,
    label: t(`CALENDAR_INVITATION.VARIABLES.${name}`),
    expression: `{{${name}}}`,
    reference: { kind: 'system', path: `calendar_invitation.${name}` },
    scope: 'appointment',
    readable: true,
    writable: false,
  }))
);
const insertVariable = async token => {
  const field = editor.value.querySelector('textarea');
  const start = field.selectionStart;
  const end = field.selectionEnd;
  const value = `{{${token}}}`;
  const text =
    props.modelValue.slice(0, start) + value + props.modelValue.slice(end);
  if (text.length > props.maxLength) return;
  emit('update:modelValue', text);
  await nextTick();
  field.focus();
  field.setSelectionRange(start + value.length, start + value.length);
};
</script>

<template>
  <div
    class="grid min-w-0 gap-5 lg:grid-cols-2"
    data-testid="invitation-editor"
  >
    <div ref="editor" class="min-w-0">
      <TextArea
        :id="id"
        :model-value="modelValue"
        :label="$t('CALENDAR_INVITATION.TEXT_LABEL')"
        :placeholder="$t('CALENDAR_INVITATION.TEXT_PLACEHOLDER')"
        :disabled="disabled"
        :max-length="maxLength"
        :message="
          unknown.length
            ? $t('CALENDAR_INVITATION.UNKNOWN', {
                tokens: unknown.map(token => `{{${token}}}`).join(', '),
              })
            : ''
        "
        :message-type="unknown.length ? 'error' : 'info'"
        custom-text-area-class="min-h-56 leading-6 [scrollbar-width:thin]"
        show-character-count
        resize
        data-testid="invitation-template"
        @update:model-value="emit('update:modelValue', $event)"
      >
        <div class="flex items-center border-b border-n-weak pb-2">
          <VariablePicker
            value-format="alias"
            presentation="insert"
            class="!w-auto"
            :bindings="bindings"
            :group-labels="{ appointment: $t('CALENDAR_INVITATION.TITLE') }"
            :disabled="disabled"
            :placeholder="$t('CALENDAR_INVITATION.INSERT_VARIABLE')"
            data-testid="invitation-variable-picker"
            @update:model-value="insertVariable"
          />
        </div>
      </TextArea>
    </div>
    <div class="flex min-w-0 flex-col gap-2">
      <span class="text-sm font-medium text-n-slate-12">{{
        $t('CALENDAR_INVITATION.PREVIEW')
      }}</span>
      <div class="overflow-hidden rounded-xl border border-n-weak bg-n-solid-1">
        <div
          class="flex items-center gap-3 border-b border-n-weak bg-n-alpha-2 px-4 py-3"
        >
          <img :src="googleCalendarIcon" alt="" class="size-6 shrink-0" />
          <div class="min-w-0">
            <p class="m-0 text-sm font-medium text-n-slate-12">
              {{
                previewTitle ||
                $t('CALENDAR_INVITATION.MODAL.GOOGLE_INVITATION')
              }}
            </p>
            <p
              v-if="previewRecipient"
              class="m-0 break-words text-xs text-n-slate-11"
            >
              {{ previewRecipient }}
            </p>
          </div>
        </div>
        <div
          class="whitespace-pre-wrap break-words p-4 text-sm leading-6 text-n-slate-12"
          data-testid="invitation-preview"
        >
          {{ preview }}
        </div>
      </div>
      <p v-if="sample" class="m-0 text-xs text-n-slate-11">
        {{ $t('CALENDAR_INVITATION.PREVIEW_NOTE') }}
      </p>
    </div>
  </div>
</template>
