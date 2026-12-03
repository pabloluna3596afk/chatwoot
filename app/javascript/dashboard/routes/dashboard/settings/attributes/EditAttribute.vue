<script setup>
import AttributeForm from './AttributeForm.vue';
defineProps({
  selectedAttribute: { type: Object, required: true },
});
const emit = defineEmits(['onClose']);
</script>

<template>
  <AttributeForm
    :selected-attribute="selectedAttribute"
    @close="emit('onClose')"
  />
</template>
