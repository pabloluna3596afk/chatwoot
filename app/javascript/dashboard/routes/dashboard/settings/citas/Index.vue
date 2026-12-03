<script setup>
import { computed, nextTick, onMounted, reactive, ref, watch } from 'vue';
import {
  onBeforeRouteLeave,
  onBeforeRouteUpdate,
  useRoute,
  useRouter,
} from 'vue-router';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAdmin } from 'dashboard/composables/useAdmin';
import { useStore } from 'dashboard/composables/store';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import CitasStepCalendar from './CitasStepCalendar.vue';
import CitasStepMessages from './CitasStepMessages.vue';
import CitasStepInvitation from './CitasStepInvitation.vue';
import CitasContactData from './CitasContactData.vue';
import { useCitasPanel } from './useCitasPanel';

const { accountId, isCloudFeatureEnabled } = useAccount();
const { isAdmin } = useAdmin();
const { t } = useI18n();
const route = useRoute();
const router = useRouter();
const store = useStore();
const {
  connections,
  calendars,
  assistants,
  withoutCalendar,
  attributes,
  templateState,
  templateData,
  loading,
  errors,
  loadConnections,
  loadCalendars,
  loadCalendar,
  loadAssistants,
  loadAttributes,
  loadTemplateState,
  calendarErrors,
  calendarLoading,
} = useCitasPanel({
  store,
  accountId,
  captainEnabled: () => isCloudFeatureEnabled(FEATURE_FLAGS.CAPTAIN),
});
const connected = computed(() => connections.value.length > 0);
const expandedStep = ref('');
const dirty = reactive({ invitation: false });
const invitationStep = ref(null);
const discardDialog = ref(null);
let resolveDiscard = null;
const confirmDiscard = () =>
  new Promise(resolve => {
    resolveDiscard?.(false);
    resolveDiscard = resolve;
    discardDialog.value.open();
  });
const keepEditing = () => {
  resolveDiscard?.(false);
  resolveDiscard = null;
};
const discardChanges = async () => {
  invitationStep.value.discard();
  await nextTick();
  const resolve = resolveDiscard;
  resolveDiscard = null;
  discardDialog.value.close();
  resolve?.(true);
};
const connectionsReady = ref(false);
let resourcesRequested = false;

const routeTab = computed(() => {
  const tabs = {
    calendarios: 'calendar',
    mensajes: 'messages',
    invitacion: 'invitation',
  };
  return tabs[route.query.tab] || '';
});
watch(
  routeTab,
  async tab => {
    if (tab) expandedStep.value = tab;
    if (route.query.tab !== undefined) {
      const query = { ...route.query };
      delete query.tab;
      await router.replace({ query });
    }
  },
  { immediate: true }
);
const toggleStep = async step => {
  if (dirty.invitation && !(await confirmDiscard())) return;
  expandedStep.value = expandedStep.value === step ? '' : step;
};
onBeforeRouteLeave(() => (dirty.invitation ? confirmDiscard() : true));
onBeforeRouteUpdate((to, from) => {
  if (dirty.invitation && to.fullPath !== from.fullPath) {
    return confirmDiscard();
  }
  return true;
});
const retryConnections = async () => {
  await loadConnections();
  connectionsReady.value = !errors.connections;
};
watch([connected, connectionsReady], ([isConnected, ready]) => {
  if (isAdmin.value && isConnected && ready && !resourcesRequested) {
    resourcesRequested = true;
    loadCalendars();
    loadAssistants();
  }
});
const updateCalendar = calendar => {
  calendars.value = calendars.value.map(item =>
    item.id === calendar.id && item.connection.id === calendar.connection.id
      ? calendar
      : item
  );
};
onMounted(async () => {
  if (!isAdmin.value) return;
  await retryConnections();
  loadAttributes();
  loadTemplateState();
});
const refreshTemplates = () => loadTemplateState();
const description = computed(() => t('CITAS_SCREEN.DESCRIPTION'));
</script>

<template>
  <SettingsLayout class="min-w-0">
    <template #header>
      <BaseSettingsHeader
        :title="$t('SIDEBAR.CITAS')"
        :description="description"
      />
    </template>
    <template #body>
      <p v-if="!isAdmin" class="text-body-main text-n-slate-11">
        {{ $t('CALENDAR_TEMPLATES.ADMIN_ONLY') }}
      </p>
      <div v-else class="flex w-full min-w-0 max-w-[58rem] flex-col gap-4 pb-8">
        <CitasStepCalendar
          :connections="connections"
          :calendars="calendars"
          :connected="connected"
          :loading="loading"
          :errors="errors"
          :expanded="expandedStep === 'calendar'"
          :calendar-errors="calendarErrors"
          :calendar-loading="calendarLoading"
          :assistants="assistants"
          :without-calendar="withoutCalendar"
          @toggle="toggleStep('calendar')"
          @retry-connections="retryConnections"
          @retry-calendar="loadCalendar"
          @retry-assistants="loadAssistants"
          @updated="updateCalendar"
        />
        <CitasStepMessages
          :connected="connected"
          :disabled="!connected"
          :expanded="expandedStep === 'messages'"
          :template-data="templateData"
          :template-state="templateState"
          :loading="loading.templates"
          :error="errors.templates"
          :refresh="refreshTemplates"
          @toggle="toggleStep('messages')"
        />
        <CitasStepInvitation
          ref="invitationStep"
          :disabled="!connected"
          :expanded="expandedStep === 'invitation'"
          @toggle="toggleStep('invitation')"
          @dirty="dirty.invitation = $event"
          @discard="confirmDiscard"
        />
        <CitasContactData
          :attributes="attributes"
          :loading="loading.attributes"
          :error="errors.attributes"
          :expanded="expandedStep === 'contact'"
          @toggle="toggleStep('contact')"
          @retry="loadAttributes"
        />
      </div>
      <Dialog
        ref="discardDialog"
        type="alert"
        width="sm"
        :title="$t('CALENDAR_INVITATION.UNSAVED.TITLE')"
        :description="$t('CALENDAR_INVITATION.UNSAVED.LEAVE_HELP')"
        :confirm-button-label="$t('CALENDAR_INVITATION.UNSAVED.DISCARD')"
        :cancel-button-label="$t('CALENDAR_INVITATION.UNSAVED.KEEP_EDITING')"
        @confirm="discardChanges"
        @close="keepEditing"
      >
        <template #footer>
          <div class="flex flex-wrap justify-end gap-2">
            <Button
              type="button"
              intent="secondary"
              :label="$t('CALENDAR_INVITATION.UNSAVED.KEEP_EDITING')"
              @click="discardDialog.close()"
            />
            <Button
              type="button"
              intent="destructive"
              :label="$t('CALENDAR_INVITATION.UNSAVED.DISCARD')"
              @click="discardChanges"
            />
          </div>
        </template>
      </Dialog>
    </template>
  </SettingsLayout>
</template>
