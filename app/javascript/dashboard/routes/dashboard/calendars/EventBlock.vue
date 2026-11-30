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
    class="relative col-start-1 z-[1] flex min-w-0 overflow-hidden rounded-md bg-n-surface-1/60 ps-2 pe-1 py-0.5 text-start text-n-slate-12 hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
    :class="
      event.rowSpan > SHORT_APPOINTMENT_MINUTES
        ? 'flex-col'
        : 'items-center gap-1'
    "
    :title="calendarEventTooltip(event, t)"
    @click.stop="emit('select', event)"
  >
    <span
      class="absolute inset-y-0 start-0 w-[0.1875rem]"
      :class="calendarEventStyle(event).dot"
      aria-hidden="true"
    />
    <span
      v-if="
        !compact &&
        (!event.rowSpan || event.rowSpan >= SHORT_APPOINTMENT_MINUTES)
      "
      class="flex min-w-0 items-center gap-1 text-xs leading-tight"
    >
      <span class="shrink-0 font-medium">{{ event.timeLabel }}</span>
      <AppointmentOriginLogo
        :origin="event.origin"
        :size="12"
        class="ms-auto"
      />
    </span>
    <span
      class="min-w-0 break-words text-xs leading-none line-clamp-3"
      :class="{ 'line-through': isCancelledEvent(event) }"
    >
      {{ displayTitle }}
    </span>
  </button>
</template>
