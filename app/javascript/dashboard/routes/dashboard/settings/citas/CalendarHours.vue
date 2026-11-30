<script setup>
import { computed, ref } from 'vue';
import { useTimeoutFn } from '@vueuse/core';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Checkbox from 'dashboard/components-next/checkbox/Checkbox.vue';

const props = defineProps({ calendar: { type: Object, required: true } });
const emit = defineEmits(['updated']);
const { t, locale } = useI18n();
const saving = ref(false);
const saved = ref(false);
const SAVED_DURATION = 2000;
const { start: hideSaved, stop: clearSavedTimer } = useTimeoutFn(
  () => {
    saved.value = false;
  },
  SAVED_DURATION,
  { immediate: false }
);
const ALL_DAYS = [0, 1, 2, 3, 4, 5, 6];
const DAY_ORDER = [1, 2, 3, 4, 5, 6, 0];
const hours = Array.from({ length: 24 }, (_, hour) => ({
  value: hour,
  label: `${String(hour).padStart(2, '0')}:00`,
}));
const endHours = computed(() =>
  hours.filter(hour => hour.value > (props.calendar.hour_start ?? 8))
);
const weekdayLabel = day =>
  new Intl.DateTimeFormat(locale.value, { weekday: 'long' }).format(
    new Date(2030, 0, 13 + day)
  );
const save = async changes => {
  saving.value = true;
  saved.value = false;
  clearSavedTimer();
  const calendar = { ...props.calendar, ...changes };
  try {
    const { data } = await CalendarAPI.updateCalendars(calendar.connection.id, [
      {
        external_id: calendar.id,
        summary: calendar.summary,
        is_enabled: calendar.enabled,
        hour_start: calendar.hour_start ?? 8,
        hour_end: calendar.hour_end ?? 20,
        working_days: calendar.working_days ?? ALL_DAYS,
      },
    ]);
    saved.value = true;
    hideSaved();
    emit('updated', {
      ...data.payload.find(item => item.id === calendar.id),
      connection: calendar.connection,
    });
  } catch (error) {
    useAlert(
      error.response?.data?.error ||
        t('INTEGRATION_SETTINGS.CALENDARS.SAVE_ERROR')
    );
  } finally {
    saving.value = false;
  }
};
const updateStart = hour =>
  save({
    hour_start: hour,
    hour_end: Math.max(props.calendar.hour_end ?? 20, hour + 1),
  });
const toggleDay = day => {
  const days = props.calendar.working_days ?? ALL_DAYS;
  const next = days.includes(day)
    ? days.filter(value => value !== day)
    : [...days, day].sort((a, b) => a - b);
  if (next.length) save({ working_days: next });
};
</script>

<template>
  <div class="flex min-w-0 flex-col gap-3">
    <span
      class="flex min-h-5 items-center justify-end gap-1 text-xs text-n-slate-11"
      aria-live="polite"
      data-testid="calendar-hours-saved"
    >
      <template v-if="saved"
        ><span class="i-lucide-check size-4" aria-hidden="true" />{{
          $t('CITAS_SCREEN.SAVED')
        }}</template
      >
    </span>
    <table class="w-full table-fixed text-body-main">
      <thead>
        <tr class="border-b border-n-weak">
          <th
            scope="col"
            class="w-20 py-2 text-start text-heading-3 text-n-slate-12"
          >
            {{ $t('INBOX_MGMT.BUSINESS_HOURS.DAY.DAY') }}
          </th>
          <th
            scope="col"
            class="w-14 py-2 text-start text-heading-3 text-n-slate-12"
          >
            {{ $t('CITAS_SCREEN.AVAILABLE') }}
          </th>
          <th
            scope="col"
            class="py-2 text-start text-heading-3 text-n-slate-12"
          >
            {{ $t('INBOX_MGMT.BUSINESS_HOURS.DAY.HOURS') }}
          </th>
        </tr>
      </thead>
      <tbody class="divide-y divide-n-weak">
        <tr v-for="day in DAY_ORDER" :key="day" class="h-14">
          <th
            scope="row"
            class="py-2 text-start font-normal capitalize text-n-slate-12"
          >
            {{ weekdayLabel(day) }}
          </th>
          <td class="py-2">
            <Checkbox
              :model-value="(calendar.working_days ?? ALL_DAYS).includes(day)"
              :disabled="saving"
              :aria-label="weekdayLabel(day)"
              :data-testid="`calendar-day-${day}`"
              @update:model-value="toggleDay(day)"
            />
          </td>
          <td class="py-2">
            <div
              v-if="(calendar.working_days ?? ALL_DAYS).includes(day)"
              class="flex min-w-0 items-center gap-2"
            >
              <ComboBox
                trigger-class="!px-1.5 !py-2 text-xs"
                :model-value="calendar.hour_start ?? 8"
                :options="hours.filter(hour => hour.value < 23)"
                :allow-deselect="false"
                :disabled="saving"
                :aria-label="`${weekdayLabel(day)} · ${$t('CITAS_PANEL.START')}`"
                :show-search="false"
                @update:model-value="updateStart"
              />
              <span class="text-n-slate-11" aria-hidden="true">{{
                $t('CITAS_SCREEN.TIME_TO')
              }}</span>
              <ComboBox
                trigger-class="!px-1.5 !py-2 text-xs"
                :model-value="calendar.hour_end ?? 20"
                :options="endHours"
                :allow-deselect="false"
                :disabled="saving"
                :aria-label="`${weekdayLabel(day)} · ${$t('CITAS_PANEL.END')}`"
                :show-search="false"
                @update:model-value="hour => save({ hour_end: hour })"
              />
            </div>
            <span v-else class="text-n-slate-11">{{
              $t('INBOX_MGMT.BUSINESS_HOURS.DAY.UNAVAILABLE')
            }}</span>
          </td>
        </tr>
      </tbody>
    </table>
    <p class="m-0 text-xs text-n-slate-11">
      {{ $t('CITAS_SCREEN.SHARED_HOURS') }}
    </p>
  </div>
</template>
