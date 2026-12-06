<script setup>
// The full page of a flow, under Settings → Templates & Flows: a new flow and a saved one open the same builder (nothing
// is created until it is saved). Back goes to the Flows tab of the list.
import { nextTick, ref, watch } from 'vue';
import {
  onBeforeRouteLeave,
  onBeforeRouteUpdate,
  useRoute,
  useRouter,
} from 'vue-router';
import { useI18n } from 'vue-i18n';

import { useAlert } from 'dashboard/composables';
import WhatsappFlowsAPI from 'dashboard/api/whatsappFlows';
import FlowBuilderPage from './FlowBuilderPage.vue';
import FlowNewDialog from './FlowNewDialog.vue';

const route = useRoute();
const router = useRouter();
const { t } = useI18n();

const flow = ref(null);
const newDialog = ref(null);
const builder = ref(null);
onBeforeRouteLeave(() => builder.value?.requestLeave() ?? true);
onBeforeRouteUpdate(to => {
  if (
    to.name === 'settings_flow_edit' &&
    String(to.params.flowId) === String(flow.value?.id)
  )
    return true;
  return builder.value?.requestLeave() ?? true;
});
// A new builder is mounted for each flow that is loaded, not for the first save of a new one.
const builderKey = ref(0);

const toList = () =>
  router.push({ name: 'settings_templates', query: { tab: 'flows' } });

const onCreated = created => {
  flow.value = created;
  builderKey.value += 1;
};

const onSaved = saved => {
  // The first save gives the new flow its own address, so a reload opens the saved flow.
  if (route.name === 'settings_flow_new') {
    flow.value = { ...flow.value, ...saved };
    router.replace({
      name: 'settings_flow_edit',
      params: { flowId: saved.id },
    });
  }
};

const load = async () => {
  if (route.name === 'settings_flow_edit') {
    // Right after the first save the page already has this flow.
    if (String(flow.value?.id) === String(route.params.flowId)) return;
    flow.value = null;
    try {
      const { data } = await WhatsappFlowsAPI.show(route.params.flowId);
      flow.value = data;
      builderKey.value += 1;
    } catch {
      useAlert(t('WHATSAPP_FLOWS.LIST.LOAD_ERROR'));
      toList();
    }
  } else {
    flow.value = null;
    await nextTick();
    newDialog.value.open();
  }
};

watch(() => [route.name, route.params.flowId], load, { immediate: true });
</script>

<template>
  <div
    class="flex flex-col w-full h-full min-h-0 p-3 overflow-y-auto min-[1200px]:overflow-hidden bg-n-surface-1"
    data-testid="flow-page"
  >
    <div class="w-full min-h-0 min-[1200px]:h-full mx-auto max-w-[100rem]">
      <FlowNewDialog ref="newDialog" @create="onCreated" @cancel="toList" />
      <FlowBuilderPage
        v-if="flow"
        ref="builder"
        :key="builderKey"
        :flow="flow"
        @back="toList"
        @saved="onSaved"
      />
    </div>
  </div>
</template>
