<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import CitasSettingsSection from './CitasSettingsSection.vue';
import CalendarInvitationSettings from './CalendarInvitationSettings.vue';

const props = defineProps({ expanded: Boolean, disabled: Boolean });
const emit = defineEmits(['toggle', 'dirty', 'discard']);
const { t } = useI18n();
const isDefault = ref(true);
const hasState = ref(false);
const settings = ref(null);
const dirty = ref(false);
const value = computed(() => {
  if (props.disabled || !hasState.value) return '';
  if (dirty.value) return t('CALENDAR_INVITATION.UNSAVED.TITLE');
  return isDefault.value
    ? t('CITAS_SCREEN.INVITATION_DEFAULT')
    : t('CITAS_SCREEN.INVITATION_CUSTOM');
});
const onDirty = isDirty => {
  dirty.value = isDirty;
  emit('dirty', isDirty);
};
defineExpose({ discard: () => settings.value.discard() });
const onState = state => {
  isDefault.value = state.usingDefault;
  hasState.value = true;
};
</script>

<template>
  <CitasSettingsSection
    :title="$t('CITAS_SCREEN.STEP_INVITATION')"
    :status="value"
    :description="$t('CITAS_SCREEN.INVITATION_HELP')"
    :expanded="expanded"
    :disabled="disabled"
    data-testid="citas-invitation-step"
  >
    <template #actions="{ contentId }">
      <Button
        intent="secondary"
        size="sm"
        :disabled="disabled"
        :label="expanded ? $t('CITAS_SCREEN.CLOSE') : $t('CITAS_SCREEN.EDIT')"
        :aria-expanded="expanded"
        :aria-controls="contentId"
        @click="emit('toggle')"
      />
    </template>
    <p v-if="disabled" class="m-0 text-body-main text-n-slate-11">
      {{ $t('CITAS_SCREEN.AVAILABLE_WITH_GOOGLE') }}
    </p>
    <CalendarInvitationSettings
      v-else
      ref="settings"
      @dirty="onDirty"
      @discard="emit('discard')"
      @state="onState"
    />
  </CitasSettingsSection>
</template>
