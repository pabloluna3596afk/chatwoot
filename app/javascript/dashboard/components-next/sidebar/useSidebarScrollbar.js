import { computed, ref } from 'vue';
import {
  useEventListener,
  usePreferredReducedMotion,
  useTransition,
} from '@vueuse/core';
import { SIDEBAR_SCROLLBAR, SIDEBAR_SCROLLBAR_BORDERS } from './sidebarStyles';

const HOVER_DURATION_MS = 120;
const EXPANDED_STEP = SIDEBAR_SCROLLBAR_BORDERS.length - 1;

export const useSidebarScrollbar = target => {
  const hovered = ref(false);
  const reducedMotion = usePreferredReducedMotion();
  const step = useTransition(
    computed(() => (hovered.value ? EXPANDED_STEP : 0)),
    {
      duration: HOVER_DURATION_MS,
      disabled: computed(() => reducedMotion.value === 'reduce'),
    }
  );

  useEventListener(target, ['pointerenter', 'pointermove'], event => {
    const element = target.value;
    const railWidth = element.offsetWidth - element.clientWidth;
    const rect = element.getBoundingClientRect();
    const isRTL = getComputedStyle(element).direction === 'rtl';
    const overRail = isRTL
      ? event.clientX >= rect.left && event.clientX < rect.left + railWidth
      : event.clientX >= rect.right - railWidth && event.clientX < rect.right;

    hovered.value =
      element.scrollHeight > element.clientHeight &&
      event.clientY >= rect.top &&
      event.clientY < rect.bottom &&
      overRail;
  });

  useEventListener(target, 'pointerleave', () => {
    hovered.value = false;
  });

  return computed(() => [
    SIDEBAR_SCROLLBAR,
    SIDEBAR_SCROLLBAR_BORDERS[Math.round(step.value)],
  ]);
};
