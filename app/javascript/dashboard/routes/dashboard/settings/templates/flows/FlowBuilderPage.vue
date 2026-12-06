<script setup>
// Full-page editor: screens and catalog on the left, one screen on the canvas, contextual properties on the right.
// Narrow viewports use the same editors in drawers. The mistakes Meta
// would refuse are shown while typing and the draft is saved on demand. A new flow is built in this same page: its
// name is editable in the header; categories share the header. The creation dialog chooses the starting content.
import {
  computed,
  nextTick,
  onBeforeUnmount,
  reactive,
  ref,
  toRaw,
  watch,
} from 'vue';
import { useEventListener, useMediaQuery } from '@vueuse/core';
import { useI18n } from 'vue-i18n';
import { useStore } from 'vuex';

import { useAlert } from 'dashboard/composables';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import WhatsappFlowsAPI from 'dashboard/api/whatsappFlows';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import InfoChip from 'dashboard/components-next/ListCard/InfoChip.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import InlineInput from 'dashboard/components-next/inline-input/InlineInput.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import FlowBlockEditor from './FlowBlockEditor.vue';
import FlowStructurePanel from './FlowStructurePanel.vue';
import FlowEditorPanel from './FlowEditorPanel.vue';
import FlowPhoneCanvas from './FlowPhoneCanvas.vue';
import FlowPhoneSimulator from './FlowPhoneSimulator.vue';
import FlowPublicationBadges from './FlowPublicationBadges.vue';
import FlowPublishDialog from './FlowPublishDialog.vue';
import FlowTestDialog from './FlowTestDialog.vue';
import { useFlowPublications } from './useFlowPublications';
import {
  CATEGORIES,
  LIMITS,
  groupErrors,
  duplicateBlocks,
  newBlock,
  newScreen,
} from './flowDefinition';

const props = defineProps({
  // { id (null while it is new), name, categories, definition }; a new one comes with an empty screen
  flow: { type: Object, required: true },
  // The API the page talks to; only tests and the story give another one.
  api: { type: Object, default: () => WhatsappFlowsAPI },
});

const emit = defineEmits(['back', 'saved']);

const { t, te } = useI18n();
const store = useStore();
store.dispatch('attributes/get');

const VALIDATE_DELAY = 500;
// The official starting templates store these button labels in their definition.
const TEMPLATE_BUTTON_LABELS = ['Continuar', 'Enviar'];
const name = ref(props.flow.name || '');
const isEditingName = ref(false);
const nameInput = ref(null);
const nameEditButton = ref(null);
let originalName = '';
const startEditingName = () => {
  originalName = name.value;
  isEditingName.value = true;
  nextTick(() => nameInput.value?.focus());
};
const finishEditingName = (restoreFocus = false) => {
  name.value = name.value.trim();
  isEditingName.value = false;
  if (restoreFocus) nextTick(() => nameEditButton.value?.$el?.focus());
};
const cancelEditingName = () => {
  name.value = originalName;
  isEditingName.value = false;
  nextTick(() => nameEditButton.value?.$el?.focus());
};
const categories = ref([...(props.flow.categories || [])]);
const definition = reactive(JSON.parse(JSON.stringify(props.flow.definition)));
const flowId = ref(props.flow.id || null);
const savedUnpublishedChanges = ref(props.flow.unpublished_changes || false);
const isSaving = ref(false);
const triedToSave = ref(false);
const errors = ref([]);
const flowJson = ref(null);
const validationState = ref('checking');
let validationVersion = 0;
const jsonDialog = ref(null);
const jsonCopied = ref(false);
const currentScreen = ref(0);
const selected = ref(null);
const previewDialog = ref(null);
const previewSimulator = ref(null);
let timer = null;
const { run: runValidation, abort: abortValidation } = useAbortableRequest();
const touched = ref(new Set());
const touch = path => touched.value.add(path);
let copiedTimer = null;

