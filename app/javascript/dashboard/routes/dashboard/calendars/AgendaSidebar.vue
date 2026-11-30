<script setup>
import {
  calendarEventStyle,
  isCancelledEvent,
} from 'dashboard/helper/appointmentStatus';
import { computed, nextTick, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useNow } from '@vueuse/core';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import { appointmentOriginLabel } from 'dashboard/helper/calendarLabels';
import AppointmentOriginLogo from 'dashboard/components/widgets/conversation/AppointmentOriginLogo.vue';

const props = defineProps({
  groups: {
    type: Array,
    default: () => [],
  },
});

const emit = defineEmits(['event-click']);

const {
  calendarEventTooltip,
  compareEventsByStart,
  formatTime,
  isEventPast,
  todayKey,
} = useCalendarTime();

const { t } = useI18n();

const scrollRoot = ref(null);
const now = useNow({ interval: 60_000 });

const daysWithEvents = computed(() =>
  props.groups
    .map(group => ({
      ...group,
      events: (group.events || [])
        .filter(event => !isCancelledEvent(event))
        .sort(compareEventsByStart),
    }))
    .filter(group => group.events.length)
);

const deletedEvents = computed(() =>
  props.groups.flatMap(group =>
    (group.events || []).filter(event => isCancelledEvent(event))
  )
);

const scrollAnchorId = computed(() => {
  const today = todayKey(now.value);
  const weekHasToday = props.groups.some(group => group.key === today);
  if (!weekHasToday) return null;

  const entries = daysWithEvents.value.flatMap(group =>
    group.events.map(event => ({
      id: `agenda-event-${event.id}`,
      past: isEventPast(event, now.value.getTime()),
    }))
  );
  const firstCurrentOrFuture = entries.find(entry => !entry.past);
  if (firstCurrentOrFuture) return firstCurrentOrFuture.id;
  return entries.at(-1)?.id ?? null;
});

const scrollToAnchor = async () => {
  await nextTick();
  const root = scrollRoot.value;
  if (!root) return;

  const anchorId = scrollAnchorId.value;
  if (!anchorId) {
    root.scrollTop = 0;
    return;
  }

  const anchor = root.querySelector(`#${anchorId}`);
  if (anchor) {
    anchor.scrollIntoView({ block: 'start', behavior: 'auto' });
  }
};

watch([() => props.groups, scrollAnchorId], scrollToAnchor, {
  immediate: true,
});
</script>

<template>
  <aside
    ref="scrollRoot"
    class="hidden xl:flex flex-col w-64 shrink-0 overflow-auto px-3 py-4"
  >
    <h2 class="px-1 mb-3 text-sm font-medium text-n-slate-12 shrink-0">
      {{ $t('SIDEBAR.CALENDAR_PAGE.AGENDA') }}
    </h2>
    <p v-if="!daysWithEvents.length" class="px-1 text-sm text-n-slate-11">
      {{ $t('SIDEBAR.CALENDAR_PAGE.NO_EVENTS') }}
    </p>
    <div v-else class="flex flex-col gap-5">
      <section v-for="group in daysWithEvents" :key="group.key">
        <h3
          class="px-1 mb-2 text-xs font-medium capitalize"
          :class="
            group.key === todayKey(now) ? 'text-n-blue-11' : 'text-n-slate-11'
          "
        >
          {{ group.label }}
        </h3>
        <div class="flex flex-col gap-0.5">
          <button
            v-for="event in group.events"
            :id="`agenda-event-${event.id}`"
            :key="event.id"
            type="button"
            class="flex w-full items-start gap-2 rounded-lg px-1 py-1.5 text-start hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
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
            @click="emit('event-click', event)"
          >
            <span
              class="mt-1.5 size-2 shrink-0 rounded-full"
              :class="calendarEventStyle(event).dot"
              aria-hidden="true"
            />
            <span class="w-12 shrink-0 text-xs tabular-nums text-n-slate-11">{{
              event.all_day
                ? $t('SIDEBAR.CALENDAR_PAGE.ALL_DAY')
                : formatTime(event.start)
            }}</span>
            <span class="min-w-0 flex-1">
              <span
                class="flex items-center gap-1 text-sm text-n-slate-12 min-w-0"
              >
                <span class="min-w-0 flex-1 truncate">{{ event.summary }}</span>
                <AppointmentOriginLogo
                  single-icon
                  class="ms-auto shrink-0"
                  :origin="event.origin"
                  :size="14"
                />
              </span>
              <span class="block text-xs text-n-slate-11 truncate">
                <template v-if="event.created_by?.name">
                  · {{ event.created_by.name }}
                </template>
              </span>
            </span>
          </button>
        </div>
      </section>
    </div>
    <section v-if="deletedEvents.length" class="mt-6 pt-4">
      <h3 class="px-1 mb-2 text-xs font-medium text-n-ruby-11">
        {{ $t('SIDEBAR.CALENDAR_PAGE.DELETED_SECTION') }}
      </h3>
      <div class="flex flex-col gap-0.5">
        <button
          v-for="event in deletedEvents"
          :key="event.id"
          type="button"
          class="flex w-full items-start gap-2 rounded-lg px-1 py-1.5 text-start hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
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
          @click="emit('event-click', event)"
        >
          <span
            class="mt-1.5 size-2 shrink-0 rounded-full bg-n-ruby-9"
            aria-hidden="true"
          />
          <span class="w-12 shrink-0 text-xs tabular-nums text-n-slate-11">{{
            event.all_day
              ? $t('SIDEBAR.CALENDAR_PAGE.ALL_DAY')
              : formatTime(event.start)
          }}</span>
          <span class="min-w-0 flex-1">
            <span class="block text-xs font-medium text-n-ruby-11">
              {{ $t('SIDEBAR.CALENDAR_PAGE.DELETED') }}
            </span>
            <span class="flex items-center gap-1">
              <span
                class="min-w-0 flex-1 truncate text-sm text-n-ruby-11 line-through"
                >{{ event.summary }}</span
              >
              <AppointmentOriginLogo
                single-icon
                class="ms-auto shrink-0"
                :origin="event.origin"
                :size="14"
              />
            </span>
            <span
              v-if="event.deleted_by?.name"
              class="block text-xs text-n-slate-11 truncate"
              >{{ event.deleted_by.name }}</span
            >
            <span
              v-if="event.deleted_note"
              class="block text-xs text-n-ruby-11 truncate"
            >
              {{ event.deleted_note }}
            </span>
          </span>
        </button>
      </div>
    </section>
  </aside>
</template>
