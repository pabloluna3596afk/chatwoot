<script setup>
import {
  defineAsyncComponent,
  useTemplateRef,
  nextTick,
  ref,
  watch,
  computed,
} from 'vue';
import { useResizeObserver, useTimeoutFn } from '@vueuse/core';
import { supportsCaptainAvatar } from './avatarSupport';
import { useTrack } from 'dashboard/composables';
import { COPILOT_EVENTS } from 'dashboard/helper/AnalyticsHelper/events';
import { useUISettings } from 'dashboard/composables/useUISettings';

import CopilotInput from './CopilotInput.vue';
import CopilotLoader from './CopilotLoader.vue';
import CopilotAgentMessage from './CopilotAgentMessage.vue';
import CopilotAssistantMessage from './CopilotAssistantMessage.vue';
import CopilotActionCard from './CopilotActionCard.vue';
import CopilotApprovalMessage from './CopilotApprovalMessage.vue';
import { APPROVAL_STATUS } from './constants';
import CopilotReviewProgress from './CopilotReviewProgress.vue';
import CopilotThinkingGroup from './CopilotThinkingGroup.vue';
import ToggleCopilotAssistant from './ToggleCopilotAssistant.vue';
import CopilotEmptyState from './CopilotEmptyState.vue';
import SidebarActionsHeader from 'dashboard/components-next/SidebarActionsHeader.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import { useI18n } from 'vue-i18n';

const props = defineProps({
  remaining: { type: Number, default: null },
  actionItems: { type: Array, default: () => [] },
  actionLabels: { type: Array, default: () => [] },
  actionAgents: { type: Array, default: () => [] },
  actionTeams: { type: Array, default: () => [] },
  canExpand: { type: Boolean, default: true },
  messages: {
    type: Array,
    default: () => [],
  },
  assistants: {
    type: Array,
    default: () => [],
  },
  activeAssistant: {
    type: Object,
    default: () => ({}),
  },
  threads: {
    type: Array,
    default: () => [],
  },
  selectedThreadId: {
    type: Number,
    default: null,
  },
  hasMoreThreads: {
    type: Boolean,
    default: false,
  },
  isLoadingThreads: {
    type: Boolean,
    default: false,
  },
  isLoadingSelectedThread: {
    type: Boolean,
    default: false,
  },
  canSuggestReply: {
    type: Boolean,
    default: true,
  },
  canUseReply: {
    type: Boolean,
    default: true,
  },
  isExpanded: {
    type: Boolean,
    default: false,
  },
  onSendMessage: {
    type: Function,
    required: true,
  },
  onStop: {
    type: Function,
    default: () => {},
  },
});

const emit = defineEmits([
  'approveAction',
  'rejectAction',
  'editAction',
  'reset',
  'setAssistant',
  'selectThread',
  'loadMoreThreads',
  'openHistory',
  'toggleExpand',
  'close',
]);

const { t } = useI18n();

const EMPTY_STATE_AVATAR_SIZE = 96;
// Below 64px the avatar drops to low detail, so the dock stays at 64px.
const DOCK_AVATAR_SIZE = 64;
const HAPPY_DURATION = 1000;
// Long enough for one full head shake.
const ERROR_DURATION = 2400;
const SLEEP_AFTER = 2 * 60 * 1000;
const SEARCH_STEP_PREFIXES = ['search_', 'get_'];

const CopilotAvatar = defineAsyncComponent(() => import('./CopilotAvatar.vue'));
// The avatar emits unsupported when its graphics context is lost for good, so the logo comes back.
const isAvatarSupported = ref(supportsCaptainAvatar());
const showAvatar = computed(() => isAvatarSupported.value);

const draft = defineModel('draft', { type: String, default: '' });
const chatContainer = ref(null);
const chatContent = ref(null);
const isNearBottom = ref(true);
const copilotInput = ref(null);
// A paste only lands in a focused field, so actions that move focus off the input hand it back.
const focusInput = () => nextTick(() => copilotInput.value?.focus());
// Within this distance of the end, the agent is following the chat and new messages keep it in view.
const FOLLOW_DISTANCE_PX = 80;

const scrollToBottom = async () => {
  await nextTick();
  if (chatContainer.value) {
    chatContainer.value.scrollTop = chatContainer.value.scrollHeight;
    isNearBottom.value = true;
  }
};

const isFollowingChat = () => {
  const container = chatContainer.value;
  if (!container) return true;

  const { scrollHeight, scrollTop, clientHeight } = container;
  return scrollHeight - scrollTop - clientHeight <= FOLLOW_DISTANCE_PX;
};