// What Meta says about the saved flow, per WhatsApp Cloud WABA (nothing shows for an account without one).
const {
  rows: metaRows,
  unpublishedChanges: metaUnpublishedChanges,
  wabas: metaWabas,
  hasCloud,
  isPublishing,
  load: loadMeta,
  publish: publishToMeta,
  retry: retryMeta,
  stop: stopMeta,
} = useFlowPublications(props.api, () => flowId.value);
const unpublishedChanges = computed(
  () => metaUnpublishedChanges.value ?? savedUnpublishedChanges.value
);
const statusLabel = computed(() => {
  if (isPublishing.value) return t('WHATSAPP_FLOWS.META.STATE.sending');
  const problem = metaRows.value.find(row =>
    ['error', 'blocked', 'throttled'].includes(row.state)
  );
  if (problem) return t(`WHATSAPP_FLOWS.META.STATE.${problem.state}`);
  if (unpublishedChanges.value)
    return t('WHATSAPP_FLOWS.META.UNPUBLISHED_CHANGES_BADGE');
  if (
    metaRows.value.length &&
    metaRows.value.every(row => row.state === 'published')
  )
    return t('WHATSAPP_FLOWS.META.STATE.published');
  return t('WHATSAPP_FLOWS.EDITOR.STATE_DRAFT');
});
const publishDialog = ref(null);
const testDialog = ref(null);
const leaveDialog = ref(null);
const removeScreenDialog = ref(null);
const pendingScreen = ref(null);
const screenTitleInput = ref(null);
const structurePanel = ref(null);
const structureDrawer = ref(null);
const propertiesDrawer = ref(null);
const isDesktop = useMediaQuery('(min-width: 1200px)');
watch(isDesktop, () => {
  structureDrawer.value?.close();
  propertiesDrawer.value?.close();
});
let resolveLeave = null;

// What was last saved (or loaded); anything different is a change Meta would not see yet.
const snapshot = () =>
  JSON.stringify([name.value.trim(), categories.value, definition]);
const savedSnapshot = ref(snapshot());
const dirty = computed(() => snapshot() !== savedSnapshot.value);
const requestLeave = () => {
  if (!dirty.value && flowId.value) return Promise.resolve(true);
  if (resolveLeave) return Promise.resolve(false);
  leaveDialog.value?.open();
  return new Promise(resolve => {
    resolveLeave = resolve;
  });
};
const finishLeave = leave => {
  resolveLeave?.(leave);
  resolveLeave = null;
  leaveDialog.value?.close();
};
const goBack = () => emit('back');
useEventListener(window, 'beforeunload', event => {
  if (!dirty.value && flowId.value) return;
  event.preventDefault();
  event.returnValue = '';
});

const visibleErrors = computed(() =>
  triedToSave.value
    ? errors.value
    : errors.value.filter(error =>
        [...touched.value].some(
          path => error.path === path || error.path?.startsWith(`${path}.`)
        )
      )
);
const grouped = computed(() => groupErrors(visibleErrors.value));
// Publishing and testing send what is saved, so the flow has to be saved and free of mistakes first.
const metaBlocked = computed(
  () => !flowId.value || dirty.value || validationState.value !== 'valid'
);
const metaHint = computed(() => {
  if (!flowId.value || dirty.value) return t('WHATSAPP_FLOWS.META.SAVE_FIRST');
  if (validationState.value === 'checking')
    return t('WHATSAPP_FLOWS.EDITOR.CHECKING');
  if (validationState.value === 'failed')
    return t('WHATSAPP_FLOWS.EDITOR.VALIDATION_FAILED');
  if (errors.value.length) return t('WHATSAPP_FLOWS.META.FIX_FIRST');
  return '';
});
const actionItems = computed(() => [
  ...(hasCloud.value
    ? [
        {
          action: 'test',
          label: t('WHATSAPP_FLOWS.EDITOR.ACTION_SEND'),
          icon: 'i-lucide-send',
          disabled: metaBlocked.value,
          title: metaHint.value,
          testId: 'flow-test-open',
        },
      ]
    : []),
  {
    action: 'json',
    label: t('WHATSAPP_FLOWS.EDITOR.SHOW_JSON'),
    icon: 'i-lucide-code',
    disabled: !flowJson.value || validationState.value !== 'valid',
    testId: 'flow-json-toggle',
  },
]);
const screen = computed(() => definition.screens[currentScreen.value]);
const block = computed(() =>
  selected.value === null ? null : screen.value?.blocks[selected.value]
);
const screenErrors = computed(() => grouped.value.screen[currentScreen.value]);

const check = async () => {
  const version = validationVersion;
  validationState.value = 'checking';
  try {
    await runValidation(async signal => {
      const { data } = await props.api.validate(
        JSON.parse(JSON.stringify(definition)),
        { signal }
      );
      if (signal.aborted || version !== validationVersion) return;
      errors.value = data.errors || [];
      flowJson.value = data.flow_json;
      validationState.value = errors.value.length ? 'invalid' : 'valid';
    });
  } catch {
    if (version !== validationVersion) return;
    flowJson.value = null;
    validationState.value = 'failed';
  }
};

