<script setup>
import { useMapGetter } from 'dashboard/composables/store';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';

const assistantFlags = useMapGetter('captainAssistants/getUIFlags');
</script>

<template>
  <section
    v-if="assistantFlags.fetchingList"
    class="flex h-full min-w-0 flex-1 items-center justify-center"
  >
    <Spinner />
  </section>
  <span v-else class="hidden" />
</template>
