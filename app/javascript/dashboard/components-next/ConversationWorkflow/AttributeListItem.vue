<script setup>
import { computed } from 'vue';

import AttributeActions from './AttributeActions.vue';
import BaseTableCell from 'dashboard/components-next/table/BaseTableCell.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import AttributeBadge from 'dashboard/components-next/CustomAttributes/AttributeBadge.vue';
import SettingsListItem from 'dashboard/routes/dashboard/settings/components/SettingsListItem.vue';

const props = defineProps({
  tableRow: { type: Boolean, default: false },
  attribute: {
    type: Object,
    required: true,
  },
  badges: {
    type: Array,
    default: () => [],
  },
});

const emit = defineEmits(['edit', 'delete', 'duplicate']);

const iconByType = {
  text: 'i-lucide-menu',
  checkbox: 'i-lucide-circle-check-big',
  list: 'i-lucide-list',
  date: 'i-lucide-calendar',
  datetime: 'i-lucide-calendar-clock',
  link: 'i-lucide-link',
  number: 'i-lucide-hash',
  currency: 'i-lucide-coins',
  percent: 'i-lucide-percent',
  multi_list: 'i-lucide-list-checks',
};

const attributeIcon = computed(() => {
  const typeKey = (
    props.attribute.attribute_display_type || props.attribute.type
  )?.toLowerCase();
  return iconByType[typeKey] || 'i-lucide-menu';
});

const categoryLabel = computed(() =>
  (props.attribute.category || props.attribute.Category || '').trim()
);

const description = computed(
  () => props.attribute.attribute_description || props.attribute.description
);
</script>

<template>
  <SettingsListItem
    v-if="!tableRow"
    :title="attribute.label"
    class="flex-wrap [&>div:first-child]:w-full [&>div:last-child]:ms-auto [&_.text-heading-3]:whitespace-normal [&_.text-heading-3]:break-words"
  >
    <template #icon>
      <Icon :icon="attributeIcon" class="size-5 text-n-slate-11" />
    </template>
    <template #badges>
      <Label :label="attribute.type" compact />
      <AttributeBadge
        v-for="badge in badges"
        :key="badge.type"
        :type="badge.type"
      />
    </template>
    <template #meta>
      <span class="truncate">{{ attribute.value }}</span>
      <template v-if="categoryLabel">
        <div class="w-px h-3 rounded-lg bg-n-strong shrink-0" />
        <span class="truncate">{{ categoryLabel }}</span>
      </template>
      <template v-if="description">
        <div class="w-px h-3 rounded-lg bg-n-strong shrink-0" />
        <span class="truncate">{{ description }}</span>
      </template>
    </template>
    <template #actions>
      <AttributeActions
        :attribute="attribute"
        @edit="emit('edit', $event)"
        @delete="emit('delete', $event)"
        @duplicate="emit('duplicate', $event)"
      />
    </template>
  </SettingsListItem>
  <tr v-else>
    <BaseTableCell class="w-1/4 min-w-0">
      <div class="flex items-center gap-2 min-w-0">
        <Icon :icon="attributeIcon" class="size-4 shrink-0 text-n-slate-11" />
        <span
          :title="attribute.label"
          class="truncate text-heading-3 text-n-slate-12"
          >{{ attribute.label }}</span
        >
        <AttributeBadge
          v-for="badge in badges"
          :key="badge.type"
          :type="badge.type"
        />
      </div>
    </BaseTableCell>
    <BaseTableCell class="w-1/5">
      <span :title="attribute.value" class="block truncate">{{
        attribute.value
      }}</span>
    </BaseTableCell>
    <BaseTableCell class="w-1/6">
      <Label :label="attribute.type" compact />
    </BaseTableCell>
    <BaseTableCell>
      <span :title="description" class="block truncate">{{ description }}</span>
    </BaseTableCell>
    <BaseTableCell class="w-32 !pe-0">
      <AttributeActions
        :attribute="attribute"
        @edit="emit('edit', $event)"
        @delete="emit('delete', $event)"
        @duplicate="emit('duplicate', $event)"
      />
    </BaseTableCell>
  </tr>
</template>
