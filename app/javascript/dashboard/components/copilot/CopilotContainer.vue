<script setup>
import {
  ref,
  computed,
  onMounted,
  watch,
  nextTick,
  onBeforeUnmount,
} from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { useCopilotAskBar } from 'dashboard/composables/useCopilotAskBar';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import Copilot from 'dashboard/components-next/copilot/Copilot.vue';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useConfig } from 'dashboard/composables/useConfig';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { MESSAGE_TYPE } from 'shared/constants/messages';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import CopilotActionItemsAPI from 'dashboard/api/captain/copilotActionItems';
import CopilotThreadsAPI from 'dashboard/api/captain/copilotThreads';

const store = useStore();
const route = useRoute();
const router = useRouter();
const { hasCopilotPage } = useCopilotAskBar();
const isFullScreen = computed(() => route.name === 'copilot_index');
const previousRoute = ref(null);
const isAsking = ref(false);
const draft = ref('');
const isLoadingSelectedThread = ref(false);
const { t } = useI18n();
const { uiSettings, updateUISettings } = useUISettings();
const { isEnterprise } = useConfig();
const currentUser = useMapGetter('getCurrentUser');
const assistants = useMapGetter('captainAssistants/getRecords');
const uiFlags = useMapGetter('captainAssistants/getUIFlags');
const inboxAssistant = useMapGetter('getCopilotAssistant');
const currentChat = useMapGetter('getSelectedChat');
const lastPublicMessage = useMapGetter('getLastEmailInSelectedChat');
const currentAccountId = useMapGetter('getCurrentAccountId');
const labels = useMapGetter('labels/getLabels');
const agents = useMapGetter('agents/getVerifiedAgents');
const teams = useMapGetter('teams/getTeams');
const isFeatureEnabledonAccount = useMapGetter(
  'accounts/isFeatureEnabledonAccount'
);

const activeThreads = uiSettings.value.copilot_active_threads || {};
const hasAccountThreadSettings = Object.keys(activeThreads).length > 0;
const initialThreadId = hasAccountThreadSettings
  ? activeThreads[currentAccountId.value]
  : uiSettings.value.copilot_active_thread_id;
const selectedCopilotThreadId = ref(initialThreadId || null);
const threads = ref([]);
const isHistoryOpen = ref(false);
const isLoadingHistory = ref(false);
const historyPage = ref(1);
const hasMoreHistory = ref(false);
const actionItems = ref([]);
const unreadCount = ref(uiSettings.value.copilot_unread_count || 0);

const conversationId = computed(() =>
  isFullScreen.value ? undefined : currentChat.value?.id
);
const syncThreadRoute = threadId => {
  if (
    !isFullScreen.value ||
    String(route.params.threadId || '') === String(threadId || '')
  )
    return;
  router.replace({
    name: 'copilot_index',
    params: {
      accountId: currentAccountId.value,
      threadId: threadId || undefined,
    },
  });
};
const expand = async () => {
  previousRoute.value = route.fullPath;
  await router.push({
    name: 'copilot_index',
    params: {
      accountId: currentAccountId.value,
      threadId: selectedCopilotThreadId.value || undefined,
    },
  });
};
const leavePage = async () => {
  await router.push(
    previousRoute.value || {
      name: 'home',
      params: { accountId: currentAccountId.value },
    }
  );
};
const shrink = async () => {
  updateUISettings({ is_copilot_panel_open: true });
  await leavePage();
};

const messages = computed(() =>
  store.getters['copilotMessages/getMessagesByThreadId'](
    selectedCopilotThreadId.value
  )
);
const canSuggestReply = computed(
  () => lastPublicMessage.value?.message_type === MESSAGE_TYPE.INCOMING
);
const activeAssistant = computed(() => {
  const preferredId = uiSettings.value.preferred_captain_assistant_id;
  if (preferredId) {
    const preferredAssistant = assistants.value.find(a => a.id === preferredId);
    if (preferredAssistant) return preferredAssistant;
  }
  if (inboxAssistant.value) {
    const inboxMatchedAssistant = assistants.value.find(
      a => a.id === inboxAssistant.value.id
    );
    if (inboxMatchedAssistant) return inboxMatchedAssistant;
  }
  return assistants.value[0];
});
const isOpen = computed(() => !!uiSettings.value.is_copilot_panel_open);
const shouldShowCopilotPanel = computed(() => {
  if (!isEnterprise) return false;
  const enabled = isFeatureEnabledonAccount.value(
    currentAccountId.value,
    FEATURE_FLAGS.CAPTAIN
  );
  return (
    enabled &&
    (isFullScreen.value ? hasCopilotPage.value : isOpen.value) &&
    !uiFlags.value.fetchingList
  );
});
const contextName = computed(
  () =>
    currentChat.value?.meta?.sender?.name ||
    currentChat.value?.contact?.name ||
    currentChat.value?.sender?.name ||
    ''
);

