<script setup>
// The text of the invitation of an appointment, written once for the account (Settings > Integrations > Calendars): what
// the customer reads in the Google Calendar event, for the appointments of the agents and of Captain alike.
import { computed, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';

import { useAlert } from 'dashboard/composables';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import Button from 'dashboard/components-next/button/Button.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import InvitationEditor from 'dashboard/components-next/calendar/InvitationEditor.vue';
import {
  renderInvitationHtml,
  sampleValues,
  unknownTokens,
  MAX_INVITATION_LENGTH,
} from 'dashboard/helper/invitationText';

const emit = defineEmits(['dirty', 'state', 'discard']);

const { t, locale } = useI18n();
const { timezone } = useCalendarTime();

const template = ref('');
const location = ref('');
const defaultTemplate = ref('');
const saved = ref({ template: '', location: '' });
const maxLength = ref(MAX_INVITATION_LENGTH);
const isLoading = ref(true);
const loadFailed = ref(false);
const isSaving = ref(false);

const preview = computed(() =>
  renderInvitationHtml(
    template.value,
    sampleValues(locale.value, location.value.trim(), timezone.value)
  )
);
const unknown = computed(() => unknownTokens(template.value));
const usesAddress = computed(
  () =>
    Boolean(location.value) || /\{\{\s*direccion\s*\}\}/.test(template.value)
);
const usingDefault = computed(
  () => template.value.trim() === defaultTemplate.value.trim()
);
const changedFields = computed(() =>
  [
    template.value.trim() !== saved.value.template.trim()
      ? t('CALENDAR_INVITATION.TEXT_LABEL')
      : '',
    location.value.trim() !== saved.value.location.trim()
      ? t('CALENDAR_INVITATION.LOCATION_LABEL')
      : '',
  ].filter(Boolean)
);
const dirty = computed(() => changedFields.value.length > 0);
watch(dirty, value => emit('dirty', value));
watch([template, defaultTemplate], () =>
  emit('state', { usingDefault: usingDefault.value })
);
const canSave = computed(
  () =>
    dirty.value &&
    !unknown.value.length &&
    template.value.length <= maxLength.value &&
    !isSaving.value &&
    !isLoading.value &&
    !loadFailed.value
);
const apply = data => {
  defaultTemplate.value = data.default_template || '';
  template.value = data.template || data.default_template || '';
  location.value = data.location || '';
  maxLength.value = data.max_length || MAX_INVITATION_LENGTH;
  saved.value = { template: template.value, location: location.value };
  emit('state', { usingDefault: usingDefault.value });
};

const load = async () => {
  isLoading.value = true;
  loadFailed.value = false;
  try {
    const { data } = await CalendarAPI.getInvitation();
    apply(data);
  } catch {
    loadFailed.value = true;
  } finally {
    isLoading.value = false;
  }
};

onMounted(load);

const restore = () => {
  template.value = defaultTemplate.value;
};
const discard = () => {
  template.value = saved.value.template;
  location.value = saved.value.location;
};
defineExpose({ discard });

const save = async () => {
  isSaving.value = true;
  try {
    // The default text is saved as "nothing": the account then follows the default if it ever changes.
    const { data } = await CalendarAPI.updateInvitation({
      template: usingDefault.value ? '' : template.value.trim(),
      location: location.value.trim(),
    });
    apply(data);
    useAlert(t('CALENDAR_INVITATION.SAVED'));
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('CALENDAR_INVITATION.SAVE_ERROR')
    );
  } finally {
    isSaving.value = false;
  }
};
</script>

<template>
  <section class="flex flex-col gap-4" data-testid="invitation-settings">
    <div>
      <p class="m-0 text-body-main text-n-slate-11">
        {{ $t('CITAS_SCREEN.INSERT_HINT') }}
      </p>
    </div>

    <div v-if="loadFailed" role="alert" class="text-body-main text-n-ruby-11">
      {{ $t('CALENDAR_INVITATION.LOAD_ERROR') }}
      <Button
        intent="secondary"
        :label="$t('CALENDAR_ACTIVATION_KIT.RELOAD')"
        @click="load"
      />
    </div>
    <template v-else>
      <InvitationEditor
        v-model="template"
        :preview="preview"
        :disabled="isLoading"
        :max-length="maxLength"
        sample
      />
      <div class="flex flex-wrap items-center gap-2">
        <Button
          type="button"
          intent="secondary"
          size="sm"
          :label="$t('CALENDAR_INVITATION.RESTORE')"
          :disabled="isLoading || usingDefault"
          data-testid="invitation-restore"
          @click="restore"
        />
        <span v-if="usingDefault" class="text-xs text-n-slate-11">{{
          $t('CALENDAR_INVITATION.USING_DEFAULT')
        }}</span>
      </div>
      <TextArea
        v-if="usesAddress"
        v-model="location"
        :label="$t('CALENDAR_INVITATION.LOCATION_LABEL')"
        :disabled="isLoading"
        :max-length="500"
        :placeholder="$t('CALENDAR_INVITATION.LOCATION_PLACEHOLDER')"
        :message="$t('CALENDAR_INVITATION.LOCATION_HELP')"
        data-testid="invitation-location"
      />
    </template>

    <div
      class="sticky bottom-0 z-10 flex flex-wrap items-center gap-3 border-t border-n-weak bg-n-solid-1 py-3"
      data-testid="invitation-save-bar"
    >
      <div
        v-if="dirty"
        role="status"
        class="min-w-0 flex-1 basis-full sm:basis-0"
      >
        <p class="m-0 text-sm font-medium text-n-amber-11">
          {{ $t('CALENDAR_INVITATION.UNSAVED.TITLE') }}
        </p>
        <p class="m-0 text-xs text-n-slate-11">
          {{ changedFields.join(' · ') }}
        </p>
      </div>
      <Button
        v-if="dirty"
        type="button"
        intent="secondary"
        :label="$t('CALENDAR_INVITATION.UNSAVED.DISCARD')"
        :disabled="isSaving"
        data-testid="invitation-discard"
        @click="emit('discard')"
      />
      <Button
        type="button"
        :label="$t('CALENDAR_INVITATION.SAVE')"
        :is-loading="isSaving"
        :disabled="!canSave"
        data-testid="invitation-save"
        @click="save"
      />
    </div>
  </section>
</template>
