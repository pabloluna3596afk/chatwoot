<script setup>
import {
  calendarEventStyle,
  isCancelledEvent,
  visibleCalendarEvents,
} from 'dashboard/helper/appointmentStatus';
import { computed, onMounted, ref, watch } from 'vue';
import { useNow } from '@vueuse/core';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAdmin } from 'dashboard/composables/useAdmin';
import { useAlert } from 'dashboard/composables';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import WeekGrid from './WeekGrid.vue';
import AgendaSidebar from './AgendaSidebar.vue';
import CalendarLegend from './CalendarLegend.vue';
import { appointmentOriginLabel } from 'dashboard/helper/calendarLabels';
import AppointmentOriginLogo from 'dashboard/components/widgets/conversation/AppointmentOriginLogo.vue';
import EventModal from './EventModal.vue';
import googleLogo from 'dashboard/assets/images/integrations/google.svg';
import microsoftLogo from 'dashboard/assets/images/integrations/microsoft.svg';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import {
  HOUR_END,
  HOUR_START,
  addDaysKey,
} from 'dashboard/helper/calendarTime';

import {
  calendarDisplayName,
  connectionDisplayName,
} from 'dashboard/helper/calendarLabels';
import { useCalendarCancelledVisibility } from 'dashboard/helper/useCalendarCancelledVisibility';

const {
  timezone,
  todayKey,
  calendarEventTooltip,
  compareEventsByStart,
  eventDateKey,
  formatDayLabel,
  formatTime,
  startOfWeekKey,
  weekBoundsIso,
} = useCalendarTime();

const { t, locale } = useI18n();
const router = useRouter();
const { accountScopedRoute } = useAccount();
const { isAdmin } = useAdmin();

const loading = ref(true);
const calendarsReady = ref(false);
const connectionRequest = useAbortableRequest();
const calendarRequest = useAbortableRequest();
const eventRequest = useAbortableRequest();
const connections = ref([]);
const calendars = ref([]);
const events = ref([]);
const selectedConnectionId = ref('');
const selectedCalendarId = ref('');
const now = useNow({ interval: 60_000 });
const weekStartKey = ref(startOfWeekKey());
const modalRef = ref(null);
const showMenu = ref(false);
const calendarChoices = ref([]);
const calendarChoiceErrors = ref([]);
const { showCancelled } = useCalendarCancelledVisibility();
const AGENDA_DAYS = 7;

const visibleEvents = computed(() =>
  visibleCalendarEvents(events.value, showCancelled.value)
);

const providerLogoFor = provider =>
  provider === 'microsoft' ? microsoftLogo : googleLogo;
const selectedConnection = computed(() =>
  connections.value.find(item => String(item.id) === selectedConnectionId.value)
);
const calendarOptions = computed(() =>
  calendarChoices.value.map(item => ({
    value: `${item.connection.id}:${item.id}`,
    label: `${calendarDisplayName(item, t)} · ${item.connection.email || connectionDisplayName(item.connection, t)}`,
    group: String(item.connection.id),
  }))
);
const calendarGroups = computed(() =>
  connections.value.map(item => ({
    key: String(item.id),
    label: connectionDisplayName(item, t),
    emptyState: calendarChoiceErrors.value.includes(String(item.id))
      ? t('SIDEBAR.CALENDAR_PAGE.MODAL.CALENDAR_LOAD_ERROR')
      : '',
  }))
);
const selectedChoice = computed(
  () => `${selectedConnectionId.value}:${selectedCalendarId.value}`
);
const selectedChoiceLabel = computed(
  () =>
    calendarOptions.value.find(item => item.value === selectedChoice.value)
      ?.label || ''
);
const selectCalendar = value => {
  const choice = calendarChoices.value.find(
    item => `${item.connection.id}:${item.id}` === value
  );
  if (!choice) return;
  selectedCalendarId.value = choice.id;
  selectedConnectionId.value = String(choice.connection.id);
};

const weekLabel = computed(() => {
  const start = weekStartKey.value;
  const end = addDaysKey(start, 6);
  const date = key => new Date(`${key}T12:00:00Z`);
  const sameMonth = start.slice(0, 7) === end.slice(0, 7);
  const sameYear = start.slice(0, 4) === end.slice(0, 4);
  const format = (key, options) =>
    new Intl.DateTimeFormat(locale.value, {
      ...options,
      timeZone: 'UTC',
    }).format(date(key));
  return `${format(start, { day: 'numeric', ...(!sameMonth && { month: 'short' }), ...(!sameYear && { year: 'numeric' }) })} – ${format(end, { day: 'numeric', month: 'short', year: 'numeric' })}`;
});

