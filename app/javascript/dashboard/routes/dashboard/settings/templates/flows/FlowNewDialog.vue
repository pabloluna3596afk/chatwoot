<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import {
  CATEGORIES,
  STARTING_POINTS,
  startingDefinition,
} from './flowDefinition';

const emit = defineEmits(['create', 'cancel']);
const { t } = useI18n();
const dialog = ref(null);
const name = ref('');
const categories = ref([]);
const template = ref('blank');
const triedToCreate = ref(false);
const templateList = ref(null);
let confirmed = false;
const templates = Object.keys(STARTING_POINTS);
const templateIcons = {
  blank: 'i-lucide-file',
  interests: 'i-lucide-list-checks',
  feedback: 'i-lucide-message-square',
  survey: 'i-lucide-clipboard-list',
  support: 'i-lucide-headset',
};
const categoryOptions = computed(() =>
  CATEGORIES.map(value => ({
    value,
    label: t(`WHATSAPP_FLOWS.CATEGORIES.${value}`),
  }))
);
const open = () => {
  confirmed = false;
  name.value = '';
  categories.value = [];
  template.value = 'blank';
  triedToCreate.value = false;
  dialog.value.open();
};
const create = () => {
  triedToCreate.value = true;
  if (!name.value.trim()) return;
  const flow = {
    id: null,
    name: name.value.trim(),
    categories: categories.value.length ? [...categories.value] : ['OTHER'],
    definition: startingDefinition(
      template.value,
      t('WHATSAPP_FLOWS.EDITOR.BUTTON_LAST')
    ),
  };
  confirmed = true;
  dialog.value.close();
  emit('create', flow);
};
const onClose = () => {
  if (!confirmed) emit('cancel');
};
const onTemplateKeydown = (event, index) => {
  if (!['ArrowDown', 'ArrowUp', 'ArrowLeft', 'ArrowRight'].includes(event.key))
    return;
  event.preventDefault();
  const step = ['ArrowDown', 'ArrowRight'].includes(event.key) ? 1 : -1;
  const next = (index + step + templates.length) % templates.length;
  template.value = templates[next];
  templateList.value.querySelectorAll('[role="radio"]')[next].focus();
};
defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialog"
    width="xl"
    body-scroll
    :title="$t('WHATSAPP_FLOWS.NEW.TITLE')"
    :description="$t('WHATSAPP_FLOWS.NEW.DESCRIPTION')"
    :confirm-button-label="$t('WHATSAPP_FLOWS.NEW.CONFIRM')"
    :cancel-button-label="$t('WHATSAPP_FLOWS.NEW.CANCEL')"
    @confirm="create"
    @close="onClose"
  >
    <div class="grid gap-4">
      <Input
        v-model="name"
        autofocus
        :label="$t('WHATSAPP_FLOWS.EDITOR.NAME')"
        :message="
          triedToCreate && !name.trim()
            ? $t('WHATSAPP_FLOWS.EDITOR.NAME_REQUIRED')
            : ''
        "
        :message-type="triedToCreate && !name.trim() ? 'error' : 'info'"
        data-testid="new-flow-name"
      />
      <div class="grid gap-2">
        <span class="text-label">{{
          $t('WHATSAPP_FLOWS.NEW.CATEGORIES')
        }}</span>
        <ComboBox
          v-model="categories"
          multiple
          teleport
          :options="categoryOptions"
          :aria-label="$t('WHATSAPP_FLOWS.NEW.CATEGORIES')"
          :placeholder="$t('WHATSAPP_FLOWS.CATEGORIES.OTHER')"
          data-testid="new-flow-categories"
        />
        <p class="m-0 text-xs text-n-slate-11">
          {{ $t('WHATSAPP_FLOWS.NEW.CATEGORIES_HINT') }}
        </p>
      </div>
      <div class="grid gap-2">
        <span class="text-label">{{ $t('WHATSAPP_FLOWS.NEW.TEMPLATE') }}</span>
        <div
          ref="templateList"
          class="grid grid-cols-1 sm:grid-cols-2 gap-2"
          role="radiogroup"
          :aria-label="$t('WHATSAPP_FLOWS.NEW.TEMPLATE')"
          aria-describedby="flow-template-description"
        >
          <Button
            v-for="(id, index) in templates"
            :key="id"
            type="button"
            :intent="template === id ? 'primary' : 'secondary'"
            variant="outline"
            justify="start"
            sm
            :icon="templateIcons[id]"
            no-animation
            role="radio"
            :aria-checked="template === id"
            :tabindex="template === id ? 0 : -1"
            class="min-w-0 min-h-10"
            :title="$t(`WHATSAPP_FLOWS.START.POINTS.${id}.DESCRIPTION`)"
            :data-testid="`new-flow-template-${id}`"
            @click="template = id"
            @keydown="onTemplateKeydown($event, index)"
          >
            <span
              class="min-w-0 flex-1 text-start truncate text-sm font-medium"
            >
              {{ $t(`WHATSAPP_FLOWS.START.POINTS.${id}.TITLE`) }}
            </span>
            <span
              class="size-4 shrink-0"
              :class="
                template === id
                  ? 'i-lucide-circle-check text-n-blue-text'
                  : 'i-lucide-circle text-n-slate-8'
              "
            />
          </Button>
        </div>
        <p
          id="flow-template-description"
          class="m-0 text-xs leading-5 text-n-slate-11"
          aria-live="polite"
        >
          {{ $t(`WHATSAPP_FLOWS.START.POINTS.${template}.DESCRIPTION`) }}
        </p>
      </div>
    </div>
    <template #footer>
      <div class="flex flex-wrap justify-end gap-2">
        <Button
          type="button"
          intent="secondary"
          variant="outline"
          :label="$t('WHATSAPP_FLOWS.NEW.CANCEL')"
          @click="dialog.close()"
        />
        <Button
          type="button"
          intent="primary"
          :label="$t('WHATSAPP_FLOWS.NEW.CONFIRM')"
          @click="create"
        />
      </div>
    </template>
  </Dialog>
</template>