const updateScrollPosition = () => {
  isNearBottom.value = isFollowingChat();
};

// The bubble and history both recreate this element, even when the selected chat has not changed.
watch(
  chatContainer,
  container => {
    if (container && !props.isLoadingSelectedThread) scrollToBottom();
  },
  { flush: 'post' }
);

// Charts, the avatar dock and viewport changes can finish layout after nextTick.
// Keep following the end only while the agent is already reading there.
useResizeObserver([chatContainer, chatContent], () => {
  if (isNearBottom.value) scrollToBottom();
  else updateScrollPosition();
});

const sendMessage = async message => {
  if (props.isLoadingSelectedThread) return false;

  const isSuccess = await props.onSendMessage(message);
  useTrack(COPILOT_EVENTS.SEND_MESSAGE);
  if (isSuccess) scrollToBottom();
  return isSuccess;
};

const sendSuggestion = suggestion => {
  focusInput();
  return sendMessage(suggestion);
};

const groupedMessages = computed(() => {
  const result = [];
  let thinkingGroup = [];
  const timeline = [
    ...props.messages,
    ...props.actionItems.map(item => ({
      ...item,
      message_type: 'action_item',
    })),
  ].sort((a, b) => {
    const timestamp = value =>
      typeof value === 'number' ? value * 1000 : new Date(value).getTime();
    return timestamp(a.created_at) - timestamp(b.created_at);
  });
  timeline.forEach(message => {
    if (message.message_type === 'assistant_thinking') {
      thinkingGroup.push(message);
    } else {
      if (thinkingGroup.length > 0) {
        result.push({
          id: thinkingGroup[0].id,
          message_type: 'thinking_group',
          messages: thinkingGroup,
        });
        thinkingGroup = [];
      }
      result.push(message);
    }
  });
  if (thinkingGroup.length > 0) {
    result.push({
      id: thinkingGroup[0].id,
      message_type: 'thinking_group',
      messages: thinkingGroup,
    });
  }
  return result;
});

const isLastMessageFromAssistant = computed(
  () => props.messages.at(-1)?.message_type === 'assistant'
);

// Stopping marks the agent's message instead of answering it.
const isLastRequestStopped = computed(() => {
  const lastRequest = props.messages.findLast(
    message => message.message_type === 'user'
  );
  return lastRequest?.message.status === 'stopped';
});

// An approval card waits on the agent, not on Copilot, so the loader stays hidden until they decide.
const isCopilotWorking = computed(() => {
  const hasApprovalAwaitingDecision = props.messages.some(
    message =>
      message.message_type === 'assistant_approval' &&
      message.message.approval.status === APPROVAL_STATUS.AWAITING
  );
  return (
    props.messages.length > 0 &&
    !isLastMessageFromAssistant.value &&
    !hasApprovalAwaitingDecision &&
    !isLastRequestStopped.value
  );
});

// Only workflow steps save a run ID, so the old Copilot's steps keep the loader.
const hasLiveStep = (item, index) =>
  isCopilotWorking.value &&
  index === groupedMessages.value.length - 1 &&
  Boolean(item.messages.at(-1).message.run_id);

// Copilot answers one message at a time, so while it works the agent can stop it but not send another message. A new
// chat has no messages, so there is nothing to stop.
const isStoppable = computed(
  () => props.messages.length > 0 && isCopilotWorking.value
);

const showLoader = computed(() => {
  if (!isCopilotWorking.value) return false;
  const index = groupedMessages.value.length - 1;
  const item = groupedMessages.value[index];
  if (item.message_type === 'thinking_group') return !hasLiveStep(item, index);
  if (item.message_type === 'assistant_progress') {
    return item.message.progress.finished;
  }
  const { approval } = item.message;
  if (approval?.status === APPROVAL_STATUS.APPROVED) {
    return Boolean(approval.progress?.finished);
  }
  return true;
});

const { updateUISettings } = useUISettings();

const closeCopilotPanel = () => {
  updateUISettings({
    is_copilot_panel_open: false,
  });
  emit('close');
};

const showHistory = ref(false);
const handleSidebarAction = action => {
  if (action === 'new') {
    emit('reset');
    showHistory.value = false;
  } else if (action === 'history') {
    showHistory.value = !showHistory.value;
    if (showHistory.value) emit('openHistory');
  } else if (action === 'expand') {
    emit('toggleExpand');
  }
  // A click on a header button leaves the text selection where it was, often in the reply box, so a paste would land
  // there unless the input takes focus back.
  if (!showHistory.value) focusInput();
};

const hasMessages = computed(
  () => props.messages.length > 0 || props.actionItems.length > 0
);

