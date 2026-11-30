<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { appointmentOriginLabel } from 'dashboard/helper/calendarLabels';
import ChannelIcon from 'next/icon/ChannelIcon.vue';
import Icon from 'next/icon/Icon.vue';
import Logo from 'next/icon/Logo.vue';
import googleLogo from 'dashboard/assets/images/integrations/google.svg';

// Where an appointment was born: the channel of its conversation, the CRM, or the external calendar.
const props = defineProps({
  origin: {
    type: Object,
    default: null,
  },
  singleIcon: { type: Boolean, default: false },
  size: {
    type: Number,
    default: 16,
  },
});

const { t } = useI18n();

const type = computed(() => props.origin?.type);
const label = computed(() => appointmentOriginLabel(props.origin, t));
const byCaptain = computed(() => Boolean(props.origin?.by_captain));
const originTooltip = computed(() =>
  props.singleIcon && byCaptain.value
    ? `${label.value} · ${t('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN')}`
    : label.value
);
const sizeStyle = computed(() => ({
  width: `${props.size}px`,
  height: `${props.size}px`,
}));
</script>

<template>
  <span v-if="type" class="inline-flex shrink-0 items-center gap-1">
    <span
      v-tooltip.top="originTooltip"
      class="inline-flex shrink-0 items-center justify-center"
      :style="sizeStyle"
      :aria-label="originTooltip"
      :data-testid="`appointment-origin-${type}`"
    >
      <ChannelIcon
        v-if="type === 'conversation' && origin.channel_type"
        :inbox="{ channel_type: origin.channel_type }"
        use-brand-icon
        class="size-full"
      />
      <Logo v-else-if="type === 'crm'" class="size-full object-contain" />
      <Icon
        v-else-if="type === 'conversation'"
        icon="i-lucide-message-circle"
        class="size-full text-n-slate-11"
      />
      <img v-else :src="googleLogo" alt="" class="size-full rounded-sm" />
    </span>
    <span
      v-if="byCaptain && !singleIcon"
      v-tooltip.top="t('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN')"
      class="i-woot-captain shrink-0 text-n-teal-11"
      :style="sizeStyle"
      :aria-label="t('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN')"
      data-testid="appointment-origin-captain"
    />
  </span>
</template>
