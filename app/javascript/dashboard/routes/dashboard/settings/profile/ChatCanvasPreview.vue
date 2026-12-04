<script setup>
import { useId } from 'vue';

defineProps({
  appearance: {
    type: Object,
    required: true,
  },
});

const previewId = useId();
const previewFill = 'url(#' + previewId + ')';
</script>

<template>
  <svg class="w-full rounded-lg border border-n-weak" aria-hidden="true">
    <defs>
      <pattern
        v-if="appearance.tile"
        :id="previewId"
        patternUnits="userSpaceOnUse"
        :width="appearance.tileSize.width"
        :height="appearance.tileSize.height"
      >
        <image
          :href="appearance.tile"
          :width="appearance.tileSize.width"
          :height="appearance.tileSize.height"
        />
      </pattern>
      <linearGradient
        v-else-if="appearance.gradientEnd"
        :id="previewId"
        x2="100%"
        y2="100%"
      >
        <stop :stop-color="appearance.color" />
        <stop offset="1" :stop-color="appearance.gradientEnd" />
      </linearGradient>
    </defs>
    <rect
      width="100%"
      height="100%"
      :fill="appearance.gradientEnd ? previewFill : appearance.color"
    />
    <rect
      v-if="appearance.tile"
      width="100%"
      height="100%"
      :fill="previewFill"
    />
  </svg>
</template>
