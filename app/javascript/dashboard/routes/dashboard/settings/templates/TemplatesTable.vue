<script setup>
import { computed } from 'vue';
import BaseTable from 'dashboard/components-next/table/BaseTable.vue';
import BaseTableRow from 'dashboard/components-next/table/BaseTableRow.vue';
import BaseTableCell from 'dashboard/components-next/table/BaseTableCell.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  mobileActions: { type: Boolean, default: true },
  cardsOnMobile: { type: Boolean, default: false },
  columns: { type: Array, required: true },
  items: { type: Array, required: true },
  total: { type: Number, required: true },
  page: { type: Number, required: true },
  pageSize: { type: Number, required: true },
  perPageOptions: { type: Array, default: () => [] },
});
const emit = defineEmits(['update:page', 'update:pageSize', 'open']);
const MOBILE_LINES = [
  ['NAME', 'STATUS'],
  ['LANGUAGE', 'CATEGORY', 'TYPE', 'INBOX'],
  ['UPDATED', 'ACTIONS'],
];
const mobileLines = computed(() =>
  MOBILE_LINES.map(line =>
    line
      .map(key => props.columns.find(column => column.key === key))
      .filter(
        column => column && (column.key !== 'ACTIONS' || props.mobileActions)
      )
  )
);
const CENTERED_COLUMNS = ['CATEGORY', 'TYPE', 'STATUS', 'META_STATUS'];
const columnClasses = key => {
  const widths = {
    NAME: 'w-[13rem] min-w-[13rem] max-w-[13rem]',
    CATEGORY:
      'hidden xl:table-cell xl:w-[7rem] xl:min-w-[7rem] xl:max-w-[7rem]',
    INBOX:
      'hidden xl:table-cell xl:w-[12rem] xl:min-w-[12rem] xl:max-w-[12rem]',
    LANGUAGE:
      'hidden lg:table-cell lg:w-[5rem] lg:min-w-[5rem] lg:max-w-[5rem] truncate',
    TYPE: 'hidden lg:table-cell lg:w-[3rem] lg:min-w-[3rem] lg:max-w-[3rem]',
    STATUS: 'w-[10rem] min-w-[10rem] max-w-[10rem]',
    META_STATUS: 'w-[9rem] min-w-[9rem] max-w-[9rem]',
    UPDATED:
      'hidden 2xl:table-cell 2xl:w-[8rem] 2xl:min-w-[8rem] 2xl:max-w-[8rem]',
    ACTIONS:
      'sticky right-0 z-10 w-[8rem] min-w-[8rem] max-w-[8rem] bg-n-solid-1 shadow-[-0.5rem_0_0.5rem_-0.5rem_rgba(0,0,0,0.2)]',
  };
  const alignment = CENTERED_COLUMNS.includes(key) ? ' !text-center' : '';
  return (widths[key] || '') + alignment;
};
</script>

<template>
  <div
    :class="{
      'pb-[calc(1.5rem+env(safe-area-inset-bottom))] md:pb-0': cardsOnMobile,
    }"
  >
    <BaseTable
      :class="{ 'hidden md:block': cardsOnMobile }"
      :headers="columns.map(column => column.label)"
      :items="items"
      fixed
      :header-classes="[...columns.map(column => columnClasses(column.key))]"
    >
      <template #row>
        <BaseTableRow
          v-for="item in items"
          :key="item.key || item.id"
          :item="item"
          tabindex="0"
          class="cursor-pointer hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-n-brand"
          @click="emit('open', item)"
          @keydown.enter.self="emit('open', item)"
        >
          <BaseTableCell
            v-for="column in columns"
            :key="column.key"
            :align="CENTERED_COLUMNS.includes(column.key) ? 'center' : 'start'"
            class="h-12 !py-2 whitespace-nowrap overflow-hidden text-ellipsis"
            :class="columnClasses(column.key)"
          >
            <slot :name="column.key" :item="item">
              {{ item[column.key] }}
            </slot>
          </BaseTableCell>
        </BaseTableRow>
      </template>
    </BaseTable>
    <div
      v-if="cardsOnMobile"
      class="grid gap-3 md:hidden"
      data-testid="template-cards"
    >
      <article
        v-for="item in items"
        :key="item.key || item.id"
        class="grid min-w-0 gap-1 px-3 py-2 border rounded-xl border-n-weak bg-n-solid-1 cursor-pointer focus-visible:outline focus-visible:outline-n-brand"
        tabindex="0"
        @click="emit('open', item)"
        @keydown.enter.self="emit('open', item)"
      >
        <div class="grid min-w-0 gap-1">
          <dl
            v-for="(line, index) in mobileLines"
            :key="index"
            class="flex min-w-0 items-center gap-2 min-h-6"
          >
            <div
              v-for="column in line"
              :key="column.key"
              class="min-w-0 text-xs text-n-slate-11"
              :class="
                ['NAME', 'INBOX', 'UPDATED'].includes(column.key)
                  ? 'flex-1 truncate'
                  : 'shrink-0'
              "
            >
              <dt class="sr-only">
                {{ column.label }}
              </dt>
              <dd>
                <MenuPopover
                  v-if="column.key === 'ACTIONS' && $slots.ACTIONS"
                  :label="column.label"
                  panel-class="w-auto p-2"
                  @click.stop
                >
                  <template #trigger="{ toggle, open }">
                    <Button
                      intent="tertiary"
                      size="sm"
                      class="!h-6"
                      icon="i-lucide-ellipsis"
                      :aria-label="
                        column.label + ': ' + (item.name || item.title || '')
                      "
                      aria-haspopup="dialog"
                      :aria-expanded="open"
                      @click.stop="toggle"
                    />
                  </template>
                  <template #content="{ close }">
                    <div @click.capture="close()" @click.stop>
                      <slot name="ACTIONS" :item="item" :compact="true" />
                    </div>
                  </template>
                </MenuPopover>
                <slot v-else :name="column.key" :item="item" :compact="true">
                  {{ item[column.key] }}
                </slot>
              </dd>
            </div>
          </dl>
        </div>
      </article>
    </div>
    <PaginationFooter
      v-if="total"
      :current-page="page"
      :total-items="total"
      :items-per-page="pageSize"
      :per-page-options="perPageOptions"
      current-page-info="WHATSAPP_TEMPLATE_MGMT.TABLE.COUNT"
      class="!px-0"
      @update:current-page="emit('update:page', $event)"
      @update:items-per-page="emit('update:pageSize', $event)"
    />
  </div>
</template>
