<script setup>
import Button from 'dashboard/components-next/button/Button.vue';
defineProps({ attribute: { type: Object, required: true } });
const emit = defineEmits(['edit', 'delete', 'duplicate']);
</script>

<template>
  <div class="flex gap-2 justify-end shrink-0">
    <Button
      v-tooltip.top="$t('ATTRIBUTES_MGMT.DUPLICATE.TOOLTIP')"
      :aria-label="$t('ATTRIBUTES_MGMT.DUPLICATE.TOOLTIP')"
      icon="i-woot-clone"
      intent="secondary"
      color="slate"
      variant="solid"
      size="sm"
      @click="emit('duplicate', attribute)"
    />
    <Button
      v-tooltip.top="$t('ATTRIBUTES_MGMT.LIST.BUTTONS.EDIT')"
      :aria-label="$t('ATTRIBUTES_MGMT.LIST.BUTTONS.EDIT')"
      icon="i-woot-edit-pen"
      intent="secondary"
      color="slate"
      variant="solid"
      size="sm"
      @click="emit('edit', attribute)"
    />
    <Button
      v-tooltip.top="$t('ATTRIBUTES_MGMT.LIST.BUTTONS.DELETE')"
      :aria-label="$t('ATTRIBUTES_MGMT.LIST.BUTTONS.DELETE')"
      icon="i-woot-bin"
      intent="destructive"
      color="slate"
      variant="solid"
      size="sm"
      class="hover:enabled:text-n-ruby-11 hover:enabled:bg-n-ruby-2"
      @click="emit('delete', attribute)"
    />
  </div>
</template>