watch(
  definition,
  () => {
    validationVersion += 1;
    abortValidation();
    flowJson.value = null;
    validationState.value = 'checking';
    clearTimeout(timer);
    timer = setTimeout(check, VALIDATE_DELAY);
  },
  { deep: true, flush: 'sync' }
);
check();
if (flowId.value) loadMeta();

onBeforeUnmount(() => {
  stopMeta();
  clearTimeout(timer);
  clearTimeout(copiedTimer);
  resolveLeave?.(false);
});

const categoryOptions = computed(() =>
  CATEGORIES.map(item => ({
    value: item,
    label: t(`WHATSAPP_FLOWS.CATEGORIES.${item}`),
  }))
);

const missing = computed(() => ({
  name: !name.value.trim(),
}));
const showMissing = key => triedToSave.value && missing.value[key];

const goToScreen = index => {
  currentScreen.value = index;
  selected.value = null;
  structureDrawer.value?.close();
  nextTick(() => propertiesDrawer.value?.open());
};
const normalizeScreenButtons = () => {
  const next = t('WHATSAPP_FLOWS.EDITOR.BUTTON_NEXT');
  const last = t('WHATSAPP_FLOWS.EDITOR.BUTTON_LAST');
  const defaults = new Set([next, last, ...TEMPLATE_BUTTON_LABELS]);
  definition.screens.forEach((item, index) => {
    if (defaults.has(item.button)) {
      item.button = index === definition.screens.length - 1 ? last : next;
    }
  });
};
const addScreen = title => {
  if (definition.screens.length >= LIMITS.screens) return;
  definition.screens.push(
    newScreen(
      definition.screens.length + 1,
      t('WHATSAPP_FLOWS.EDITOR.BUTTON_LAST')
    )
  );
  if (title) definition.screens.at(-1).title = title;
  normalizeScreenButtons();
  goToScreen(definition.screens.length - 1);
};
const duplicateScreen = index => {
  if (definition.screens.length >= LIMITS.screens) return;
  const source = definition.screens[index];
  definition.screens.splice(index + 1, 0, {
    ...source,
    blocks: duplicateBlocks(source.blocks, definition),
  });
  normalizeScreenButtons();
  goToScreen(index + 1);
};
const removeScreen = index => {
  pendingScreen.value = definition.screens[index];
  removeScreenDialog.value?.open();
};
const confirmRemoveScreen = () => {
  const index = definition.screens.indexOf(pendingScreen.value);
  if (index < 0 || definition.screens.length === 1) return;
  const active = toRaw(screen.value);
  definition.screens.splice(index, 1);
  normalizeScreenButtons();
  const activeIndex = definition.screens.findIndex(
    item => toRaw(item) === active
  );
  if (activeIndex < 0)
    goToScreen(Math.min(index, definition.screens.length - 1));
  else currentScreen.value = activeIndex;
  removeScreenDialog.value?.close();
};
const restoreScreenFocus = () => {
  const index = definition.screens.indexOf(pendingScreen.value);
  structurePanel.value?.focusScreen(index >= 0 ? index : currentScreen.value);
  pendingScreen.value = null;
};
const renameScreen = index => {
  goToScreen(index);
  propertiesDrawer.value?.open();
  nextTick(() => {
    const input = screenTitleInput.value?.$el?.querySelector('input');
    input?.focus();
    input?.select();
  });
};
const reorderScreens = ordered => {
  const selectedScreen = toRaw(screen.value);
  definition.screens.splice(0, definition.screens.length, ...ordered);
  normalizeScreenButtons();
  currentScreen.value = definition.screens.findIndex(
    item => toRaw(item) === selectedScreen
  );
};