const persistThread = threadId => {
  selectedCopilotThreadId.value = threadId;
  syncThreadRoute(threadId);
  actionItems.value = [];
  updateUISettings({
    copilot_active_thread_id: threadId,
    copilot_active_threads: {
      ...uiSettings.value.copilot_active_threads,
      [currentAccountId.value]: threadId,
    },
  });
};
const isMissingThreadError = error =>
  [403, 404].includes(error.response?.status);
const clearInvalidThread = (threadId, accountId) => {
  const accountThreads = uiSettings.value.copilot_active_threads || {};
  const isPersistedThread =
    Number(accountThreads[accountId]) === Number(threadId) ||
    Number(uiSettings.value.copilot_active_thread_id) === Number(threadId);
  if (!isPersistedThread) return;

  const isCurrentSelection =
    Number(currentAccountId.value) === Number(accountId) &&
    Number(selectedCopilotThreadId.value) === Number(threadId);
  if (isCurrentSelection) {
    selectedCopilotThreadId.value = null;
    syncThreadRoute(null);
    actionItems.value = [];
  }
  const settings = {
    copilot_active_threads: {
      ...accountThreads,
      [accountId]: null,
    },
  };
  if (Number(uiSettings.value.copilot_active_thread_id) === Number(threadId))
    settings.copilot_active_thread_id = null;
  updateUISettings(settings);
};
const loadActionItems = async threadId => {
  if (!threadId) {
    actionItems.value = [];
    return;
  }
  try {
    const { data } = await CopilotActionItemsAPI.get(threadId);
    if (Number(threadId) === Number(selectedCopilotThreadId.value))
      actionItems.value = data;
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
  }
};
const restoreActiveThread = async accountId => {
  const threadId = selectedCopilotThreadId.value;
  if (!threadId) return;
  try {
    await store.dispatch('copilotMessages/get', threadId);
    if (
      Number(currentAccountId.value) === Number(accountId) &&
      Number(selectedCopilotThreadId.value) === Number(threadId)
    ) {
      const accountThreads = uiSettings.value.copilot_active_threads || {};
      if (isFullScreen.value || !Object.hasOwn(accountThreads, accountId))
        persistThread(threadId);
      await loadActionItems(threadId);
    }
  } catch (error) {
    if (isMissingThreadError(error)) {
      clearInvalidThread(threadId, accountId);
      if (
        Number(currentAccountId.value) === Number(accountId) &&
        Number(selectedCopilotThreadId.value) === Number(threadId)
      )
        persistThread(null);
    } else useAlert(t('CAPTAIN.COPILOT.ERROR'));
  }
};
const upsertActionItem = item => {
  if (Number(item.copilot_thread_id) !== Number(selectedCopilotThreadId.value))
    return;
  const index = actionItems.value.findIndex(
    existing => existing.id === item.id
  );
  if (index === -1) actionItems.value.push(item);
  else actionItems.value[index] = item;
};
const handleActionItemEvent = item => upsertActionItem(item);
const refreshThread = () => restoreActiveThread(currentAccountId.value);
const updateActionItem = async ({ id, payload }) => {
  try {
    const { data } = await CopilotActionItemsAPI.update(
      id,
      payload,
      selectedCopilotThreadId.value
    );
    upsertActionItem(data);
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
  }
};
const decideActionItem = async (id, decision) => {
  try {
    const { data } =
      decision === 'approve'
        ? await CopilotActionItemsAPI.approve(id, selectedCopilotThreadId.value)
        : await CopilotActionItemsAPI.reject(id, selectedCopilotThreadId.value);
    upsertActionItem(data);
  } catch (_error) {
    if (_error.response?.data?.id) upsertActionItem(_error.response.data);
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
    await loadActionItems(selectedCopilotThreadId.value);
  }
};
const setAssistant = async assistant => {
  await updateUISettings({ preferred_captain_assistant_id: assistant.id });
};
const minimize = async () => {
  updateUISettings({ is_copilot_panel_open: false });
  if (isFullScreen.value) await leavePage();
  await nextTick();
  const entryPoint =
    document.getElementById('copilot-launcher-button') ||
    document.getElementById('copilot-sidepanel-button');
  entryPoint?.focus();
};
const newChat = () => {
  persistThread(null);
  isHistoryOpen.value = false;
};
const stop = async () => {
  const threadId = selectedCopilotThreadId.value;
  if (!threadId) return;
  try {
    await CopilotThreadsAPI.stop(threadId);
    await store.dispatch('copilotMessages/get', threadId);
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
  }
};
const loadHistory = async () => {
  isLoadingHistory.value = true;
  try {
    historyPage.value = 1;
    threads.value = await store.dispatch('copilotThreads/get', {
      page: historyPage.value,
    });
    hasMoreHistory.value = threads.value.length === 5;
    isHistoryOpen.value = true;
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
  } finally {
    isLoadingHistory.value = false;
  }
};
const loadMoreHistory = async () => {
  if (isLoadingHistory.value || !hasMoreHistory.value) return;
  isLoadingHistory.value = true;
  try {
    historyPage.value += 1;
    const nextPage = await store.dispatch('copilotThreads/get', {
      page: historyPage.value,
    });
    threads.value = [...threads.value, ...nextPage];
    hasMoreHistory.value = nextPage.length === 5;
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
  } finally {
    isLoadingHistory.value = false;
  }
};
const selectThread = async thread => {
  const accountId = currentAccountId.value;
  const requestedPath = route.fullPath;
  try {
    isLoadingSelectedThread.value = true;
    await store.dispatch('copilotMessages/get', thread.id);
    if (
      accountId !== currentAccountId.value ||
      requestedPath !== route.fullPath
    )
      return;
    persistThread(thread.id);
    await loadActionItems(thread.id);
    isHistoryOpen.value = false;
    unreadCount.value = 0;
    updateUISettings({ copilot_unread_count: 0 });
  } catch (error) {
    if (
      accountId !== currentAccountId.value ||
      requestedPath !== route.fullPath
    )
      return;
    if (isMissingThreadError(error)) {
      clearInvalidThread(thread.id, currentAccountId.value);
      syncThreadRoute(selectedCopilotThreadId.value);
    } else useAlert(t('CAPTAIN.COPILOT.ERROR'));
  } finally {
    isLoadingSelectedThread.value = false;
  }
};
const createThread = async (message, requestType) => {
  const response = await store.dispatch('copilotThreads/create', {
    ...(activeAssistant.value?.id && {
      assistant_id: activeAssistant.value.id,
    }),
    conversation_id: conversationId.value,
    message,
    ...(requestType && { request_type: requestType }),
  });
  persistThread(response.id);
  await loadActionItems(response.id);
  threads.value = [
    response,
    ...threads.value.filter(thread => thread.id !== response.id),
  ];
};
const sendMessage = async payload => {
  const message = typeof payload === 'string' ? payload : payload.message;
  const requestType =
    typeof payload === 'string' ? undefined : payload.requestType;
  const threadId = selectedCopilotThreadId.value;
  const accountId = currentAccountId.value;
  try {
    if (threadId) {
      try {
        await store.dispatch('copilotMessages/create', {
          conversation_id: conversationId.value,
          threadId,
          message,
        });
      } catch (error) {
        // The remembered thread no longer exists for this account or user:
        // forget it and start a fresh one instead of failing the message.
        if (!isMissingThreadError(error)) throw error;
        clearInvalidThread(threadId, accountId);
        if (Number(selectedCopilotThreadId.value) === Number(threadId)) {
          selectedCopilotThreadId.value = null;
          actionItems.value = [];
        }
        await createThread(message, requestType);
      }
    } else {
      await createThread(message, requestType);
    }
    return true;
  } catch (_error) {
    useAlert(t('CAPTAIN.COPILOT.ERROR'));
    return false;
  }
};
const askCopilot = async message => {
  if (!hasCopilotPage.value || isAsking.value) return;
  isAsking.value = true;
  try {
    newChat();
    await expand();
    await sendMessage(message);
  } finally {
    isAsking.value = false;
  }
};
const openPage = () => {
  if (hasCopilotPage.value) expand();
};
watch(
  () => [route.name, route.params.threadId],
  async () => {
    if (!isFullScreen.value) return;
    if (!hasCopilotPage.value) {
      await leavePage();
      return;
    }
    const threadId = route.params.threadId;
    if (
      threadId &&
      Number(threadId) !== Number(selectedCopilotThreadId.value)
    ) {
      await selectThread({ id: threadId });
    } else {
      syncThreadRoute(selectedCopilotThreadId.value);
    }
  }
);
watch(hasCopilotPage, available => {
  if (!available && isFullScreen.value) leavePage();
});
const handleKeydown = event => {
  if (event.key === 'Escape' && (isOpen.value || isFullScreen.value))
    minimize();
};