const groupsForDays = days =>
  Array.from({ length: days }, (_, index) =>
    addDaysKey(weekStartKey.value, index)
  ).map(dateKey => ({
    key: dateKey,
    today: dateKey === todayKey(now.value),
    label: formatDayLabel(dateKey, locale.value),
    events: visibleEvents.value
      .filter(event => eventDateKey(event.start) === dateKey)
      .sort(compareEventsByStart),
  }));

const weekGroups = computed(() => {
  const groups = [];
  groupsForDays(7).forEach(day => {
    const previous = groups.at(-1);
    if (
      !day.events.length &&
      !day.today &&
      previous &&
      !previous.today &&
      !previous.events.length
    ) {
      previous.endLabel = day.label;
    } else {
      groups.push({ ...day });
    }
  });
  return groups;
});
const agendaGroups = computed(() => groupsForDays(AGENDA_DAYS));

const hasConnections = computed(() => connections.value.length > 0);
const hasEnabledCalendars = computed(() => calendars.value.length > 0);
const selectedCalendar = computed(() =>
  calendars.value.find(item => item.id === selectedCalendarId.value)
);
const hourStart = computed(() =>
  Number(selectedCalendar.value?.hour_start ?? HOUR_START)
);
const hourEnd = computed(() =>
  Number(selectedCalendar.value?.hour_end ?? HOUR_END)
);

const showGrid = computed(() => !loading.value && calendarsReady.value);

const loadConnections = async () => {
  loading.value = true;
  calendarsReady.value = false;
  try {
    const response = await connectionRequest.run(signal =>
      CalendarAPI.getConnections({ signal })
    );
    if (!response) return;
    const { data } = response;
    connections.value = (data.payload || []).filter(item =>
      ['google', 'microsoft'].includes(item.provider)
    );
    if (connections.value.length && !selectedConnectionId.value) {
      selectedConnectionId.value = String(connections.value[0].id);
    }
    if (!connections.value.length) {
      calendarsReady.value = true;
    }
  } catch (error) {
    calendarsReady.value = true;
    useAlert(t('SIDEBAR.CALENDAR_PAGE.LOAD_ERROR'));
  }
  loading.value = false;
};

const loadCalendars = async () => {
  calendarRequest.abort();
  eventRequest.abort();
  events.value = [];
  calendars.value = [];
  if (!selectedConnectionId.value) {
    calendars.value = [];
    selectedCalendarId.value = '';
    calendarsReady.value = true;
    return;
  }
  calendarsReady.value = false;
  try {
    const responses = await calendarRequest.run(signal =>
      Promise.allSettled(
        connections.value.map(async connection => {
          const { data } = await CalendarAPI.getCalendars(
            String(connection.id),
            { signal }
          );
          return (data.payload || [])
            .filter(item => item.enabled !== false)
            .map(item => ({ ...item, connection }));
        })
      )
    );
    if (!responses) return;
    calendarChoiceErrors.value = connections.value
      .filter((item, index) => responses[index].status === 'rejected')
      .map(item => String(item.id));
    const activeResponse =
      responses[
        connections.value.findIndex(
          item => String(item.id) === selectedConnectionId.value
        )
      ];
    if (activeResponse.status === 'rejected') throw activeResponse.reason;
    calendarChoices.value = responses
      .filter(response => response.status === 'fulfilled')
      .flatMap(response => response.value);
    calendars.value = calendarChoices.value
      .filter(item => String(item.connection.id) === selectedConnectionId.value)
      .map(({ connection, ...item }) => item);
    const current = calendars.value.find(
      item => item.id === selectedCalendarId.value
    );
    selectedCalendarId.value = current?.id || calendars.value[0]?.id || '';
  } catch (error) {
    calendars.value = [];
    selectedCalendarId.value = '';
    useAlert(t('SIDEBAR.CALENDAR_PAGE.LOAD_ERROR'));
  }
  calendarsReady.value = true;
};

