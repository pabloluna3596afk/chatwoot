<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMapGetter } from 'dashboard/composables/store';
import { useAdmin } from 'dashboard/composables/useAdmin';
import { useCopilotAskBar } from 'dashboard/composables/useCopilotAskBar';
import EmptyStateCopilot from './EmptyStateCopilot.vue';
import OnboardingView from '../OnboardingView.vue';
import EmptyStateMessage from './EmptyStateMessage.vue';

const props = defineProps({
  isOnExpandedLayout: { type: Boolean, default: false },
});
const { t } = useI18n();
const { isAdmin } = useAdmin();
const { showAskBar } = useCopilotAskBar();
const currentChat = useMapGetter('getSelectedChat');
const allConversations = useMapGetter('getAllConversations');
const inboxesList = useMapGetter('inboxes/getInboxes');
const uiFlags = useMapGetter('inboxes/getUIFlags');
const loadingChatList = useMapGetter('getInitialChatListLoadingStatus');
const loadingIndicatorMessage = computed(() =>
  uiFlags.value.isFetching
    ? t('CONVERSATION.LOADING_INBOXES')
    : t('CONVERSATION.LOADING_CONVERSATIONS')
);
const conversationMissingMessage = computed(() =>
  props.isOnExpandedLayout
    ? t('CONVERSATION.404')
    : t('CONVERSATION.SELECT_A_CONVERSATION')
);
const emptyClassName = computed(() =>
  !inboxesList.value.length &&
  !uiFlags.value.isFetching &&
  !loadingChatList.value &&
  isAdmin.value
    ? 'h-full overflow-auto w-full'
    : 'flex-1 min-w-0 px-0 flex flex-col items-center justify-center h-full bg-n-surface-1'
);
</script>

<template>
  <div :class="emptyClassName">
    <woot-loading-state
      v-if="uiFlags.isFetching || loadingChatList"
      :message="loadingIndicatorMessage"
    />
    <!-- No inboxes attached -->
    <div
      v-if="!inboxesList.length && !uiFlags.isFetching && !loadingChatList"
      class="clearfix mx-auto"
    >
      <OnboardingView v-if="isAdmin" />
      <EmptyStateMessage v-else :message="$t('CONVERSATION.NO_INBOX_AGENT')" />
    </div>
    <!-- Show empty state images if not loading -->

    <div
      v-else-if="!uiFlags.isFetching && !loadingChatList"
      class="flex w-full flex-col items-center justify-center h-full"
    >
      <EmptyStateCopilot
        v-if="showAskBar && !isOnExpandedLayout"
        :message="conversationMissingMessage"
      />
      <!-- No conversations available -->
      <EmptyStateMessage
        v-if="!showAskBar && !allConversations.length"
        :message="$t('CONVERSATION.NO_MESSAGE_1')"
      />
      <EmptyStateMessage
        v-else-if="
          (!showAskBar || isOnExpandedLayout) &&
          allConversations.length &&
          !currentChat.id
        "
        :message="conversationMissingMessage"
      />
    </div>
  </div>
</template>