const blockKeys = new WeakMap();
let blockKeyCount = 0;
const blockKey = item => {
  const raw = toRaw(item);
  if (!blockKeys.has(raw)) {
    blockKeyCount += 1;
    blockKeys.set(raw, blockKeyCount);
  }
  return blockKeys.get(raw);
};
const addBlock = item => {
  const created = newBlock(item.type, definition);
  if (item.input) created.input = item.input;
  screen.value.blocks.push(created);
  touch(`screens.${currentScreen.value}.blocks`);
  selected.value = screen.value.blocks.length - 1;
  structureDrawer.value?.close();
  nextTick(() => propertiesDrawer.value?.open());
};
const selectBlock = index => {
  selected.value = index;
  structureDrawer.value?.close();
  nextTick(() => propertiesDrawer.value?.open());
};
const duplicateBlock = index => {
  const [copy] = duplicateBlocks([screen.value.blocks[index]], definition);
  screen.value.blocks.splice(index + 1, 0, copy);
  touch(`screens.${currentScreen.value}.blocks`);
  selectBlock(index + 1);
};
const moveBlock = ({ index, target }) => {
  touch(`screens.${currentScreen.value}.blocks`);
  touch(`screens.${target}.blocks`);
  const [moved] = screen.value.blocks.splice(index, 1);
  definition.screens[target].blocks.push(moved);
  currentScreen.value = target;
  selected.value = definition.screens[target].blocks.length - 1;
};
const updateBlock = value => {
  const previous = screen.value.blocks[selected.value];
  Object.keys(value).forEach(key => {
    if (JSON.stringify(value[key]) !== JSON.stringify(previous[key]))
      touch(`screens.${currentScreen.value}.blocks.${selected.value}.${key}`);
  });
  if (previous.key && value.key && previous.key !== value.key) {
    definition.screens.forEach(item =>
      item.blocks.forEach(candidate => {
        if (candidate.visible_when?.key === previous.key)
          candidate.visible_when.key = value.key;
      })
    );
  }
  blockKeys.set(toRaw(value), blockKey(previous));
  screen.value.blocks.splice(selected.value, 1, value);
};
const removeBlock = index => {
  const active = block.value && toRaw(block.value);
  touch(`screens.${currentScreen.value}.blocks`);
  screen.value.blocks.splice(index, 1);
  const activeIndex = active
    ? screen.value.blocks.findIndex(item => toRaw(item) === active)
    : -1;
  selected.value = activeIndex < 0 ? null : activeIndex;
};
const reorderBlocks = ordered => {
  const active = block.value && toRaw(block.value);
  screen.value.blocks.splice(0, screen.value.blocks.length, ...ordered);
  const index = active
    ? screen.value.blocks.findIndex(item => toRaw(item) === active)
    : -1;
  selected.value = index < 0 ? null : index;
  touch(`screens.${currentScreen.value}.blocks`);
};

const flowJsonText = computed(() =>
  flowJson.value ? JSON.stringify(flowJson.value, null, 2) : ''
);

const copyJson = async () => {
  try {
    await navigator.clipboard.writeText(flowJsonText.value);
  } catch {
    useAlert(t('WHATSAPP_FLOWS.EDITOR.JSON_COPY_ERROR'));
    return;
  }
  jsonCopied.value = true;
  clearTimeout(copiedTimer);
  copiedTimer = setTimeout(() => {
    jsonCopied.value = false;
  }, 2000);
};

const openJson = () => {
  jsonCopied.value = false;
  jsonDialog.value?.open();
};

const errorText = error => {
  const key = `WHATSAPP_FLOWS.ERRORS.${error.code}`;
  return te(key) ? t(key, error.details || {}) : error.code;
};

const save = async () => {
  triedToSave.value = true;
  if (!categories.value.length) categories.value = ['OTHER'];
  if (Object.values(missing.value).some(Boolean)) return;
  isSaving.value = true;
  const payload = {
    name: name.value.trim(),
    categories: [...categories.value],
    definition: JSON.parse(JSON.stringify(definition)),
  };
  const submittedSnapshot = JSON.stringify([
    payload.name,
    payload.categories,
    payload.definition,
  ]);
  try {
    const { data } = flowId.value
      ? await props.api.update(flowId.value, payload)
      : await props.api.create(payload);
    flowId.value = data.id;
    savedUnpublishedChanges.value = data.unpublished_changes;
    metaUnpublishedChanges.value = data.unpublished_changes;
    savedSnapshot.value = submittedSnapshot;
    useAlert(t('WHATSAPP_FLOWS.EDITOR.SAVED'));
    emit('saved', data);
    loadMeta();
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('WHATSAPP_FLOWS.EDITOR.SAVE_ERROR')
    );
  } finally {
    isSaving.value = false;
  }
};

const openPublish = async () => {
  if (metaBlocked.value) return;
  triedToSave.value = true;
  await loadMeta();
  publishDialog.value?.open();
};

const startPublish = async () => {
  if (metaBlocked.value) return;
  try {
    await publishToMeta();
  } catch (error) {
    stopMeta();
    publishDialog.value?.close();
    useAlert(
      error?.response?.data?.error === 'no_cloud_channels'
        ? t('WHATSAPP_FLOWS.META.NO_CLOUD')
        : t('WHATSAPP_FLOWS.META.PUBLISH_ERROR')
    );
  }
};

const retryPublish = async wabaId => {
  if (metaBlocked.value) return;
  try {
    await retryMeta(wabaId);
  } catch {
    stopMeta();
    useAlert(t('WHATSAPP_FLOWS.META.PUBLISH_ERROR'));
  }
};

