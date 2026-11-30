<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import CitasSettingsSection from './CitasSettingsSection.vue';
import CalendarResources from './CalendarResources.vue';
import { connectionDisplayName } from 'dashboard/helper/calendarLabels';

const props = defineProps({
  connections: { type: Array, required: true },
  calendars: { type: Array, required: true },
  connected: Boolean,
  loading: { type: Object, required: true },
  errors: { type: Object, required: true },
  expanded: Boolean,
  calendarErrors: { type: Object, required: true },
  calendarLoading: { type: Object, required: true },
  assistants: { type: Array, required: true },
  withoutCalendar: { type: Array, required: true },
});
const emit = defineEmits([
  'toggle',
  'retryConnections',
  'retryCalendar',
  'retryAssistants',
  'updated',
]);
const { t } = useI18n();
const { accountScopedRoute } = useAccount();
const value = computed(() => {
  if (props.loading.connections || props.loading.calendars) return '';
  if (!props.connections.length) return '';
  const connection = props.connections[0];
  const email = connection.email || connectionDisplayName(connection, t);
  return t('CITAS_SCREEN.CALENDAR_VALUE', props.calendars.length, {
    email,
    count: props.calendars.length,
  });
});
</script>

<template>
  <CitasSettingsSection
    :title="$t('CITAS_SCREEN.STEP_CALENDAR')"
    :status="connected ? $t('CITAS_SCREEN.CONNECTED') : ''"
    :description="value || $t('CITAS_SCREEN.CALENDAR_HELP')"
    :expanded="expanded"
    :disabled="!connected && !loading.connections"
    data-testid="citas-calendar-step"
  >
    <template #actions="{ contentId }">
      <Button
        v-if="connected"
        intent="secondary"
        size="sm"
        :label="expanded ? $t('CITAS_SCREEN.CLOSE') : $t('CITAS_SCREEN.MANAGE')"
        :aria-expanded="expanded"
        :aria-controls="contentId"
        @click="emit('toggle')"
      />
      <RouterLink
        v-else-if="!loading.connections"
        v-slot="{ navigate }"
        :to="accountScopedRoute('settings_integrations_calendars')"
        custom
      >
        <Button
          intent="link"
          size="sm"
          class="!no-underline hover:!underline"
          :label="$t('CITAS_SCREEN.CONNECT')"
          @click="navigate"
        />
      </RouterLink>
    </template>
    <Spinner v-if="loading.connections || loading.calendars" />
    <p
      v-else-if="errors.connections"
      role="alert"
      class="flex flex-wrap items-center gap-2 text-body-main text-n-ruby-11"
    >
      <span
        class="i-lucide-triangle-alert size-4 shrink-0"
        aria-hidden="true"
      />
      {{ $t('INTEGRATION_SETTINGS.CALENDARS.LOAD_ERROR') }}
      <Button
        intent="link"
        size="sm"
        :label="$t('CALENDAR_ACTIVATION_KIT.RELOAD')"
        @click="emit('retryConnections')"
      />
    </p>
    <p v-else-if="!connected" class="text-body-main text-n-slate-11">
      {{ $t('CITAS_SCREEN.NO_GOOGLE') }}
    </p>
    <template v-else>
      <CalendarResources
        :connections="connections"
        :calendar-errors="calendarErrors"
        :calendar-loading="calendarLoading"
        :calendars-loading="loading.calendars"
        :calendars="calendars"
        :assistants="assistants"
        :without-calendar="withoutCalendar"
        :assistants-failed="errors.assistants"
        :assistants-loading="loading.assistants"
        @updated="emit('updated', $event)"
        @retry-calendar="emit('retryCalendar', $event)"
        @retry-assistants="emit('retryAssistants')"
      />
      <p class="m-0 text-body-main text-n-slate-11">
        {{ $t('CITAS_SCREEN.CALENDAR_HELP') }}
        <RouterLink
          v-slot="{ navigate }"
          :to="accountScopedRoute('settings_integrations_calendars')"
          custom
        >
          <Button
            intent="link"
            size="sm"
            class="!no-underline hover:!underline"
            :label="$t('CITAS_SETTINGS.MANAGE_CONNECTION')"
            @click="navigate"
          />
        </RouterLink>
      </p>
    </template>
  </CitasSettingsSection>
</template>
