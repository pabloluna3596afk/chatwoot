<script setup>
import AttributeForm from './AttributeForm.vue';
defineProps({
  onClose: { type: Function, default: () => {} },
  selectedAttributeModelTab: { type: Number, default: 0 },
});
</script>

<template>
  <AttributeForm
    :selected-attribute-model-tab="selectedAttributeModelTab"
    @close="onClose"
  />
</template>