const liveStep = computed(() => {
  if (!hasMessages.value) return null;
  const index = groupedMessages.value.length - 1;
  const item = groupedMessages.value[index];
  if (item.message_type !== 'thinking_group' || !hasLiveStep(item, index)) {
    return null;
  }
  return item.messages.at(-1).message;
});

// What Copilot is doing in the current turn, or null when the turn is over or waits on the agent.
const turnAvatarState = computed(() => {
  if (!hasMessages.value || !isCopilotWorking.value) return null;
  const step = liveStep.value;
  if (step) {
    if (step.status === 'failed') return 'error';
    const isSearch = SEARCH_STEP_PREFIXES.some(prefix =>
      step.function_name.startsWith(prefix)
    );
    return isSearch ? 'searching' : 'working';
  }
  // Without a live step, the loader shows while Copilot thinks. Otherwise a review or an approved action is running.
  return showLoader.value ? 'thinking' : 'working';
});

const reaction = ref(null);
const { start: startReaction } = useTimeoutFn(
  () => {
    reaction.value = null;
  },
  () => (reaction.value === 'error' ? ERROR_DURATION : HAPPY_DURATION),
  { immediate: false }
);
// A turn that ends with a reply shows the happy face for a moment, and one that ends with a failed reply shows the
// error face. Opening a past chat shows neither, even while a turn runs in the chat it leaves, because no turn ended.
watch(
  [turnAvatarState, () => props.selectedThreadId],
  ([state, threadId], [previousState, previousThreadId]) => {
    if (threadId !== previousThreadId) return;
    if (!previousState || state || !isLastMessageFromAssistant.value) return;

    const lastMessage = props.messages.at(-1).message;
    const hasFailed = lastMessage.status === 'failed';
    reaction.value = hasFailed ? 'error' : 'happy';
    startReaction();
    // Only a workflow turn saves its run ID on the answer.
    if (lastMessage.run_id) {
      useTrack(
        hasFailed
          ? COPILOT_EVENTS.WORKFLOW_TURN_FAILED
          : COPILOT_EVENTS.WORKFLOW_TURN_FINISHED
      );
    }
  }
);

const awakeAvatarState = computed(() => {
  if (turnAvatarState.value) return turnAvatarState.value;
  if (reaction.value) return reaction.value;
  return draft.value.trim() ? 'typing' : 'idle';
});

// Captain falls asleep after a while in idle. Any other state, focusing the input or clicking the avatar wakes it.
const isSleeping = ref(false);
const { start: startSleepTimer, stop: stopSleepTimer } = useTimeoutFn(
  () => {
    isSleeping.value = true;
  },
  SLEEP_AFTER,
  { immediate: false }
);
const wakeAvatar = () => {
  isSleeping.value = false;
  if (awakeAvatarState.value === 'idle') startSleepTimer();
  else stopSleepTimer();
};
watch(awakeAvatarState, wakeAvatar, { immediate: true });

const avatarState = computed(() =>
  isSleeping.value ? 'sleeping' : awakeAvatarState.value
);

// The dock takes over from the loader and the live step row, so it repeats their text.
const avatarStatus = computed(() => {
  if (liveStep.value) return liveStep.value.content;
  if (avatarState.value === 'thinking') return t('CAPTAIN.COPILOT.LOADER');
  return '';
});
const showAvatarDock = computed(() => showAvatar.value && hasMessages.value);

// Full screen opens with Captain putting on the headset. The empty state avatar plays it when it mounts in full screen,
// and switching to full screen replays it on whichever avatar is on screen.
const emptyStateAvatar = useTemplateRef('emptyStateAvatar');
const dockAvatar = useTemplateRef('dockAvatar');
// Neither avatar is on screen without the flag, without WebGL2, or before the chunk loads.
const shownAvatar = () => emptyStateAvatar.value ?? dockAvatar.value;
watch(
  () => props.isExpanded,
  isExpanded => {
    if (isExpanded) shownAvatar()?.enter();
  },
  { flush: 'post' }
);
// The typing face reads along with each keystroke.
const onDraftInput = () => shownAvatar()?.keyStroke();
// The panel already fills the screen below md, so the toggle only shows on wider screens.
const copilotButtons = computed(() => [
  {
    key: 'history',
    icon: 'i-lucide-history',
    tooltip: t('CAPTAIN.COPILOT.HISTORY'),
  },
  {
    key: 'new',
    icon: 'i-lucide-square-pen',
    tooltip: t('CAPTAIN.COPILOT.NEW_CHAT'),
  },
  ...(props.canExpand
    ? [
        {
          key: 'expand',
          icon: props.isExpanded
            ? 'i-lucide-minimize-2'
            : 'i-lucide-maximize-2',
          tooltip: props.isExpanded
            ? t('CAPTAIN.COPILOT.SHRINK')
            : t('CAPTAIN.COPILOT.EXPAND'),
          class: 'hidden md:inline-flex',
        },
      ]
    : []),
]);
const openThread = thread => {
  emit('selectThread', thread);
  showHistory.value = false;
};
// A chat selected from outside the panel, such as a starter prompt on the empty screen, replaces the history view.
watch(
  () => props.selectedThreadId,
  threadId => {
    if (threadId) showHistory.value = false;
  }
);
// The store refreshes the message list for every thread's update, so only a new last message in this chat counts.
// Watchers run before the DOM updates, so the position checked is the one the agent was reading.
watch(
  () => props.messages[props.messages.length - 1]?.id,
  () => {
    if (isFollowingChat()) scrollToBottom();
  }
);

