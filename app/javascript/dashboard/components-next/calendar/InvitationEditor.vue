<script setup>
import { computed, ref, useId } from 'vue';
import { useI18n } from 'vue-i18n';
import WootMessageEditor from 'dashboard/components/widgets/WootWriter/Editor.vue';
import VariablePicker from 'dashboard/components-next/variable-picker/VariablePicker.vue';
import googleCalendarIcon from 'dashboard/assets/images/integrations/google-calendar.svg';
import {
  INVITATION_TOKENS,
  unknownTokens,
  MAX_INVITATION_LENGTH,
} from 'dashboard/helper/invitationText';

const props = defineProps({
  modelValue: { type: String, default: '' },
  preview: { type: String, default: '' },
  previewTitle: { type: String, default: '' },
  previewRecipient: { type: String, default: '' },
  disabled: { type: Boolean, default: false },
  maxLength: { type: Number, default: MAX_INVITATION_LENGTH },
  sample: { type: Boolean, default: false },
});
const emit = defineEmits(['update:modelValue']);
const { t } = useI18n();
const id = useId();
const editor = ref(null);
const unknown = computed(() => unknownTokens(props.modelValue));
const characterCount = computed(
  () => `${props.modelValue.length} / ${props.maxLength}`
);
const unknownMessage = computed(() =>
  t('CALENDAR_INVITATION.UNKNOWN', {
    tokens: unknown.value.map(token => `{{${token}}}`).join(', '),
  })
);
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
const insertVariable = token => {
  if (props.modelValue.length + token.length + 4 > props.maxLength) return;
  editor.value.insertVariable(`{{${token}}}`);
};
</script>

<template>
  <div
    class="grid min-w-0 gap-5 lg:grid-cols-2"
    data-testid="invitation-editor"
  >
    <div class="min-w-0 flex flex-col gap-2" role="group" :aria-labelledby="id">
      <span :id="id" class="text-sm font-medium text-n-slate-12">{{
        $t('CALENDAR_INVITATION.TEXT_LABEL')
      }}</span>
      <div
        class="rounded-lg border border-n-weak bg-n-alpha-1 p-3 focus-within:border-n-brand"
        :class="{
          'border-n-ruby-8': unknown.length || modelValue.length > maxLength,
        }"
      >
        <WootMessageEditor
          ref="editor"
          :model-value="modelValue"
          :editor-id="id"
          :disabled="disabled"
          :focus-on-mount="false"
          :enable-suggestions="false"
          :enable-canned-responses="false"
          channel-type="Context::Default"
          :placeholder="$t('CALENDAR_INVITATION.TEXT_PLACEHOLDER')"
          class="[&_.ProseMirror]:min-h-48 [&_.ProseMirror]:max-h-80 [&_.ProseMirror]:overflow-y-auto [&_.ProseMirror]:[scrollbar-width:thin]"
          data-testid="invitation-template"
          @update:model-value="emit('update:modelValue', $event)"
        />
        <div
          class="mt-2 flex flex-wrap items-center justify-between gap-2 border-t border-n-weak pt-2"
        >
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
          <span
            class="text-xs text-n-slate-11"
            :class="{ 'text-n-ruby-11': modelValue.length > maxLength }"
          >
            {{ characterCount }}
          </span>
        </div>
      </div>
      <p v-if="unknown.length" role="alert" class="m-0 text-xs text-n-ruby-11">
        {{ unknownMessage }}
      </p>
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
          v-dompurify-html="preview"
          class="break-words p-4 text-sm leading-6 text-n-slate-12 [&_p]:mb-3 [&_p:last-child]:mb-0 [&_a]:text-n-blue-11 [&_a]:underline [&_ul]:list-disc [&_ul]:ps-5 [&_ol]:list-decimal [&_ol]:ps-5"
          data-testid="invitation-preview"
        />
      </div>
      <p v-if="sample" class="m-0 text-xs text-n-slate-11">
        {{ $t('CALENDAR_INVITATION.PREVIEW_NOTE') }}
      </p>
    </div>
  </div>
</template>