const openTest = async () => {
  if (metaBlocked.value) return;
  await loadMeta();
  testDialog.value?.open();
};
const onMenuAction = item => {
  if (item.action === 'test') openTest();
  else openJson();
};

const sendTest = ({ channelId, phoneNumber }) => {
  if (metaBlocked.value) return Promise.reject(new Error(metaHint.value));
  return props.api.test(flowId.value, { channelId, phoneNumber });
};

defineExpose({ save, requestLeave });
</script>

<template>
  <div
    class="flex min-h-0 flex-col gap-3 min-[1200px]:h-full"
    data-testid="flow-builder"
  >
    <header
      class="flex shrink-0 flex-wrap min-[1200px]:flex-nowrap items-center justify-between gap-3 pb-2 border-b border-n-weak"
    >
      <div class="flex flex-1 items-center min-w-0 gap-2">
        <Button
          type="button"
          intent="tertiary"
          sm
          icon="i-lucide-arrow-left"
          :aria-label="$t('WHATSAPP_FLOWS.EDITOR.BACK_TO_LIST')"
          data-testid="flow-editor-back"
          @click="goBack"
        />
        <div
          class="flex min-w-0 items-center gap-1"
          :class="{ 'flex-1': isEditingName }"
          data-testid="flow-editor-name"
        >
          <InlineInput
            v-show="isEditingName"
            id="flow-name"
            ref="nameInput"
            v-model="name"
            :label="$t('WHATSAPP_FLOWS.EDITOR.NAME')"
            custom-label-class="sr-only"
            custom-input-class="!text-sm !font-normal !w-full"
            class="min-w-0 w-full"
            @enter-press="finishEditingName(true)"
            @escape-press="cancelEditingName"
            @blur="finishEditingName()"
          />
          <span
            v-if="!isEditingName"
            class="truncate text-sm text-n-slate-12"
            :title="name"
          >
            {{ name || $t('WHATSAPP_FLOWS.EDITOR.NAME_PLACEHOLDER') }}
          </span>
          <Button
            v-if="!isEditingName"
            ref="nameEditButton"
            type="button"
            intent="tertiary"
            sm
            icon="i-lucide-pencil"
            class="shrink-0"
            :aria-label="$t('WHATSAPP_FLOWS.EDITOR.EDIT_NAME')"
            data-testid="flow-name-edit"
            @click="startEditingName"
          />
          <span
            v-if="showMissing('name')"
            role="alert"
            class="text-xs text-n-ruby-11"
          >
            {{ $t('WHATSAPP_FLOWS.EDITOR.NAME_REQUIRED') }}
          </span>
        </div>
        <ComboBox
          v-if="!isEditingName"
          v-model="categories"
          multiple
          teleport
          :options="categoryOptions"
          :aria-label="$t('WHATSAPP_FLOWS.NEW.CATEGORIES')"
          :placeholder="$t('WHATSAPP_FLOWS.EDITOR.CATEGORY')"
          trigger-class="!h-8 !px-3 !py-1 text-sm"
          class="!w-36 shrink-0"
          data-testid="flow-category-select"
        />
        <InfoChip v-if="isDesktop && !isEditingName">
          {{ statusLabel }}
        </InfoChip>
        <MenuPopover
          v-if="!isEditingName"
          panel-class="w-72 max-w-[calc(100vw-2rem)]"
        >
          <template #trigger="{ toggle }">
            <Button
              type="button"
              intent="tertiary"
              sm
              icon="i-lucide-info"
              :aria-label="$t('WHATSAPP_FLOWS.META.STATUS_TITLE')"
              data-testid="flow-editor-status"
              @click="toggle"
            />
          </template>
          <template #content>
            <div class="py-2" data-testid="flow-meta-status">
              <p
                v-if="unpublishedChanges"
                class="m-0 mb-3 text-xs text-n-amber-11"
                data-testid="flow-unpublished-banner"
              >
                {{ $t('WHATSAPP_FLOWS.META.UNPUBLISHED_CHANGES_BANNER') }}
              </p>
              <FlowPublicationBadges
                v-if="hasCloud"
                :rows="metaRows"
                detailed
                :can-retry="!metaBlocked"
                :sending="isPublishing"
                @retry="retryPublish"
              />
              <p v-else class="m-0 text-xs text-n-slate-11">
                {{ $t('WHATSAPP_FLOWS.META.NO_CLOUD') }}
              </p>
            </div>
          </template>
        </MenuPopover>
        <span
          v-if="visibleErrors.length"
          class="text-xs text-n-amber-11"
          data-testid="flow-editor-state"
          >{{
            $t('WHATSAPP_FLOWS.EDITOR.ERRORS_COUNT', {
              n: visibleErrors.length,
            })
          }}</span
        >
      </div>
      <div
        class="flex w-full max-w-full shrink-0 flex-wrap items-center gap-2 min-[1200px]:w-auto"
        data-testid="flow-header-actions"
      >
        <MenuPopover
          :menu-items="actionItems"
          :label="$t('WHATSAPP_FLOWS.EDITOR.ADVANCED')"
          @action="onMenuAction"
        >
          <template #trigger="{ toggle }">
            <Button
              type="button"
              intent="secondary"
              sm
              trailing-icon
              icon="i-lucide-chevron-down"
              :label="$t('WHATSAPP_FLOWS.EDITOR.ADVANCED')"
              data-testid="flow-actions"
              @click="toggle"
            />
          </template>
        </MenuPopover>
        <Button
          type="button"
          intent="secondary"
          sm
          icon="i-lucide-play"
          :label="$t('WHATSAPP_FLOWS.EDITOR.ACTION_TRY')"
          data-testid="flow-preview-try"
          @click="previewDialog.open()"
        />
        <Button
          type="button"
          intent="primary"
          sm
          :label="$t('WHATSAPP_FLOWS.EDITOR.SAVE')"
          :is-loading="isSaving"
          :disabled="isSaving"
          data-testid="flow-editor-save"
          :title="
            $t(
              dirty || !flowId
                ? 'WHATSAPP_FLOWS.EDITOR.UNSAVED'
                : 'WHATSAPP_FLOWS.EDITOR.SAVE_STATE'
            )
          "
          @click="save"
        >
          {{ $t('WHATSAPP_FLOWS.EDITOR.SAVE') }}
          <span class="sr-only" data-testid="flow-save-state" role="status">
            {{
              $t(
                dirty || !flowId
                  ? 'WHATSAPP_FLOWS.EDITOR.UNSAVED'
                  : 'WHATSAPP_FLOWS.EDITOR.SAVE_STATE'
              )
            }}
          </span>
        </Button>
        <Button
          v-if="hasCloud"
          type="button"
          intent="secondary"
          sm
          icon="i-lucide-send"
          :label="$t('WHATSAPP_FLOWS.META.PUBLISH')"
          :disabled="metaBlocked || isPublishing"
          :title="metaHint"
          data-testid="flow-publish-open"
          @click="openPublish"
        />
      </div>
    </header>

    <div
      class="flex shrink-0 flex-wrap items-center gap-2 text-xs text-n-slate-11"
      role="status"
      data-testid="flow-validation-state"
    >
      {{ $t(`WHATSAPP_FLOWS.EDITOR.VALIDATION.${validationState}`) }}
      <Button
        v-if="validationState === 'failed'"
        intent="tertiary"
        sm
        :label="$t('WHATSAPP_FLOWS.EDITOR.RETRY_VALIDATION')"
        @click="check"
      />
    </div>

    <div
      v-if="!isDesktop"
      class="flex flex-wrap items-center gap-2"
      data-testid="flow-mobile-toolbar"
    >
      <ComboBox
        :model-value="currentScreen"
        :options="
          definition.screens.map((item, index) => ({
            value: index,
            label: `${index + 1}. ${item.title}`,
          }))
        "
        :aria-label="$t('WHATSAPP_FLOWS.EDITOR.SCREENS')"
        :allow-deselect="false"
        class="flex-1 min-w-0"
        data-testid="flow-screen-picker"
        @update:model-value="goToScreen"
      />
      <Button
        intent="secondary"
        sm
        icon="i-lucide-layers"
        :label="$t('WHATSAPP_FLOWS.EDITOR.SCREENS')"
        data-testid="flow-structure-open"
        @click="structureDrawer.open()"
      />
      <Button
        intent="secondary"
        sm
        icon="i-lucide-settings"
        :label="$t('WHATSAPP_FLOWS.EDITOR.PROPERTIES')"
        data-testid="flow-properties-open"
        @click="propertiesDrawer.open()"
      />
    </div>

    <Dialog
      ref="leaveDialog"
      type="alert"
      :title="$t('WHATSAPP_FLOWS.EDITOR.LEAVE_TITLE')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.LEAVE_DESCRIPTION')"
      :confirm-button-label="$t('WHATSAPP_FLOWS.EDITOR.LEAVE_CONFIRM')"
      :cancel-button-label="$t('WHATSAPP_FLOWS.EDITOR.KEEP_EDITING')"
      data-testid="flow-leave-dialog"
      @confirm="finishLeave(true)"
      @close="finishLeave(false)"
    />
    <Dialog
      ref="removeScreenDialog"
      type="alert"
      :title="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_SCREEN_TITLE')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_SCREEN_DESCRIPTION')"
      :confirm-button-label="$t('WHATSAPP_FLOWS.EDITOR.REMOVE_SCREEN')"
      data-testid="flow-remove-screen-dialog"
      @confirm="confirmRemoveScreen"
      @close="restoreScreenFocus"
    />
    <FlowPublishDialog
      ref="publishDialog"
      :rows="metaRows"
      :busy="isPublishing"
      @publish="startPublish"
      @retry="retryPublish"
    />
    <FlowTestDialog ref="testDialog" :wabas="metaWabas" :send="sendTest" />
    <Dialog
      ref="previewDialog"
      width="sm"
      :aria-label="$t('WHATSAPP_FLOWS.EDITOR.ACTION_TRY')"
      :show-cancel-button="false"
      :show-confirm-button="false"
      data-testid="flow-try-dialog"
    >
      <div
        class="flex flex-col gap-2 min-w-0 [dialog:has(&)]:!w-fit [dialog:has(&)]:!max-w-[calc(100vw-3rem)] [dialog:has(&)]:!bg-transparent [dialog:has(&)]:!shadow-none [dialog:has(&)>div>form]:!p-0 [dialog:has(&)>div>form]:!gap-0 [dialog:has(&)>div>form]:!bg-transparent [dialog:has(&)>div>form]:!shadow-none [dialog:has(&)>div>form]:!backdrop-blur-none [dialog:has(&)>div>form>div:last-child]:hidden"
      >
        <FlowPhoneSimulator
          ref="previewSimulator"
          :definition="definition"
          phone-only
          @complete="previewDialog.close()"
        />
        <div class="flex items-center justify-between gap-2">
          <Button
            type="button"
            intent="secondary"
            sm
            :label="$t('WHATSAPP_FLOWS.SIMULATOR.RESET_PREVIEW')"
            data-testid="flow-try-reset"
            @click="previewSimulator.reset()"
          />
          <Button
            type="button"
            intent="secondary"
            sm
            :label="$t('WHATSAPP_FLOWS.META.CLOSE')"
            data-testid="flow-try-close"
            @click="previewDialog.close()"
          />
        </div>
      </div>
    </Dialog>

    <Dialog
      ref="jsonDialog"
      width="3xl"
      body-scroll
      :title="$t('WHATSAPP_FLOWS.EDITOR.JSON_TITLE')"
      :description="$t('WHATSAPP_FLOWS.EDITOR.JSON_DESCRIPTION')"
      data-testid="flow-json-dialog"
    >
      <pre
        class="p-3 m-0 overflow-auto font-mono text-xs border rounded-lg max-h-[60vh] border-n-weak bg-n-alpha-2 text-n-slate-12"
        tabindex="0"
        data-testid="flow-json"
        >{{ flowJsonText }}</pre
      >
      <template #footer>
        <div class="flex items-center justify-end gap-3">
          <Button
            type="button"
            slate
            faded
            :label="$t('WHATSAPP_FLOWS.EDITOR.JSON_CLOSE')"
            data-testid="flow-json-close"
            @click="jsonDialog?.close()"
          />
          <Button
            type="button"
            :icon="jsonCopied ? 'i-lucide-check' : 'i-lucide-copy'"
            :label="
              jsonCopied
                ? $t('WHATSAPP_FLOWS.EDITOR.JSON_COPIED')
                : $t('WHATSAPP_FLOWS.EDITOR.JSON_COPY')
            "
            data-testid="flow-json-copy"
            @click="copyJson"
          />
        </div>
      </template>
    </Dialog>

    <!-- Transfer 10% of the previous center track to the inspector; keep tree and both gaps. -->
    <div
      class="grid min-h-0 items-start gap-3 [--flow-tree-width:16rem] [--flow-inspector-base:19rem] [--flow-layout-gaps:1.5rem] [--flow-canvas-share:0.9] min-[1200px]:flex-1 min-[1200px]:items-stretch min-[1200px]:grid-cols-[var(--flow-tree-width)_calc((100%-var(--flow-tree-width)-var(--flow-inspector-base)-var(--flow-layout-gaps))*var(--flow-canvas-share))_minmax(0,1fr)] min-[1440px]:[--flow-tree-width:17rem] min-[1440px]:[--flow-inspector-base:21rem]"
      data-testid="flow-workspace"
    >
      <FlowEditorPanel
        ref="structureDrawer"
        :desktop="isDesktop"
        :title="$t('WHATSAPP_FLOWS.EDITOR.SCREENS')"
      >
        <FlowStructurePanel
          ref="structurePanel"
          :screens="definition.screens"
          :screen-index="currentScreen"
          :selected="selected"
          :block-key="blockKey"
          @select-screen="goToScreen"
          @add-screen="addScreen"
          @rename-screen="renameScreen"
          @duplicate-screen="duplicateScreen"
          @remove-screen="removeScreen"
          @reorder-screens="reorderScreens"
          @select-block="selectBlock"
          @duplicate-block="duplicateBlock"
          @move-block="moveBlock"
          @add-block="addBlock"
          @remove-block="removeBlock"
          @reorder-blocks="reorderBlocks"
        />
      </FlowEditorPanel>

      <div
        class="flex min-w-0 min-h-0 flex-col gap-3 rounded-xl bg-n-alpha-1 p-3 min-[1200px]:overflow-y-auto"
        data-testid="flow-canvas-scroll"
      >
        <FlowPhoneCanvas
          :definition="definition"
          :screen-index="currentScreen"
          :selected="selected"
          @select="selectBlock"
        />
      </div>

      <FlowEditorPanel
        ref="propertiesDrawer"
        :desktop="isDesktop"
        :title="$t('WHATSAPP_FLOWS.EDITOR.PROPERTIES')"
      >
        <div class="flex min-w-0 flex-col gap-5" data-testid="flow-properties">
          <div
            v-if="block"
            class="grid gap-3 grid-cols-[minmax(0,1fr)]"
            data-testid="flow-block-props"
          >
            <h2
              class="m-0 text-xs font-semibold tracking-wider uppercase text-n-slate-11"
            >
              {{
                $t('WHATSAPP_FLOWS.EDITOR.FIELD_PROPS', {
                  name: $t(`WHATSAPP_FLOWS.BLOCKS.${block.type}`),
                })
              }}
            </h2>
            <FlowBlockEditor
              :key="blockKey(block)"
              :model-value="block"
              :definition="definition"
              :screen-index="currentScreen"
              :block-index="selected"
              :errors="grouped.block[`${currentScreen}.${selected}`] || []"
              @update:model-value="updateBlock"
            />
          </div>

          <div
            v-else-if="grouped.form.length"
            class="grid gap-3 grid-cols-[minmax(0,1fr)]"
            data-testid="flow-form-props"
          >
            <ul
              v-if="grouped.form.length"
              class="grid gap-1 m-0 px-3 py-2 text-xs list-none text-n-ruby-11"
            >
              <li v-for="error in grouped.form" :key="error.code">
                {{ errorText(error) }}
              </li>
            </ul>
          </div>

          <div
            v-if="screen && !block"
            class="grid gap-3 grid-cols-[minmax(0,1fr)]"
          >
            <h2
              class="m-0 text-xs font-semibold tracking-wider uppercase text-n-slate-11"
            >
              {{ $t('WHATSAPP_FLOWS.EDITOR.SCREEN_PROPS') }}
            </h2>
            <Input
              ref="screenTitleInput"
              v-model="screen.title"
              size="sm"
              :label="$t('WHATSAPP_FLOWS.EDITOR.SCREEN_TITLE')"
              :max-length="LIMITS.screenTitle"
              data-testid="flow-screen-title"
              @update:model-value="touch(`screens.${currentScreen}.title`)"
            />
            <Input
              v-model="screen.button"
              size="sm"
              :label="$t('WHATSAPP_FLOWS.EDITOR.BUTTON')"
              :placeholder="
                currentScreen === definition.screens.length - 1
                  ? $t('WHATSAPP_FLOWS.EDITOR.BUTTON_LAST')
                  : $t('WHATSAPP_FLOWS.EDITOR.BUTTON_NEXT')
              "
              :max-length="LIMITS.footer"
              data-testid="flow-screen-button"
              @update:model-value="touch(`screens.${currentScreen}.button`)"
            />
            <ul
              v-if="screenErrors"
              class="grid gap-1 m-0 px-3 py-2 text-xs list-none text-n-ruby-11"
              data-testid="flow-screen-errors"
            >
              <li v-for="error in screenErrors" :key="error.code">
                {{ errorText(error) }}
              </li>
            </ul>
          </div>
        </div>
      </FlowEditorPanel>
    </div>
  </div>
</template>