watch(
  () =>
    messages.value.filter(message => message.message_type === 'assistant')
      .length,
  (count, previousCount) => {
    if (!isOpen.value && !isFullScreen.value && count > previousCount) {
      unreadCount.value += count - previousCount;
      updateUISettings({ copilot_unread_count: unreadCount.value });
    }
  }
);
watch(isOpen, open => {
  if (open) {
    unreadCount.value = 0;
    updateUISettings({ copilot_unread_count: 0 });
  }
});

onMounted(async () => {
  window.addEventListener('keydown', handleKeydown);
  if (isFullScreen.value && !isEnterprise) {
    await leavePage();
    return;
  }
  if (isEnterprise) {
    try {
      await store.dispatch('captainAssistants/get');
      if (isFullScreen.value && !hasCopilotPage.value) {
        await leavePage();
        return;
      }
      if (isFullScreen.value && route.params.threadId) {
        selectedCopilotThreadId.value = route.params.threadId;
      }
      await restoreActiveThread(currentAccountId.value);
      syncThreadRoute(selectedCopilotThreadId.value);
    } catch (_error) {
      useAlert(t('CAPTAIN.COPILOT.ERROR'));
    }
  }
});
watch(currentAccountId, async (accountId, previousAccountId) => {
  if (!previousAccountId || Number(accountId) === Number(previousAccountId))
    return;
  previousRoute.value = null;
  const accountThreads = uiSettings.value.copilot_active_threads || {};
  selectedCopilotThreadId.value =
    isFullScreen.value && route.params.threadId
      ? route.params.threadId
      : accountThreads[accountId] || null;
  actionItems.value = [];
  await restoreActiveThread(accountId);
  syncThreadRoute(selectedCopilotThreadId.value);
});
onMounted(() => {
  emitter.on('copilot_action_item_changed', handleActionItemEvent);
  emitter.on(BUS_EVENTS.WEBSOCKET_RECONNECT_COMPLETED, refreshThread);
  emitter.on(BUS_EVENTS.ASK_COPILOT, askCopilot);
  emitter.on(BUS_EVENTS.OPEN_COPILOT_PAGE, openPage);
  store.dispatch('labels/get');
  store.dispatch('agents/get');
  store.dispatch('teams/get');
});
onBeforeUnmount(() => {
  window.removeEventListener('keydown', handleKeydown);
  emitter.off('copilot_action_item_changed', handleActionItemEvent);
  emitter.off(BUS_EVENTS.WEBSOCKET_RECONNECT_COMPLETED, refreshThread);
  emitter.off(BUS_EVENTS.ASK_COPILOT, askCopilot);
  emitter.off(BUS_EVENTS.OPEN_COPILOT_PAGE, openPage);
});
</script>

