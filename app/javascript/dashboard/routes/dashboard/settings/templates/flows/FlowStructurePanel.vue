<script setup>
import { computed, nextTick, ref, toRaw, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Draggable from 'vuedraggable';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { BLOCK_TYPES, LIMITS, TEXT_TYPES } from './flowDefinition';

const props = defineProps({
  screens: { type: Array, required: true },
  screenIndex: { type: Number, required: true },
  selected: { type: Number, default: null },
  blockKey: { type: Function, required: true },
});
const emit = defineEmits([
  'selectScreen',
  'addScreen',
  'renameScreen',
  'duplicateScreen',
  'removeScreen',
  'reorderScreens',
  'selectBlock',
  'addBlock',
  'removeBlock',
  'duplicateBlock',
  'moveBlock',
  'reorderBlocks',
]);
const { t } = useI18n();
const screenList = ref(null);
const fieldList = ref(null);
const expanded = ref(true);
const selectScreen = index => {
  expanded.value = true;
  emit('selectScreen', index);
};
const toggleScreen = index => {
  if (index === props.screenIndex) expanded.value = !expanded.value;
  else selectScreen(index);
};
const search = ref('');
const catalog = ref(null);
const screenDialog = ref(null);
const screenTitle = ref('');
const screenLimitReached = computed(
  () => props.screens.length >= LIMITS.screens
);
const addScreenHint = computed(() =>
  screenLimitReached.value
    ? t('WHATSAPP_FLOWS.ERRORS.too_many_screens', { limit: LIMITS.screens })
    : t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN')
);
const canAddScreen = computed(
  () =>
    screenTitle.value.trim().length > 0 &&
    screenTitle.value.trim().length <= LIMITS.screenTitle &&
    props.screens.length < LIMITS.screens
);
const openScreenDialog = () => {
  screenTitle.value = t('WHATSAPP_FLOWS.EDITOR.DEFAULT_SCREEN_TITLE', {
    n: props.screens.length + 1,
  });
  screenDialog.value.open();
};
const confirmAddScreen = () => {
  if (!canAddScreen.value) return;
  screenDialog.value.close();
  emit('addScreen', screenTitle.value.trim());
};
const openCatalog = () => {
  search.value = '';
  catalog.value.open();
};
const moveDialog = ref(null);
const pendingMove = ref(null);
const addFieldButton = ref(null);
const removeDialog = ref(null);
const pendingRemoval = ref(null);
const pendingRemovalIndex = ref(null);
const announcement = ref('');
const blocks = computed(() => props.screens[props.screenIndex].blocks);
watch(
  () => props.screenIndex,
  () => {
    expanded.value = true;
    nextTick(() => {
      screenList.value?.$el
        ?.querySelector('[aria-pressed="true"]')
        ?.scrollIntoView?.({ block: 'nearest' });
    });
  }
);
const DRAG_OPTIONS = {
  animation: 150,
  ghostClass: 'opacity-40',
  delay: 150,
  delayOnTouchOnly: true,
};
const SCREEN_DRAG_GROUP = {
  name: 'whatsapp-flow-screens',
  pull: false,
  put: false,
};
const FIELD_DRAG_GROUP = {
  name: 'whatsapp-flow-fields',
  pull: false,
  put: false,
};
const screenKeys = new WeakMap();
let screenKeyCount = 0;
const screenKey = item => {
  const raw = toRaw(item);
  if (!screenKeys.has(raw)) {
    screenKeyCount += 1;
    screenKeys.set(raw, screenKeyCount);
  }
  return screenKeys.get(raw);
};
const screenLabel = (screen, index) =>
  t('WHATSAPP_FLOWS.EDITOR.SCREEN_TAB', {
    n: index + 1,
    title: screen.title || t('WHATSAPP_FLOWS.EDITOR.SCREEN_UNTITLED'),
  });
const fieldLabel = block => {
  if (TEXT_TYPES.includes(block.type))
    return block.text?.trim() || t(`WHATSAPP_FLOWS.BLOCKS.${block.type}`);
  const type = ['email', 'phone', 'number'].includes(block.input)
    ? block.input
    : block.type;
  return block.label?.trim() || t(`WHATSAPP_FLOWS.BLOCKS.${type}`);
};
const fieldIcon = block =>
  BLOCK_TYPES.find(item => item.type === block.type).icon;
const paletteGroups = computed(() =>
  ['text', 'answer', 'file']
    .map(group => ({
      group,
      items: BLOCK_TYPES.filter(
        item =>
          item.group === group &&
          t(`WHATSAPP_FLOWS.BLOCKS.${item.type}`)
            .toLocaleLowerCase()
            .includes(search.value.trim().toLocaleLowerCase())
      ),
    }))
    .filter(group => group.items.length)
);
const screenActions = index => [
  {
    action: 'up',
    icon: 'i-lucide-arrow-up',
    label: t('WHATSAPP_FLOWS.EDITOR.MOVE_UP'),
    disabled: index === 0,
    testId: 'flow-screen-move-up',
  },
  {
    action: 'down',
    icon: 'i-lucide-arrow-down',
    label: t('WHATSAPP_FLOWS.EDITOR.MOVE_DOWN'),
    disabled: index === props.screens.length - 1,
    testId: 'flow-screen-move-down',
  },
  {
    action: 'rename',
    icon: 'i-lucide-pencil',
    label: t('WHATSAPP_FLOWS.EDITOR.RENAME_SCREEN'),
    testId: 'flow-screen-rename',
  },
  {
    action: 'duplicate',
    icon: 'i-lucide-copy',
    label: t('WHATSAPP_FLOWS.EDITOR.DUPLICATE_SCREEN'),
    disabled: props.screens.length >= LIMITS.screens,
    testId: 'flow-screen-duplicate',
  },
  {
    action: 'delete',
    icon: 'i-lucide-trash-2',
    label: t('WHATSAPP_FLOWS.EDITOR.REMOVE_SCREEN'),
    disabled: props.screens.length === 1,
    testId: 'flow-screen-remove',
  },
];
const fieldActions = index => [
  {
    action: 'duplicate',
    icon: 'i-lucide-copy',
    label: t('WHATSAPP_FLOWS.EDITOR.DUPLICATE_BLOCK'),
    testId: 'flow-field-duplicate',
  },
  {
    action: 'move',
    icon: 'i-lucide-arrow-right',
    label: t('WHATSAPP_FLOWS.EDITOR.MOVE_TO_SCREEN'),
    disabled: props.screens.length === 1,
    testId: 'flow-field-move',
  },
  {
    action: 'up',
    icon: 'i-lucide-arrow-up',
    label: t('WHATSAPP_FLOWS.EDITOR.MOVE_UP'),
    disabled: index === 0,
    testId: 'flow-field-move-up',
  },
  {
    action: 'down',
    icon: 'i-lucide-arrow-down',
    label: t('WHATSAPP_FLOWS.EDITOR.MOVE_DOWN'),
    disabled: index === blocks.value.length - 1,
    testId: 'flow-field-move-down',
  },
  {
    action: 'delete',
    icon: 'i-lucide-trash-2',
    label: t('WHATSAPP_FLOWS.EDITOR.REMOVE_BLOCK'),
    testId: 'flow-field-remove',
  },
];
const moveItem = (kind, index, step) => {
  const ordered = [...(kind === 'screen' ? props.screens : blocks.value)];
  const target = index + step;
  if (target < 0 || target >= ordered.length) return;
  const [moved] = ordered.splice(index, 1);
  ordered.splice(target, 0, moved);
  emit(kind === 'screen' ? 'reorderScreens' : 'reorderBlocks', ordered);
  announcement.value = t('WHATSAPP_FLOWS.EDITOR.ITEM_MOVED', {
    n: target + 1,
    total: ordered.length,
  });
  nextTick(() => {
    const list = kind === 'screen' ? screenList.value : fieldList.value;
    list?.$el
      ?.querySelectorAll(`[data-testid="flow-${kind}-select"]`)
      [target]?.focus();
  });
};
const onKeydown = (event, kind, index) => {
  if (
    !(event.altKey || event.ctrlKey) ||
    !['ArrowUp', 'ArrowDown'].includes(event.key)
  )
    return;
  event.preventDefault();
  moveItem(kind, index, event.key === 'ArrowUp' ? -1 : 1);
};
const onScreenAction = (item, index) => {
  if (item.action === 'rename') emit('renameScreen', index);
  else if (item.action === 'duplicate') emit('duplicateScreen', index);
  else if (item.action === 'delete') emit('removeScreen', index);
  else moveItem('screen', index, item.action === 'up' ? -1 : 1);
};
const onFieldAction = (item, index) => {
  if (item.action === 'duplicate') {
    emit('duplicateBlock', index);
    return;
  }
  if (item.action === 'move') {
    pendingMove.value = blocks.value[index];
    moveDialog.value.open();
    return;
  }
  if (item.action !== 'delete') {
    moveItem('field', index, item.action === 'up' ? -1 : 1);
    return;
  }
  pendingRemoval.value = blocks.value[index];
  pendingRemovalIndex.value = index;
  removeDialog.value.open();
};
const confirmRemoval = () => {
  const index = blocks.value.indexOf(pendingRemoval.value);
  if (index >= 0) emit('removeBlock', index);
  removeDialog.value.close();
};
const restoreFieldFocus = () => {
  const index = Math.min(pendingRemovalIndex.value, blocks.value.length - 1);
  nextTick(() => {
    if (index >= 0)
      fieldList.value?.$el
        ?.querySelectorAll('[data-testid="flow-field-select"]')
        [index]?.focus();
    else addFieldButton.value?.$el?.focus();
  });
  pendingRemoval.value = null;
  pendingRemovalIndex.value = null;
};
const focusScreen = index =>
  nextTick(() => {
    screenList.value?.$el
      ?.querySelectorAll('[data-testid="flow-screen-select"]')
      [index]?.focus();
  });
defineExpose({ focusScreen });
const addBlock = item => {
  catalog.value.close();
  emit('addBlock', item);
};
const moveToScreen = target => {
  const index = blocks.value.indexOf(pendingMove.value);
  moveDialog.value.close();
  if (index >= 0) emit('moveBlock', { index, target });
};
</script>

<template>
  <section
    class="flex min-w-0 flex-col gap-5 [&_button]:!outline-none [&_button]:!bg-transparent"
    data-testid="flow-structure"
  >
    <p id="flow-structure-hint" class="sr-only">
      {{ $t('WHATSAPP_FLOWS.EDITOR.STRUCTURE_HINT') }}
    </p>
    <span class="sr-only" role="status" aria-live="polite">{{
      announcement
    }}</span>
    <div class="grid min-w-0 gap-2">
      <div class="flex items-center justify-between gap-2">
        <h2
          class="m-0 flex items-baseline gap-1 text-heading-3 text-n-slate-12"
        >
          {{ $t('WHATSAPP_FLOWS.EDITOR.SCREENS') }}
        </h2>
        <span
          v-tooltip.top="{
            content: screenLimitReached ? addScreenHint : '',
            triggers: ['hover', 'focus'],
          }"
          class="inline-flex"
          :tabindex="screenLimitReached ? 0 : undefined"
          :aria-label="screenLimitReached ? addScreenHint : undefined"
          data-testid="flow-screen-add-tooltip"
        >
          <Button
            v-tooltip.top="{
              content: screenLimitReached ? '' : addScreenHint,
              triggers: ['hover', 'focus'],
            }"
            type="button"
            intent="tertiary"
            xs
            class="!size-7 !p-0 [&_span]:!size-4"
            icon="i-lucide-plus"
            :aria-label="$t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN')"
            :title="addScreenHint"
            data-testid="flow-screen-add"
            :disabled="screenLimitReached"
            @click="openScreenDialog"
          />
        </span>
      </div>
      <Draggable
        ref="screenList"
        :model-value="screens"
        :item-key="screenKey"
        :group="SCREEN_DRAG_GROUP"
        handle=".flow-screen-handle"
        v-bind="DRAG_OPTIONS"
        class="grid grid-cols-1 min-w-0 gap-1"
        role="list"
        :aria-label="$t('WHATSAPP_FLOWS.EDITOR.SCREENS')"
        aria-describedby="flow-structure-hint"
        data-testid="flow-screen-draggable"
        @update:model-value="emit('reorderScreens', $event)"
      >
        <template #item="{ element: screen, index }">
          <div
            class="min-w-0"
            role="listitem"
            @keydown="onKeydown($event, 'screen', index)"
          >
            <div
              class="group/screen flex min-w-0 items-center gap-0 rounded-md px-1"
              :class="
                index === screenIndex
                  ? 'bg-n-alpha-2 font-medium'
                  : 'hover:bg-n-alpha-2'
              "
            >
              <Button
                type="button"
                intent="tertiary"
                sm
                :icon="
                  index === screenIndex && expanded
                    ? 'i-lucide-chevron-down'
                    : 'i-lucide-chevron-right'
                "
                :aria-expanded="index === screenIndex && expanded"
                :aria-label="
                  $t('WHATSAPP_FLOWS.EDITOR.TOGGLE_SCREEN', {
                    name: screenLabel(screen, index),
                  })
                "
                class="!size-6 !p-0 [&_span]:!size-4"
                data-testid="flow-screen-expand"
                @click="toggleScreen(index)"
              />
              <button
                type="button"
                class="!flex min-w-0 min-h-8 !border-0 !bg-transparent !outline-none !px-0 focus-visible:ring-2 focus-visible:ring-n-blue-11 flex-1 items-center gap-1 py-1 text-start text-sm text-n-slate-12"
                :aria-pressed="index === screenIndex"
                aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
                data-testid="flow-screen-select"
                :title="screenLabel(screen, index)"
                @click="selectScreen(index)"
              >
                <span
                  class="w-6 shrink-0 text-end tabular-nums"
                  data-testid="flow-screen-number"
                  >{{ index + 1 }}.</span
                >
                <span
                  class="min-w-0 flex-1 whitespace-normal break-words"
                  data-testid="flow-screen-title-label"
                  >{{
                    screen.title || $t('WHATSAPP_FLOWS.EDITOR.SCREEN_UNTITLED')
                  }}</span
                >
              </button>
              <div
                class="flex w-[3.75rem] shrink-0 items-center gap-1 ms-1 [@media(hover:hover)_and_(pointer:fine)]:w-0 [@media(hover:hover)_and_(pointer:fine)]:ms-0 [@media(hover:hover)_and_(pointer:fine)]:overflow-hidden group-hover/screen:!w-[3.75rem] group-hover/screen:!ms-1 group-hover/screen:!overflow-visible group-focus-within/screen:!w-[3.75rem] group-focus-within/screen:!ms-1 group-focus-within/screen:!overflow-visible has-[[data-flow-menu-open]]:!w-[3.75rem] has-[[data-flow-menu-open]]:!ms-1 has-[[data-flow-menu-open]]:!overflow-visible"
                data-testid="flow-screen-controls"
              >
                <Button
                  type="button"
                  intent="tertiary"
                  sm
                  icon="i-lucide-grip-vertical"
                  class="flow-screen-handle !size-7 !p-0 cursor-grab touch-none [&_span]:!size-4"
                  :aria-label="$t('WHATSAPP_FLOWS.EDITOR.DRAG_SCREEN')"
                  data-testid="flow-screen-handle"
                />
                <MenuPopover
                  :menu-items="screenActions(index)"
                  :restore-focus-on-select="false"
                  :label="
                    $t('WHATSAPP_FLOWS.EDITOR.ACTIONS_FOR', {
                      name: screenLabel(screen, index),
                    })
                  "
                  @action="onScreenAction($event, index)"
                >
                  <template #trigger="{ toggle, open }">
                    <Button
                      type="button"
                      intent="tertiary"
                      sm
                      icon="i-lucide-ellipsis-vertical"
                      :aria-label="
                        $t('WHATSAPP_FLOWS.EDITOR.ACTIONS_FOR', {
                          name: screenLabel(screen, index),
                        })
                      "
                      class="!size-7 !p-0 [&_span]:!size-4"
                      :aria-expanded="open"
                      aria-haspopup="dialog"
                      :data-flow-menu-open="open ? '' : undefined"
                      data-testid="flow-screen-actions"
                      @click="toggle"
                    />
                  </template>
                </MenuPopover>
              </div>
            </div>
            <div
              v-if="index === screenIndex"
              v-show="expanded"
              class="ms-3 py-1"
              data-testid="flow-screen-children"
            >
              <Draggable
                :key="screenIndex"
                ref="fieldList"
                :model-value="blocks"
                :item-key="blockKey"
                :group="FIELD_DRAG_GROUP"
                handle=".flow-field-handle"
                v-bind="DRAG_OPTIONS"
                class="grid grid-cols-1 min-w-0 gap-1"
                role="list"
                :aria-label="$t('WHATSAPP_FLOWS.EDITOR.SCREEN_FIELDS')"
                aria-describedby="flow-structure-hint"
                data-testid="flow-field-draggable"
                @update:model-value="emit('reorderBlocks', $event)"
              >
                <template #item="{ element: block, index: blockIndex }">
                  <div
                    class="group/field flex min-w-0 items-center gap-0 rounded-md px-1"
                    :class="
                      selected === blockIndex
                        ? 'bg-n-alpha-2 font-medium'
                        : 'hover:bg-n-alpha-2'
                    "
                    role="listitem"
                    @keydown.stop="onKeydown($event, 'field', blockIndex)"
                  >
                    <button
                      type="button"
                      class="!flex min-w-0 min-h-8 !border-0 !bg-transparent !outline-none !px-0 focus-visible:ring-2 focus-visible:ring-n-blue-11 flex-1 items-center gap-1 py-1 text-start text-sm text-n-slate-12"
                      :aria-pressed="selected === blockIndex"
                      aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
                      data-testid="flow-field-select"
                      :title="fieldLabel(block)"
                      @click="emit('selectBlock', blockIndex)"
                    >
                      <span
                        class="flex size-6 shrink-0 items-center justify-center"
                        aria-hidden="true"
                      >
                        <span
                          :class="fieldIcon(block)"
                          class="size-4 text-n-slate-11"
                        />
                      </span>
                      <span
                        class="min-w-0 flex-1 truncate"
                        data-testid="flow-field-title-label"
                        >{{ fieldLabel(block) }}</span
                      >
                      <span
                        v-if="block.visible_when"
                        class="i-lucide-eye size-3.5 shrink-0 text-n-slate-11"
                        role="img"
                        :aria-label="$t('WHATSAPP_FLOWS.EDITOR.HAS_CONDITION')"
                        :title="$t('WHATSAPP_FLOWS.EDITOR.HAS_CONDITION')"
                      />
                    </button>
                    <div
                      class="flex w-[3.75rem] shrink-0 items-center gap-1 ms-1 [@media(hover:hover)_and_(pointer:fine)]:w-0 [@media(hover:hover)_and_(pointer:fine)]:ms-0 [@media(hover:hover)_and_(pointer:fine)]:overflow-hidden group-hover/field:!w-[3.75rem] group-hover/field:!ms-1 group-hover/field:!overflow-visible group-focus-within/field:!w-[3.75rem] group-focus-within/field:!ms-1 group-focus-within/field:!overflow-visible has-[[data-flow-menu-open]]:!w-[3.75rem] has-[[data-flow-menu-open]]:!ms-1 has-[[data-flow-menu-open]]:!overflow-visible"
                      data-testid="flow-field-controls"
                    >
                      <Button
                        type="button"
                        intent="tertiary"
                        sm
                        icon="i-lucide-grip-vertical"
                        class="flow-field-handle !size-7 !p-0 cursor-grab touch-none [&_span]:!size-4"
                        :aria-label="$t('WHATSAPP_FLOWS.EDITOR.DRAG_BLOCK')"
                        data-testid="flow-field-handle"
                      />
                      <MenuPopover
                        :menu-items="fieldActions(blockIndex)"
                        :restore-focus-on-select="false"
                        :label="
                          $t('WHATSAPP_FLOWS.EDITOR.ACTIONS_FOR', {
                            name: fieldLabel(block),
                          })
                        "
                        @action="onFieldAction($event, blockIndex)"
                      >
                        <template #trigger="{ toggle, open }">
                          <Button
                            type="button"
                            intent="tertiary"
                            sm
                            icon="i-lucide-ellipsis-vertical"
                            :aria-label="
                              $t('WHATSAPP_FLOWS.EDITOR.ACTIONS_FOR', {
                                name: fieldLabel(block),
                              })
                            "
                            class="!size-7 !p-0 [&_span]:!size-4"
                            :aria-expanded="open"
                            aria-haspopup="dialog"
                            :data-flow-menu-open="open ? '' : undefined"
                            data-testid="flow-field-actions"
                            @click="toggle"
                          />
                        </template>
                      </MenuPopover>
                    </div>
                  </div>
                </template>
              </Draggable>
              <p v-if="!blocks.length" class="m-0 text-sm text-n-slate-11">
                {{ $t('WHATSAPP_FLOWS.EDITOR.NO_FIELDS') }}
              </p>
              <Button
                ref="addFieldButton"
                type="button"
                intent="tertiary"
                sm
                icon="i-lucide-plus"
                :label="$t('WHATSAPP_FLOWS.EDITOR.ADD_BLOCK')"
                class="mt-2 w-full !h-8 !outline-none !border border-dashed !border-n-weak !rounded-lg"
                data-testid="flow-field-add"
                @click="openCatalog"
              />
            </div>
          </div>
        </template>
      </Draggable>
    </div>

    <Dialog
      ref="catalog"
      width="xl"
      body-scroll
      :title="$t('WHATSAPP_FLOWS.EDITOR.ADD_BLOCK')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.CATALOG_HINT')"
      data-testid="flow-field-catalog"
    >
      <div class="grid gap-4">
        <Input
          v-model="search"
          autofocus
          size="sm"
          :placeholder="$t('WHATSAPP_FLOWS.EDITOR.SEARCH_BLOCKS')"
          :aria-label="$t('WHATSAPP_FLOWS.EDITOR.SEARCH_BLOCKS')"
          data-testid="flow-catalog-search"
        />
        <p v-if="!paletteGroups.length" class="m-0 text-sm text-n-slate-11">
          {{ $t('WHATSAPP_FLOWS.EDITOR.NO_BLOCKS_FOUND') }}
        </p>
        <div class="grid gap-4" data-testid="flow-palette">
          <section
            v-for="group in paletteGroups"
            :key="group.group"
            class="grid grid-cols-1 sm:grid-cols-2 gap-1"
          >
            <h3 class="m-0 mb-1 text-heading-3 text-n-slate-12 sm:col-span-2">
              {{ $t(`WHATSAPP_FLOWS.EDITOR.GROUPS.${group.group}`) }}
            </h3>
            <Button
              v-for="item in group.items"
              :key="item.type"
              type="button"
              intent="secondary"
              sm
              :icon="item.icon"
              :label="$t(`WHATSAPP_FLOWS.BLOCKS.${item.type}`)"
              justify="start"
              :data-testid="`flow-add-${item.type}`"
              @click="addBlock(item)"
            />
          </section>
        </div>
      </div>
      <template #footer>
        <div class="flex justify-end">
          <Button
            type="button"
            intent="secondary"
            :label="$t('WHATSAPP_FLOWS.META.CLOSE')"
            data-testid="flow-catalog-close"
            @click="catalog.close()"
          />
        </div>
      </template>
    </Dialog>
    <Dialog
      ref="screenDialog"
      width="sm"
      :title="$t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN_DESCRIPTION')"
      :confirm-button-label="$t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN')"
      :disable-confirm-button="!canAddScreen"
      data-testid="flow-screen-add-dialog"
      @confirm="confirmAddScreen"
    >
      <Input
        v-model="screenTitle"
        autofocus
        :label="$t('WHATSAPP_FLOWS.EDITOR.SCREEN_TITLE')"
        :maxlength="LIMITS.screenTitle"
        data-testid="flow-new-screen-title"
      />
      <template #footer>
        <div class="flex justify-end gap-2">
          <Button
            type="button"
            intent="secondary"
            :label="$t('DIALOG.BUTTONS.CANCEL')"
            @click="screenDialog.close()"
          />
          <Button
            type="button"
            intent="primary"
            :label="$t('WHATSAPP_FLOWS.EDITOR.ADD_SCREEN')"
            :disabled="!canAddScreen"
            @click="confirmAddScreen"
          />
        </div>
      </template>
    </Dialog>
    <Dialog
      ref="moveDialog"
      :title="$t('WHATSAPP_FLOWS.EDITOR.MOVE_TO_SCREEN')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.MOVE_CONDITION_HINT')"
      body-scroll
      data-testid="flow-move-dialog"
    >
      <div class="grid gap-2">
        <Button
          v-for="(target, index) in screens"
          :key="index"
          intent="secondary"
          :label="screenLabel(target, index)"
          :disabled="index === screenIndex"
          :data-testid="`flow-move-to-${index}`"
          @click="moveToScreen(index)"
        />
      </div>
    </Dialog>
    <Dialog
      ref="removeDialog"
      type="alert"
      :title="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_BLOCK_TITLE')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_BLOCK_DESCRIPTION')"
      :confirm-button-label="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_BLOCK')"
      data-testid="flow-block-remove-dialog"
      @confirm="confirmRemoval"
      @close="restoreFieldFocus"
    />
  </section>
</template>
