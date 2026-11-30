<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import AppointmentOriginLogo from 'dashboard/components/widgets/conversation/AppointmentOriginLogo.vue';

import {
  calendarEventStyle,
  isCancelledEvent,
} from 'dashboard/helper/appointmentStatus';

const props = defineProps({
  event: { type: Object, required: true },
  compact: { type: Boolean, default: false },
});

const emit = defineEmits(['select']);

const { calendarEventTooltip } = useCalendarTime();

const { t } = useI18n();
const SHORT_APPOINTMENT_MINUTES = 30;
const APPOINTMENT_TITLE_PREFIX = /^(?:Cita|Appointment)\s*·\s*/i;
const displayTitle = computed(() =>
  props.compact
    ? props.event.summary.replace(APPOINTMENT_TITLE_PREFIX, '')
    : props.event.summary
);
</script>

<template>
  <button
    type="button"
    class="relative col-start-1 z-[1] flex min-w-0 overflow-hidden rounded-md bg-n-surface-1/60 ps-2 pe-1 text-start text-n-slate-12 hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
    :class="
      event.rowSpan > SHORT_APPOINTMENT_MINUTES
        ? 'flex-col gap-0.5 py-0.5'
        : 'items-center gap-1 py-0'
    "
    :title="calendarEventTooltip(event, t)"
    :aria-label="calendarEventTooltip(event, t)"
    @click.stop="emit('select', event)"
  >
    <span
      class="absolute inset-y-0 start-0 w-[0.1875rem]"
      :class="calendarEventStyle(event).dot"
      aria-hidden="true"
    />
    <span
      v-if="
        event.rowSpan > SHORT_APPOINTMENT_MINUTES ||
        (!compact &&
          (!event.rowSpan || event.rowSpan === SHORT_APPOINTMENT_MINUTES))
      "
      class="order-2 flex min-w-0 shrink-0 items-center gap-1 text-xs leading-tight"
    >
      <span class="shrink-0 font-medium">{{ event.timeLabel }}</span>
      <AppointmentOriginLogo
        v-if="!compact && event.rowSpan > SHORT_APPOINTMENT_MINUTES"
        :origin="event.origin"
        :size="12"
        class="ms-auto"
      />
    </span>
    <span
      class="min-w-0 text-xs leading-tight"
      :class="[
        event.rowSpan > SHORT_APPOINTMENT_MINUTES
          ? 'line-clamp-2 break-words'
          : 'flex-1 truncate',
        { 'line-through': isCancelledEvent(event) },
      ]"
    >
      {{ displayTitle }}
    </span>
  </button>
</template>
