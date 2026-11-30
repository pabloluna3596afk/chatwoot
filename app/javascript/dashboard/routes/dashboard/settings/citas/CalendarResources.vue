<script setup>
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import CalendarHours from './CalendarHours.vue';
import { usesCalendar } from './useCitasPanel';
import {
  calendarDisplayName,
  connectionDisplayName,
} from 'dashboard/helper/calendarLabels';

defineProps({
  connections: { type: Array, required: true },
  calendarErrors: { type: Object, required: true },
  calendarLoading: { type: Object, required: true },
  calendars: { type: Array, required: true },
  assistants: { type: Array, required: true },
  withoutCalendar: { type: Array, required: true },
  assistantsFailed: Boolean,
  assistantsLoading: Boolean,
  calendarsLoading: Boolean,
});
const emit = defineEmits(['updated', 'retryCalendar', 'retryAssistants']);
const { t } = useI18n();
const { accountScopedRoute } = useAccount();
const assistantRoute = assistant =>
  accountScopedRoute('captain_assistants_settings_appointments_index', {
    assistantId: assistant.id,
  });
</script>

<template>
  <div class="flex min-w-0 flex-col gap-4">
    <section
      v-for="connection in connections.filter(
        item => calendarErrors[item.id] || calendarLoading[item.id]
      )"
      :key="connection.id"
      :role="calendarErrors[connection.id] ? 'alert' : 'status'"
      class="flex flex-wrap items-center gap-2 py-2 text-body-main"
      :class="
        calendarErrors[connection.id] ? 'text-n-ruby-11' : 'text-n-slate-11'
      "
    >
      <span
        v-if="calendarErrors[connection.id]"
        class="i-lucide-triangle-alert size-4 shrink-0"
        aria-hidden="true"
      />
      <span>{{ connectionDisplayName(connection, t) }}</span>
      <Spinner v-if="calendarLoading[connection.id]" />
      <p v-if="calendarErrors[connection.id]">
        {{ $t('CITAS_PANEL.SECTION_ERROR') }}
      </p>
      <Button
        v-if="calendarErrors[connection.id]"
        intent="link"
        size="sm"
        :label="$t('CITAS_PANEL.RETRY')"
        :is-loading="calendarLoading[connection.id]"
        @click="emit('retryCalendar', connection)"
      />
    </section>
    <div
      v-if="assistantsFailed"
      role="alert"
      class="flex flex-wrap items-center gap-2 text-body-main text-n-ruby-11"
    >
      <span
        class="i-lucide-triangle-alert size-4 shrink-0"
        aria-hidden="true"
      />
      <span>{{ $t('CITAS_PANEL.ASSISTANTS') }}</span>
      <p>{{ $t('CITAS_PANEL.SECTION_ERROR') }}</p>
      <Button
        intent="link"
        size="sm"
        :label="$t('CITAS_PANEL.RETRY')"
        @click="emit('retryAssistants')"
      />
    </div>
    <p
      v-if="
        !calendarsLoading &&
        !calendars.length &&
        !Object.values(calendarErrors).some(Boolean)
      "
      class="text-body-main text-n-slate-11"
    >
      {{ $t('CITAS_PANEL.NO_CALENDARS') }}
    </p>
    <section
      v-for="calendar in calendars"
      :key="`${calendar.connection.id}:${calendar.id}`"
      class="flex min-w-0 flex-col gap-4 py-3"
    >
      <div class="flex min-w-0 flex-wrap items-center gap-x-2 break-words">
        <h3 class="text-body-main font-medium text-n-slate-12">
          {{ calendarDisplayName(calendar, t) }}
        </h3>
        <p class="text-body-main text-n-slate-11">
          {{
            calendar.connection.email ||
            connectionDisplayName(calendar.connection, t)
          }}
        </p>
      </div>
      <CalendarHours :calendar="calendar" @updated="emit('updated', $event)" />
      <div class="grid grid-cols-[7rem_minmax(0,1fr)] gap-2 text-body-main">
        <span class="text-n-slate-11">{{ $t('CITAS_SCREEN.CAPTAIN') }}</span>
        <div class="flex min-w-0 flex-col gap-2">
          <template v-if="!assistantsFailed && !assistantsLoading">
            <div
              v-for="assistant in assistants.filter(item =>
                usesCalendar(item, calendar)
              )"
              :key="assistant.id"
              class="flex flex-wrap items-center justify-between gap-2"
            >
              <span class="text-body-main text-n-slate-12">{{
                assistant.name
              }}</span>
              <RouterLink
                v-slot="{ navigate }"
                :to="assistantRoute(assistant)"
                custom
              >
                <Button
                  intent="link"
                  size="sm"
                  class="!no-underline hover:!underline"
                  :label="$t('CITAS_PANEL.CONFIGURE_ASSISTANT')"
                  @click="navigate"
                />
              </RouterLink>
            </div>
            <p
              v-if="!assistants.some(item => usesCalendar(item, calendar))"
              class="text-body-main text-n-slate-11"
            >
              {{ $t('CITAS_PANEL.HUMAN_ONLY') }}
            </p>
          </template>
        </div>
      </div>
    </section>
    <section
      v-if="
        withoutCalendar.length &&
        !assistantsFailed &&
        !assistantsLoading &&
        !calendarsLoading
      "
      class="flex flex-col gap-3 py-3"
    >
      <h3 class="text-body-main font-medium text-n-slate-12">
        {{ $t('CITAS_PANEL.WITHOUT_CALENDAR') }}
      </h3>
      <div
        v-for="assistant in withoutCalendar"
        :key="assistant.id"
        class="flex flex-wrap items-center justify-between gap-2"
      >
        <span class="text-body-main text-n-slate-12">{{ assistant.name }}</span>
        <RouterLink
          v-slot="{ navigate }"
          :to="assistantRoute(assistant)"
          custom
        >
          <Button
            intent="link"
            size="sm"
            class="!no-underline hover:!underline"
            :label="$t('CITAS_PANEL.CHOOSE_CALENDAR')"
            @click="navigate"
          />
        </RouterLink>
      </div>
    </section>
    <p
      v-if="!assistants.length && !assistantsFailed && !assistantsLoading"
      class="text-body-main text-n-slate-11"
    >
      {{ $t('CITAS_PANEL.NO_ASSISTANTS') }}
    </p>
  </div>
</template>
