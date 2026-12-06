<script setup>
import router from '../../routes/index';
const props = defineProps({
  backUrl: {
    type: [String, Object],
    default: '',
  },
  buttonLabel: {
    type: String,
    default: '',
  },
  compact: {
    type: Boolean,
    default: false,
  },
  icon: {
    type: String,
    default: 'i-lucide-chevron-left',
  },
  hideLabel: {
    type: Boolean,
    default: false,
  },
  measureLabel: {
    type: Boolean,
    default: false,
  },
  largeIcon: {
    type: Boolean,
    default: false,
  },
});

const goBack = () => {
  if (props.backUrl !== '') {
    router.push(props.backUrl);
  } else {
    router.go(-1);
  }
};

const buttonStyleClass = props.compact ? 'text-sm' : 'text-base';
</script>

<template>
  <button
    class="flex items-center p-0 font-normal cursor-pointer text-n-slate-11"
    :class="[
      buttonStyleClass,
      largeIcon && hideLabel ? 'h-8 min-w-8 justify-center' : '',
    ]"
    @click.capture="goBack"
  >
    <i class="-ml-1 text-lg" :class="[icon, largeIcon ? 'text-xl' : '']" />
    <span v-if="!hideLabel">{{
      buttonLabel || $t('GENERAL_SETTINGS.BACK')
    }}</span>
    <span
      v-if="measureLabel"
      aria-hidden="true"
      class="absolute -left-[10000px] invisible whitespace-nowrap pointer-events-none"
      :class="buttonStyleClass"
      data-back-label-measure
    >
      {{ buttonLabel || $t('GENERAL_SETTINGS.BACK') }}
    </span>
  </button>
</template>