const loadEvents = async ({ silent = false, keepEvent = null } = {}) => {
  eventRequest.abort();
  if (
    !calendarsReady.value ||
    !selectedConnectionId.value ||
    !selectedCalendarId.value
  ) {
    events.value = [];
    return;
  }
  if (!silent) events.value = [];
  try {
    const bounds = weekBoundsIso(weekStartKey.value, AGENDA_DAYS);
    const response = await eventRequest.run(signal =>
      CalendarAPI.getEvents({
        connectionId: selectedConnectionId.value,
        calendarId: selectedCalendarId.value,
        timeMin: bounds.timeMin,
        timeMax: bounds.timeMax,
        signal,
      })
    );
    if (!response) return;
    const { data } = response;
    let next = [...(data.payload || [])];
    if (keepEvent?.id && !next.some(item => item.id === keepEvent.id)) {
      next.push(keepEvent);
    }
    events.value = next;
  } catch (error) {
    if (!silent) {
      events.value = [];
      useAlert(t('SIDEBAR.CALENDAR_PAGE.LOAD_ERROR'));
    }
  }
};

const applySavedEvent = event => {
  if (!event?.id) return;
  const idx = events.value.findIndex(item => item.id === event.id);
  if (idx >= 0) {
    events.value.splice(idx, 1, { ...events.value[idx], ...event });
  } else {
    events.value = [...events.value, event];
  }
};

const onSaved = async event => {
  if (
    String(event?.connection_id) !== selectedConnectionId.value ||
    event?.calendar_id !== selectedCalendarId.value
  )
    return;
  applySavedEvent(event);
  await loadEvents({ silent: true, keepEvent: event });
};

const goToSettings = () => {
  router.push(
    accountScopedRoute(
      connections.value.some(item => item.provider === 'google')
        ? 'settings_citas'
        : 'settings_integrations_calendars'
    )
  );
};

const openCreate = slot => {
  modalRef.value?.open({
    defaults: {
      connectionId: selectedConnectionId.value,
      calendarId: selectedCalendarId.value,
      dateKey: slot.dateKey,
      hours: slot.hours,
      minutes: slot.minutes,
      hideConversation: true,
    },
  });
};

const openEvent = event => {
  modalRef.value?.open({
    event,
    defaults: {
      connectionId: selectedConnectionId.value,
      calendarId: selectedCalendarId.value,
      hideConversation: true,
    },
  });
};

watch(selectedConnectionId, () => {
  loadCalendars();
});

watch(
  [
    selectedConnectionId,
    selectedCalendarId,
    weekStartKey,
    timezone,
    calendarsReady,
  ],
  () => {
    loadEvents();
  }
);

onMounted(loadConnections);
</script>

