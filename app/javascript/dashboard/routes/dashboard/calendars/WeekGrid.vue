<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useNow } from '@vueuse/core';
import EventBlock from './EventBlock.vue';
import {
  calendarEventStyle,
  isCancelledEvent,
} from 'dashboard/helper/appointmentStatus';
import {
  GRID_ROWS_PER_HOUR,
  gridRowStyle,
  layoutDayEvents,
} from 'dashboard/helper/calendarGrid';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import {
  HOUR_END,
  HOUR_START,
  dayNumberFromKey,
  slotFromClick,
  weekDays,
} from 'dashboard/helper/calendarTime';

const props = defineProps({
  weekStartKey: { type: String, required: true },
  events: { type: Array, default: () => [] },
  hourStart: { type: Number, default: HOUR_START },
  hourEnd: { type: Number, default: HOUR_END },
  workingDays: { type: Array, default: () => [0, 1, 2, 3, 4, 5, 6] },
});

const emit = defineEmits(['slotClick', 'event-click']);

const {
  timezone,
  calendarEventTooltip,
  eventDateKey,
  formatTime,
  nowLinePercent,
  todayKey,
} = useCalendarTime();

const { t, locale } = useI18n();
const now = useNow({ interval: 60_000 });
const hours = computed(() =>
  Array.from(
    { length: props.hourEnd - props.hourStart },
    (_, index) => props.hourStart + index
  )
);
const gridStyle = computed(() => ({
  gridTemplateRows: `repeat(${hours.value.length * GRID_ROWS_PER_HOUR}, minmax(0, calc(1rem/15)))`,
}));
const today = computed(() => todayKey(now.value));
const nowLineTop = computed(() =>
  nowLinePercent(props.hourStart, props.hourEnd, now.value)
);
const days = computed(() =>
  weekDays(props.weekStartKey).map(dateKey => ({
    dateKey,
    working: props.workingDays.includes(
      new Date(`${dateKey}T12:00:00Z`).getUTCDay()
    ),
    label: new Intl.DateTimeFormat(locale.value, {
      weekday: 'short',
      timeZone: 'UTC',
    }).format(new Date(`${dateKey}T12:00:00Z`)),
    fullLabel: new Intl.DateTimeFormat(locale.value, {
      dateStyle: 'full',
      timeZone: 'UTC',
    }).format(new Date(`${dateKey}T12:00:00Z`)),
    dayNumber: dayNumberFromKey(dateKey),
    allDay: props.events.filter(
      event => event.all_day && eventDateKey(event.start) === dateKey
    ),
    groups: layoutDayEvents(
      props.events,
      dateKey,
      props.hourStart,
      props.hourEnd,
      timezone.value
    ),
  }))
);
const onColumnClick = (event, dateKey) => {
  const rect = event.currentTarget.getBoundingClientRect();
  const slot = slotFromClick(
    event.clientY,
    rect.top,
    rect.height,
    props.hourStart,
    props.hourEnd
  );
  emit('slotClick', { dateKey, ...slot });
};
</script>

<template>
  <div class="hidden md:flex flex-col min-h-0 flex-1 overflow-auto">
    <div
      class="grid grid-cols-[3.5rem_repeat(7,minmax(0,1fr))] sticky top-0 bg-n-surface-1 z-10"
    >
      <div />
      <div
        v-for="day in days"
        :key="day.dateKey"
        class="px-2 py-2"
        :aria-label="day.fullLabel"
        :class="{ 'text-n-slate-10': !day.working }"
      >
        <div class="flex items-center gap-1.5 capitalize">
          <span
            class="inline-flex items-center justify-center size-7 shrink-0 rounded-full text-xs font-medium"
            :class="
              day.dateKey === today
                ? 'bg-n-blue-9 text-white'
                : day.working
                  ? 'text-n-slate-12'
                  : 'text-n-slate-10'
            "
          >
            {{ day.dayNumber }}
          </span>
          <span
            class="text-xs truncate font-medium"
            :class="day.working ? 'text-n-slate-12' : 'text-n-slate-10'"
            >{{ day.label }}</span
          >
        </div>
      </div>
    </div>
    <div
      v-if="days.some(day => day.allDay.length)"
      class="grid grid-cols-[3.5rem_repeat(7,minmax(0,1fr))] min-h-10"
    >
      <div class="text-xs text-n-slate-11 px-1 py-1">
        {{ $t('SIDEBAR.CALENDAR_PAGE.ALL_DAY') }}
      </div>
      <div
        v-for="day in days"
        :key="`all-${day.dateKey}`"
        class="px-1 py-1 flex flex-col gap-1"
      >
        <button
          v-for="event in day.allDay"
          :key="event.id"
          type="button"
          class="flex items-center gap-1 truncate rounded px-1 text-xs text-start text-n-slate-12 hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
          :title="calendarEventTooltip(event, t)"
          :class="[{ 'line-through': isCancelledEvent(event) }]"
          @click="emit('event-click', event)"
        >
          <span
            class="size-2 shrink-0 rounded-full"
            :class="calendarEventStyle(event).dot"
            aria-hidden="true"
          /><span class="truncate">{{ event.summary }}</span>
        </button>
      </div>
    </div>
    <div class="grid grid-cols-[3.5rem_repeat(7,minmax(0,1fr))] relative">
      <div>
        <div v-for="hour in hours" :key="hour" class="relative h-16">
          <span
            class="absolute end-1 text-xs leading-none tabular-nums text-n-slate-11"
            :class="hour === hourStart ? 'top-0' : '-top-[0.4375rem]'"
          >
            <!-- eslint-disable-next-line vue/no-bare-strings-in-template -->
            {{ `${String(hour).padStart(2, '0')}:00` }}
          </span>
        </div>
      </div>
      <div
        v-for="day in days"
        :key="day.dateKey"
        class="relative grid min-w-0 cursor-pointer border-s border-n-weak px-1"
        :style="gridStyle"
        :class="{ 'bg-n-alpha-1': !day.working }"
        @click="onColumnClick($event, day.dateKey)"
      >
        <div
          aria-hidden="true"
          class="absolute inset-x-0 top-0 border-t border-n-weak/80 pointer-events-none"
        />
        <div class="absolute inset-0 flex flex-col pointer-events-none">
          <div
            v-for="hour in hours"
            :key="hour"
            class="h-16 shrink-0 border-b border-n-weak/80"
          >
            <div class="h-8 border-b border-dashed border-n-weak/40" />
          </div>
        </div>
        <div
          v-for="group in day.groups"
          :key="group.lanes[0][0].id"
          class="flex min-w-0 gap-1 z-[1] col-start-1"
          :style="gridRowStyle(group.row, group.endRow - group.row)"
        >
          <div
            v-for="(lane, index) in group.lanes"
            :key="index"
            class="grid auto-rows-[calc(1rem/15)] flex-1 min-w-0"
          >
            <EventBlock
              v-for="event in lane"
              :key="event.id"
              :event="{ ...event, timeLabel: formatTime(event.start) }"
              :compact="group.lanes.length > 1"
              :style="gridRowStyle(event.row - group.row, event.rowSpan)"
              @select="emit('event-click', $event)"
            />
          </div>
        </div>
        <div
          v-if="day.dateKey === today && nowLineTop !== null"
          class="absolute inset-x-0 h-[0.09375rem] bg-n-ruby-9 pointer-events-none z-[2]"
          :style="{ top: `${nowLineTop}%` }"
        >
          <span
            class="absolute -start-1 -top-[0.1875rem] size-2 rounded-full bg-n-ruby-9"
          />
        </div>
      </div>
    </div>
  </div>
</template>