// An opened chat starts at its latest message.
watch(
  () => [props.selectedThreadId, props.isLoadingSelectedThread],
  ([threadId, isLoading], [, wasLoading]) => {
    if (isLoading) return;
    scrollToBottom();
    // The input is hidden while a chat loads, which drops focus.
    if (wasLoading && threadId) focusInput();
  }
);
</script>

<template>
  <div
    class="flex flex-col h-full min-h-0 text-sm leading-6 tracking-tight w-full"
  >
    <SidebarActionsHeader
      class="!h-12 !bg-transparent [&_button]:!text-n-blue-11"
      :title="$t('CAPTAIN.COPILOT.TITLE')"
      :buttons="copilotButtons"
      @click="handleSidebarAction"
      @close="closeCopilotPanel"
    >
      <template #titleBadge>
        <Label :label="t('GENERAL.BETA')" color="blue" compact />
      </template>
    </SidebarActionsHeader>
    <div v-if="showHistory" class="flex-1 overflow-y-auto px-3 py-3">
      <div class="w-full max-w-3xl mx-auto">
        <div class="mb-3 flex items-center justify-between">
          <h3 class="text-sm font-medium text-n-slate-12">
            {{ t('CAPTAIN.COPILOT.HISTORY') }}
          </h3>
          <button
            type="button"
            class="text-xs text-n-blue-11 hover:underline"
            @click="handleSidebarAction('new')"
          >
            {{ t('CAPTAIN.COPILOT.NEW_CHAT') }}
          </button>
        </div>
        <p
          v-if="isLoadingThreads && !threads.length"
          role="status"
          class="text-xs text-n-slate-11"
        >
          {{ t('CAPTAIN.COPILOT.LOADING_HISTORY') }}
        </p>
        <p v-else-if="!threads.length" class="text-xs text-n-slate-11">
          {{ t('CAPTAIN.COPILOT.NO_HISTORY') }}
        </p>
        <button
          v-for="thread in threads"
          :key="thread.id"
          type="button"
          class="mb-1 w-full rounded-lg px-3 py-2 text-start hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-blue-11"
          :class="{ 'bg-n-alpha-2': thread.id === selectedThreadId }"
          @click="openThread(thread)"
        >
          <span class="block truncate text-sm text-n-slate-12">
            {{ thread.title }}
          </span>
        </button>
        <button
          v-if="hasMoreThreads"
          type="button"
          class="mt-2 w-full rounded-lg px-3 py-2 text-xs text-n-blue-11 hover:bg-n-alpha-2 disabled:cursor-wait disabled:opacity-60"
          :disabled="isLoadingThreads"
          @click="emit('loadMoreThreads')"
        >
          {{ t('CAPTAIN.COPILOT.LOAD_MORE') }}
        </button>
      </div>
    </div>
    <div
      v-else
      ref="chatContainer"
      class="flex-1 min-h-0 flex px-4 py-4 overflow-y-auto no-scrollbar items-start"
      @scroll="updateScrollPosition"
    >
      <p
        v-if="isLoadingSelectedThread"
        role="status"
        class="w-full max-w-3xl mx-auto text-n-slate-11"
      >
        {{ t('CAPTAIN.COPILOT.LOADING_CHAT') }}
      </p>
      <div
        v-else-if="hasMessages"
        ref="chatContent"
        class="space-y-6 flex-1 flex flex-col w-full max-w-3xl mx-auto"
      >
        <template
          v-for="(item, index) in groupedMessages"
          :key="`${item.message_type}-${item.id}`"
        >
          <CopilotAgentMessage
            v-if="item.message_type === 'user'"
            :message="item.message"
          />
          <CopilotAssistantMessage
            v-else-if="item.message_type === 'assistant'"
            :message="item.message"
            :is-last-message="index === groupedMessages.length - 1"
            :can-use-reply="canUseReply"
          />
          <CopilotActionCard
            v-else-if="item.message_type === 'action_item'"
            :item="item"
            :labels="actionLabels"
            :agents="actionAgents"
            :teams="actionTeams"
            @approve="emit('approveAction', $event)"
            @reject="emit('rejectAction', $event)"
            @edit="emit('editAction', $event)"
          />
          <CopilotApprovalMessage
            v-else-if="item.message_type === 'assistant_approval'"
            :message="item.message"
          />
          <CopilotReviewProgress
            v-else-if="item.message_type === 'assistant_progress'"
            :progress="item.message.progress"
          />
          <CopilotThinkingGroup
            v-else
            :messages="item.messages"
            :is-active="hasLiveStep(item, index) && !showAvatarDock"
          />
        </template>

        <CopilotLoader v-if="showLoader && !showAvatarDock" />
      </div>
      <CopilotEmptyState
        v-else
        class="max-w-3xl mx-auto"
        :can-suggest-reply="canSuggestReply"
        @use-suggestion="sendSuggestion"
      >
        <template v-if="showAvatar" #logo>
          <CopilotAvatar
            ref="emptyStateAvatar"
            :state="avatarState"
            :size="EMPTY_STATE_AVATAR_SIZE"
            :entrance="isExpanded"
            :label="t('CAPTAIN.COPILOT.AVATAR_LABEL')"
            @unsupported="isAvatarSupported = false"
            @poke="wakeAvatar"
          />
        </template>
      </CopilotEmptyState>
    </div>

    <div v-show="!showHistory" class="relative shrink-0 mx-4 mt-px mb-2">
      <Transition
        enter-active-class="transition duration-150 motion-reduce:transition-none"
        leave-active-class="transition duration-150 motion-reduce:transition-none"
        enter-from-class="opacity-0 translate-y-2"
        leave-to-class="opacity-0 translate-y-2"
      >
        <div
          v-if="hasMessages && !isLoadingSelectedThread && !isNearBottom"
          class="absolute -top-14 inset-x-0 mx-auto w-fit z-10 max-md:-top-12"
        >
          <Button
            intent="secondary"
            icon="i-lucide-arrow-down"
            class="!rounded-full !size-10 !bg-n-solid-1 hover:enabled:!bg-n-solid-1 text-n-slate-12 shadow-md hover:shadow-lg ring-1 ring-n-weak focus-visible:ring-2 focus-visible:ring-n-brand"
            :aria-label="t('CAPTAIN.COPILOT.JUMP_TO_LATEST')"
            @click="scrollToBottom"
          />
        </div>
      </Transition>
      <div
        v-if="showAvatarDock"
        class="flex items-center gap-3 w-full max-w-3xl mx-auto mb-2 px-1"
      >
        <CopilotAvatar
          ref="dockAvatar"
          :state="avatarState"
          :size="DOCK_AVATAR_SIZE"
          :label="t('CAPTAIN.COPILOT.AVATAR_LABEL')"
          @unsupported="isAvatarSupported = false"
          @poke="wakeAvatar"
        />
        <span role="status" class="min-w-0 truncate text-sm text-n-slate-11">
          {{ avatarStatus }}
        </span>
      </div>

      <div
        class="flex items-center gap-2 justify-between w-full max-w-3xl mx-auto mb-1"
      >
        <ToggleCopilotAssistant
          v-if="assistants.length > 1 && !selectedThreadId"
          :assistants="assistants"
          :active-assistant="activeAssistant"
          @set-assistant="$event => emit('setAssistant', $event)"
        />
        <div v-else />
      </div>
      <CopilotInput
        v-show="!isLoadingSelectedThread"
        ref="copilotInput"
        v-model="draft"
        class="mb-1 w-full max-w-3xl mx-auto"
        :on-send="sendMessage"
        :is-working="isStoppable"
        :on-stop="onStop"
        @focusin="wakeAvatar"
        @input="onDraftInput"
      />
      <p
        class="w-full max-w-3xl mx-auto mb-0 text-center text-xs text-n-slate-10"
      >
        {{
          [
            $t('CAPTAIN.COPILOT.DISCLAIMER'),
            remaining === null
              ? ''
              : remaining < 0
                ? $t('CAPTAIN.COPILOT.CREDITS_UNLIMITED')
                : $t('CAPTAIN.COPILOT.CREDITS_REMAINING', { count: remaining }),
          ]
            .filter(Boolean)
            .join(' · ')
        }}
      </p>
    </div>
  </div>
</template>