<template>
  <section class="flex flex-col w-full h-full min-w-0 bg-n-surface-1">
    <header
      class="grid min-w-0 grid-cols-[minmax(0,1fr)_auto] items-center gap-2 px-4 py-3 md:flex md:flex-wrap"
    >
      <h1 class="text-heading-1 text-n-slate-12">
        {{ $t('SIDEBAR.CALENDAR_PAGE.TITLE') }}
      </h1>
      <div
        v-if="hasConnections"
        class="hidden min-w-0 max-w-xs items-center gap-2 md:flex"
      >
        <img
          :src="providerLogoFor(selectedConnection?.provider)"
          alt=""
          class="size-4 shrink-0"
        />
        <span
          v-if="calendarOptions.length === 1 && !calendarChoiceErrors.length"
          class="truncate text-body-main text-n-slate-12"
          >{{ selectedChoiceLabel }}</span
        >
        <ComboBox
          v-else
          :model-value="selectedChoice"
          :options="calendarOptions"
          :groups="calendarGroups"
          :allow-deselect="false"
          :aria-label="$t('SIDEBAR.CALENDAR_PAGE.CALENDAR')"
          @update:model-value="selectCalendar"
        />
      </div>
      <div
        v-if="hasConnections"
        class="col-span-2 row-start-2 flex min-w-0 items-center gap-1 md:ms-auto"
      >
        <Button
          intent="tertiary"
          size="sm"
          class="min-h-11 min-w-11 md:min-h-8 md:min-w-8"
          icon="i-lucide-chevron-left"
          :aria-label="$t('SIDEBAR.CALENDAR_PAGE.PREV_WEEK')"
          @click="weekStartKey = addDaysKey(weekStartKey, -7)"
        />
        <span class="min-w-0 text-body-main font-medium text-n-slate-12">{{
          weekLabel
        }}</span>
        <Button
          intent="tertiary"
          size="sm"
          class="min-h-11 min-w-11 md:min-h-8 md:min-w-8"
          icon="i-lucide-chevron-right"
          :aria-label="$t('SIDEBAR.CALENDAR_PAGE.NEXT_WEEK')"
          @click="weekStartKey = addDaysKey(weekStartKey, 7)"
        />
        <Button
          intent="secondary"
          size="sm"
          class="ms-auto min-h-11 md:min-h-8"
          :label="$t('SIDEBAR.CALENDAR_PAGE.THIS_WEEK')"
          :disabled="weekStartKey === startOfWeekKey()"
          data-testid="calendar-today"
          @click="weekStartKey = startOfWeekKey()"
        />
      </div>
      <div
        v-if="hasConnections"
        class="col-start-2 row-start-1 flex items-center gap-1 md:ms-2"
      >
        <MenuPopover
          v-model:open="showMenu"
          :label="$t('SIDEBAR.CALENDAR_PAGE.MORE_OPTIONS')"
          panel-class="w-80 max-w-[calc(100vw-2rem)]"
        >
          <template #trigger>
            <Button
              intent="tertiary"
              size="sm"
              class="min-h-11 min-w-11 md:min-h-8 md:min-w-8"
              icon="i-lucide-ellipsis-vertical"
              :aria-label="$t('SIDEBAR.CALENDAR_PAGE.MORE_OPTIONS')"
              :aria-expanded="showMenu"
              @click="showMenu = !showMenu"
            />
          </template>
          <template #content>
            <div class="flex flex-col gap-3 p-3">
              <div class="md:hidden">
                <span
                  v-if="
                    calendarOptions.length === 1 && !calendarChoiceErrors.length
                  "
                  class="text-body-main text-n-slate-12"
                  >{{ selectedChoiceLabel }}</span
                >
                <ComboBox
                  v-else
                  :model-value="selectedChoice"
                  :options="calendarOptions"
                  :groups="calendarGroups"
                  :allow-deselect="false"
                  :aria-label="$t('SIDEBAR.CALENDAR_PAGE.CALENDAR')"
                  @update:model-value="selectCalendar"
                />
                <Button
                  v-if="isAdmin"
                  intent="link"
                  size="sm"
                  class="min-h-11"
                  :label="$t('CITAS_SETTINGS.CONFIGURE')"
                  @click="goToSettings"
                />
              </div>
              <label
                id="calendar-cancelled-visibility"
                class="flex min-h-11 items-center justify-between gap-3 text-body-main text-n-slate-12"
              >
                {{ $t('SIDEBAR.CALENDAR_PAGE.SHOW_CANCELLED') }}
                <Switch
                  v-model="showCancelled"
                  :aria-label="$t('SIDEBAR.CALENDAR_PAGE.SHOW_CANCELLED')"
                />
              </label>
              <CalendarLegend />
            </div>
          </template>
        </MenuPopover>
        <Button
          v-if="isAdmin"
          intent="tertiary"
          size="sm"
          class="hidden md:inline-flex"
          icon="i-lucide-settings"
          :aria-label="$t('CITAS_SETTINGS.CONFIGURE')"
          data-testid="calendar-settings"
          @click="goToSettings"
        />
        <Button
          intent="primary"
          size="sm"
          icon="i-lucide-plus"
          class="hidden md:inline-flex"
          :label="$t('SIDEBAR.CALENDAR_PAGE.NEW_EVENT')"
          :disabled="!selectedCalendarId"
          @click="openCreate({ dateKey: todayKey(now), hours: 9, minutes: 0 })"
        />
        <Button
          intent="primary"
          size="sm"
          icon="i-lucide-plus"
          class="min-h-11 min-w-11 md:hidden"
          :aria-label="$t('SIDEBAR.CALENDAR_PAGE.NEW_EVENT')"
          :disabled="!selectedCalendarId"
          @click="openCreate({ dateKey: todayKey(now), hours: 9, minutes: 0 })"
        />
      </div>
    </header>

    <div v-if="!showGrid" class="flex-1 bg-n-surface-1">
      <div class="flex items-center justify-center h-full">
        <Spinner />
      </div>
    </div>

    <div
      v-else-if="!hasConnections"
      class="flex flex-col items-center justify-center flex-1 gap-4 px-6 text-center"
    >
      <p class="text-sm text-n-slate-11 max-w-md">
        {{ $t('SIDEBAR.CALENDAR_PAGE.EMPTY') }}
      </p>
      <Button
        v-if="isAdmin"
        blue
        :label="$t('SIDEBAR.CALENDAR_PAGE.CONNECT_CTA')"
        @click="goToSettings"
      />
    </div>

    <div
      v-else-if="!hasEnabledCalendars"
      class="flex flex-col items-center justify-center flex-1 gap-4 px-6 text-center"
    >
      <p class="text-sm text-n-slate-11 max-w-md">
        {{ $t('SIDEBAR.CALENDAR_PAGE.EMPTY_CALENDARS') }}
      </p>
      <Button
        v-if="isAdmin"
        blue
        :label="$t('SIDEBAR.CALENDAR_PAGE.ENABLE_CTA')"
        @click="
          router.push(accountScopedRoute('settings_integrations_calendars'))
        "
      />
    </div>

    <div v-else class="flex flex-col flex-1 min-h-0">
      <div class="flex flex-1 min-h-0">
        <AgendaSidebar :groups="agendaGroups" @event-click="openEvent" />
        <div class="flex flex-col flex-1 min-h-0 min-w-0">
          <WeekGrid
            :week-start-key="weekStartKey"
            :events="visibleEvents"
            :hour-start="hourStart"
            :hour-end="hourEnd"
            :working-days="selectedCalendar?.working_days"
            @slot-click="openCreate"
            @event-click="openEvent"
          />
          <div class="md:hidden flex-1 overflow-auto px-4 py-4">
            <div class="flex flex-col gap-4">
              <section
                v-for="group in weekGroups"
                :key="group.key"
                class="min-w-0"
              >
                <h2
                  class="sticky top-0 bg-n-surface-1 py-2 text-xs font-medium capitalize"
                  :class="{
                    'inline-block': !group.events.length,
                    'text-n-blue-11': group.today,
                    'text-n-slate-12': !group.today,
                  }"
                >
                  {{ group.label
                  }}<template v-if="group.endLabel">
                    {{ `– ${group.endLabel}` }}
                  </template>
                </h2>
                <p
                  v-if="!group.events.length"
                  class="ms-2 inline text-xs text-n-slate-10"
                >
                  {{ $t('SIDEBAR.CALENDAR_PAGE.NO_APPOINTMENTS') }}
                </p>
                <div v-else class="flex flex-col gap-0.5">
                  <button
                    v-for="event in group.events"
                    :key="event.id"
                    type="button"
                    class="flex min-h-11 w-full items-start gap-2 rounded-md px-2 py-2 text-start hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
                    :title="calendarEventTooltip(event, t)"
                    :aria-label="
                      [
                        calendarEventTooltip(event, t),
                        appointmentOriginLabel(event.origin, t),
                        event.origin?.by_captain
                          ? t('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN')
                          : '',
                      ]
                        .filter(Boolean)
                        .join('\n')
                    "
                    @click="openEvent(event)"
                  >
                    <span
                      class="mt-1.5 size-2 shrink-0 rounded-full"
                      :class="calendarEventStyle(event).dot"
                      aria-hidden="true"
                    />
                    <span
                      class="w-12 shrink-0 text-xs tabular-nums text-n-slate-11"
                      >{{
                        event.all_day
                          ? $t('SIDEBAR.CALENDAR_PAGE.ALL_DAY')
                          : formatTime(event.start)
                      }}</span
                    >
                    <span class="min-w-0 flex-1">
                      <span
                        v-if="isCancelledEvent(event)"
                        class="block text-xs font-medium text-n-ruby-11"
                      >
                        {{ $t('SIDEBAR.CALENDAR_PAGE.DELETED') }}
                      </span>
                      <span class="flex items-center gap-1.5">
                        <span
                          class="min-w-0 flex-1 text-sm truncate"
                          :class="
                            isCancelledEvent(event)
                              ? 'text-n-ruby-11 line-through'
                              : 'text-n-slate-12'
                          "
                        >
                          {{ event.summary }}
                        </span>
                        <AppointmentOriginLogo
                          single-icon
                          class="ms-auto shrink-0"
                          :origin="event.origin"
                          :size="14"
                        />
                      </span>
                      <span
                        class="block text-xs truncate"
                        :class="
                          isCancelledEvent(event)
                            ? 'text-n-ruby-11/80'
                            : 'text-n-slate-11'
                        "
                      >
                        <template
                          v-if="
                            event.deleted_by?.name || event.created_by?.name
                          "
                        >
                          ·
                          {{ event.deleted_by?.name || event.created_by.name }}
                        </template>
                      </span>
                      <span
                        v-if="isCancelledEvent(event) && event.deleted_note"
                        class="block text-xs text-n-ruby-11 truncate"
                      >
                        {{ event.deleted_note }}
                      </span>
                    </span>
                  </button>
                </div>
              </section>
            </div>
          </div>
        </div>
      </div>
    </div>

    <EventModal ref="modalRef" :connections="connections" @saved="onSaved" />
  </section>
</template>
