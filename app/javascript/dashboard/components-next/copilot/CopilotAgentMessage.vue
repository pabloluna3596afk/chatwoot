<script setup>
defineProps({
  message: {
    type: Object,
    required: true,
  },
});
</script>

<template>
  <div class="space-y-1 text-n-slate-12">
    <div class="font-bold text-n-blue-11">{{ $t('CAPTAIN.COPILOT.YOU') }}</div>
    <div class="break-words">
      {{ message.content }}
    </div>
    <div v-if="message.status === 'stopped'" class="text-xs text-n-slate-11">
      {{ $t('CAPTAIN.COPILOT.STOPPED') }}
    </div>
  </div>
</template>
