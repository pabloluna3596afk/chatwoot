import { useWindowSize } from '@vueuse/core';
import { computed } from 'vue';
import { useRoute } from 'vue-router';
import { useConfig } from 'dashboard/composables/useConfig';
import { useMapGetter } from 'dashboard/composables/store';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { isAConversationRoute } from 'dashboard/helper/routeHelpers';
import { isCopilotConversationSelected } from './useCopilotEntryPoints';

const ASK_BAR_MIN_VIEWPORT_WIDTH = 768;

export function useCopilotAskBar() {
  const route = useRoute();
  const { width } = useWindowSize();
  const { isEnterprise } = useConfig();
  const { uiSettings, isOnExpandedLayout } = useUISettings();
  const accountId = useMapGetter('getCurrentAccountId');
  const enabled = useMapGetter('accounts/isFeatureEnabledonAccount');
  const assistants = useMapGetter('captainAssistants/getRecords');
  const assistantFlags = useMapGetter('captainAssistants/getUIFlags');
  const inboxes = useMapGetter('inboxes/getInboxes');
  const inboxFlags = useMapGetter('inboxes/getUIFlags');
  const chatListLoading = useMapGetter('getInitialChatListLoadingStatus');

  const hasCopilotPage = computed(
    () =>
      isEnterprise &&
      enabled.value(accountId.value, FEATURE_FLAGS.CAPTAIN) &&
      enabled.value(accountId.value, FEATURE_FLAGS.COPILOT_ASK_BAR)
  );
  const showAskBar = computed(
    () =>
      hasCopilotPage.value &&
      width.value >= ASK_BAR_MIN_VIEWPORT_WIDTH &&
      !isOnExpandedLayout.value &&
      isAConversationRoute(route.name, true, false) &&
      !isCopilotConversationSelected(route) &&
      assistants.value.length > 0 &&
      inboxes.value.length > 0 &&
      !assistantFlags.value.fetchingList &&
      !inboxFlags.value.isFetching &&
      !chatListLoading.value &&
      !uiSettings.value.is_copilot_panel_open
  );
  return { hasCopilotPage, showAskBar };
}