<template>
  <Transition
    enter-active-class="transition duration-200 ease-out"
    enter-from-class="scale-95 opacity-0"
    enter-to-class="scale-100 opacity-100"
    leave-active-class="transition duration-150 ease-in"
    leave-from-class="scale-100 opacity-100"
    leave-to-class="scale-95 opacity-0"
  >
    <section
      v-if="shouldShowCopilotPanel"
      role="dialog"
      aria-modal="false"
      :aria-label="t('CAPTAIN.COPILOT.TITLE')"
      data-copilot-panel
      class="flex flex-col overflow-hidden bg-n-surface-2"
      :class="
        isFullScreen
          ? 'relative h-full min-w-0 flex-1'
          : 'h-full fixed top-0 end-0 z-40 w-full max-w-sm md:static md:w-80 md:min-w-80 2xl:w-[22.5rem] 2xl:min-w-[22.5rem] border-s border-n-weak shadow-lg md:shadow-none'
      "
    >
      <Copilot
        v-model:draft="draft"
        :messages="messages"
        :selected-thread-id="Number(selectedCopilotThreadId) || null"
        :is-loading-selected-thread="isLoadingSelectedThread"
        :is-expanded="isFullScreen"
        :can-use-reply="!isFullScreen && !!conversationId"
        :can-expand="hasCopilotPage"
        :support-agent="currentUser"
        :assistants="assistants"
        :active-assistant="activeAssistant"
        :can-suggest-reply="!isFullScreen && canSuggestReply"
        :on-send-message="sendMessage"
        :on-stop="stop"
        :threads="threads"
        :is-loading-threads="isLoadingHistory"
        :has-more-threads="hasMoreHistory"
        :context-id="conversationId"
        :context-name="isFullScreen ? '' : contextName"
        :action-items="actionItems"
        :action-labels="labels"
        :action-agents="agents"
        :action-teams="teams"
        @toggle-expand="isFullScreen ? shrink() : expand()"
        @approve-action="decideActionItem($event, 'approve')"
        @reject-action="decideActionItem($event, 'reject')"
        @edit-action="updateActionItem"
        @set-assistant="setAssistant"
        @reset="newChat"
        @new-chat="newChat"
        @open-history="loadHistory"
        @load-more-threads="loadMoreHistory"
        @close-history="isHistoryOpen = false"
        @select-thread="selectThread"
        @close="minimize"
      />
    </section>
  </Transition>
</template>
