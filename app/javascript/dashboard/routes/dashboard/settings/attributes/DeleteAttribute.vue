<script setup>
import { onMounted, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';

defineProps({
  attribute: { type: Object, required: true },
  isLoading: { type: Boolean, default: false },
});
const emit = defineEmits(['close', 'confirm']);
const dialog = ref(null);
const confirmation = ref('');
onMounted(() => dialog.value.open());
</script>

<template>
  <Dialog
    ref="dialog"
    type="alert"
    :title="
      $t('ATTRIBUTES_MGMT.DELETE.CONFIRM.TITLE', {
        attributeName: attribute.attribute_display_name,
      })
    "
    :description="$t('ATTRIBUTES_MGMT.DELETE.CONFIRM.MESSAGE')"
    :confirm-button-label="$t('ATTRIBUTES_MGMT.DELETE.BUTTON_TEXT')"
    :cancel-button-label="$t('ATTRIBUTES_MGMT.DELETE.CONFIRM.NO')"
    :disable-confirm-button="
      confirmation.trim() !== attribute.attribute_display_name.trim()
    "
    :is-loading="isLoading"
    @confirm="emit('confirm')"
    @close="emit('close')"
  >
    <Input
      v-model="confirmation"
      :label="$t('ATTRIBUTES_MGMT.DELETE.CONFIRM.INPUT_LABEL')"
      :placeholder="
        $t('ATTRIBUTES_MGMT.DELETE.CONFIRM.PLACE_HOLDER', {
          attributeName: attribute.attribute_display_name,
        })
      "
      required
      autofocus
    />
  </Dialog>
</template>
