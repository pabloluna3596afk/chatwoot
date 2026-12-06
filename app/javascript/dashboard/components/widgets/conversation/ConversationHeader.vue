<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useRoute } from 'vue-router';
import { useStore } from 'vuex';
import {
  breakpointsTailwind,
  useBreakpoints,
  useElementSize,
} from '@vueuse/core';
import BackButton from '../BackButton.vue';
import MoreActions from './MoreActions.vue';
import Avatar from 'next/avatar/Avatar.vue';
import SLACardLabel from './components/SLACardLabel.vue';
import ConversationCallButton from './ConversationCallButton.vue';
import ChannelIcon from 'dashboard/components-next/icon/ChannelIcon.vue';
import wootConstants from 'dashboard/constants/globals';
import { conversationListPageURL } from 'dashboard/helper/URLHelper';
import { snoozedReopenTime } from 'dashboard/helper/snoozeHelpers';
import { useInbox } from 'dashboard/composables/useInbox';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useI18n } from 'vue-i18n';
import CampaignCardBadge from 'dashboard/components-next/Conversation/ConversationCard/CampaignCardBadge.vue';
import ActivityButton from 'dashboard/components-next/BackgroundTasks/ActivityButton.vue';

const props = defineProps({
  chat: {
    type: Object,
    default: () => ({}),
  },
  showBackButton: {
    type: Boolean,
    default: false,
  },
});

const { t } = useI18n();
const store = useStore();
const route = useRoute();
const { uiSettings, updateUISettings } = useUISettings();
const isMobile = useBreakpoints(breakpointsTailwind).smaller('md');
const conversationHeader = ref(null);
const headerActions = ref(null);
const compactAssignee = ref(false);
const hideBackLabel = ref(false);
const hideResolveButton = ref(false);
const { width } = useElementSize(conversationHeader);
let resizeObserver;
let mutationObserver;
let measureFrame = 0;
const { isAWebWidgetInbox, inbox } = useInbox();

const currentChat = computed(() => store.getters.getSelectedChat);
const accountId = computed(() => store.getters.getCurrentAccountId);

const chatMetadata = computed(() => props.chat.meta);

const backButtonUrl = computed(() => {
  const {
    params: { inbox_id: inboxId, label, teamId, id: customViewId },
    name,
  } = route;

  const conversationTypeMap = {
    conversation_through_mentions: 'mention',
    conversation_through_participating: 'participating',
    conversation_through_unattended: 'unattended',
    conversation_through_ai: 'captain',
  };
  return conversationListPageURL({
    accountId: accountId.value,
    inboxId,
    label,
    teamId,
    conversationType: conversationTypeMap[name],
    customViewId,
  });
});

const isHMACVerified = computed(() => {
  if (!isAWebWidgetInbox.value) {
    return true;
  }
  return chatMetadata.value.hmac_verified;
});

const currentContact = computed(() =>
  store.getters['contacts/getContact'](props.chat.meta.sender.id)
);

const isSnoozed = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.SNOOZED
);

const snoozedDisplayText = computed(() => {
  const { snoozed_until: snoozedUntil } = currentChat.value;
  if (snoozedUntil) {
    return `${t('CONVERSATION.HEADER.SNOOZED_UNTIL')} ${snoozedReopenTime(snoozedUntil)}`;
  }
  return t('CONVERSATION.HEADER.SNOOZED_UNTIL_NEXT_REPLY');
});

const hasSlaPolicyId = computed(() => props.chat?.sla_policy_id);

const campaignMeta = computed(() => props.chat?.meta?.campaign);

const channelInbox = computed(() => {
  const current = inbox.value;
  if (!current) return null;
  return current.channelType || current.channel_type ? current : null;
});

const scheduleHeaderMeasure = () => {
  cancelAnimationFrame(measureFrame);
  measureFrame = requestAnimationFrame(() => {
    const header = conversationHeader.value;
    const actions = headerActions.value;
    if (!header || !actions) return;

    const selector = actions.querySelector(
      '[data-testid="assignee-selector-root"]'
    );
    const expandedSelectorMeasure = actions.querySelector(
      '.assignee-expanded-measure'
    );
    const backMeasure = header.querySelector('[data-back-label-measure]');
    const back = backMeasure?.parentElement;
    const contactButton = header.querySelector('[data-contact-header-trigger]');
    const contactText = header.querySelector('[data-contact-header-text]');
    const contactName = header.querySelector('[data-contact-header-name]');
    const contactNameMeasure = header.querySelector(
      '[data-contact-header-name-measure]'
    );
    const headerStyle = getComputedStyle(header);
    const contentWidth =
      header.clientWidth -
      parseFloat(headerStyle.paddingLeft) -
      parseFloat(headerStyle.paddingRight);
    const assigned = !!currentChat.value?.meta?.assignee?.id;
    const rem = parseFloat(getComputedStyle(document.documentElement).fontSize);
    const compactSelectorWidth = rem * 2;
    const expandedSelectorWidth =
      expandedSelectorMeasure?.getBoundingClientRect().width || 0;
    const mobileSelectorWidth = assigned
      ? expandedSelectorWidth
      : compactSelectorWidth;
    const naturalSelectorWidth = isMobile.value
      ? mobileSelectorWidth
      : Math.min(expandedSelectorWidth, rem * 10);
    const visibleWidth = element => {
      if (!element || getComputedStyle(element).display === 'none') return 0;
      return element.getBoundingClientRect().width;
    };
    const actionChildren = [...actions.children];
    const moreActions = selector?.closest('.actions--container');
    const resolveActions = actions.querySelector('.resolve-actions');
    const resolveButton = actions.querySelector(
      '[data-resolve-button-measure]'
    );
    const resolveWidth = resolveButton?.getBoundingClientRect().width || 0;
    const moreChildren = moreActions
      ? [...moreActions.children].filter(
          element => !selector || !element.contains(selector)
        )
      : [];
    const actionGap = parseFloat(getComputedStyle(actions).columnGap) || 0;
    const moreGap = moreActions
      ? parseFloat(getComputedStyle(moreActions).columnGap) || 0
      : 0;
    const displayedActions = actionChildren.filter(
      element => getComputedStyle(element).display !== 'none'
    );
    const displayedMoreChildren = moreChildren.filter(
      child => getComputedStyle(child).display !== 'none'
    );
    const selectorVisible =
      !!selector && getComputedStyle(selector).display !== 'none';
    const internalItems =
      displayedMoreChildren.length + Number(selectorVisible);
    const fixedActionsWidth =
      displayedActions.reduce(
        (total, element) =>
          total + (element === moreActions ? 0 : visibleWidth(element)),
        0
      ) +
      displayedMoreChildren.reduce(
        (total, element) =>
          total +
          (element === resolveActions && resolveButton
            ? 0
            : visibleWidth(element)),
        0
      ) +
      Math.max(0, internalItems - 1) * moreGap +
      Math.max(0, displayedActions.length - 1) * actionGap;
    const contactAvatar = contactButton?.firstElementChild;
    const textStyle = contactText && getComputedStyle(contactText);
    const nameStyle = contactName && getComputedStyle(contactName);
    const hmac = contactName?.parentElement.querySelector(
      ':scope > :not([data-contact-header-name]):not([data-contact-header-name-measure])'
    );
    const nameMinWidth = nameStyle ? parseFloat(nameStyle.minWidth) || 0 : 0;
    const naturalContactNameWidth =
      contactNameMeasure?.getBoundingClientRect().width || 0;
    const hmacWidth = visibleWidth(hmac);
    const nameRow = contactText?.querySelector('[data-contact-name-row]');
    const contactGap = nameRow
      ? parseFloat(getComputedStyle(nameRow).columnGap) || 0
      : 0;
    const contactTextMinWidth =
      nameMinWidth + hmacWidth + (hmacWidth ? contactGap : 0);
    const contactMinWidth =
      visibleWidth(contactAvatar) +
      (textStyle
        ? parseFloat(textStyle.marginInlineStart || textStyle.marginLeft) || 0
        : 0) +
      contactTextMinWidth;
    const naturalContactWidth =
      contactMinWidth - nameMinWidth + naturalContactNameWidth;
    const backIcon = back?.querySelector('i');
    const backIconRect = backIcon?.getBoundingClientRect();
    const backArrowWidth = backIconRect
      ? Math.max(
          2 * parseFloat(getComputedStyle(document.documentElement).fontSize),
          backIconRect.width +
            (parseFloat(getComputedStyle(backIcon).marginInlineStart) || 0)
        )
      : visibleWidth(back);
    const labelWidth = backMeasure?.getBoundingClientRect().width || 0;
    const backFullWidth = backArrowWidth + labelWidth;
    const backMargin = back
      ? parseFloat(getComputedStyle(back).marginInlineEnd) || 0
      : 0;
    const innerGap = parseFloat(headerStyle.columnGap) || 0;
    const fits = (selectorWidth, contactWidth, backLabel, resolve = true) => {
      const backWidth =
        (backLabel ? backFullWidth : backArrowWidth) + backMargin;
      return (
        contentWidth >=
        fixedActionsWidth +
          selectorWidth +
          innerGap +
          contactWidth +
          backWidth +
          (resolve ? resolveWidth : 0)
      );
    };
    // Always compare natural candidates, independent of the currently rendered choice.
    const naturalBackLabelFits = fits(
      naturalSelectorWidth,
      Math.max(contactMinWidth, naturalContactWidth),
      true
    );
    const options = [
      { compact: false, selectorWidth: naturalSelectorWidth, resolve: true },
      { compact: true, selectorWidth: compactSelectorWidth, resolve: true },
      { compact: true, selectorWidth: compactSelectorWidth, resolve: false },
    ];
    const chosen =
      options.find(option =>
        fits(
          option.selectorWidth,
          contactMinWidth,
          naturalBackLabelFits,
          option.resolve
        )
      ) || options[options.length - 1];
    compactAssignee.value = chosen.compact || (isMobile.value && !assigned);
    hideBackLabel.value = !naturalBackLabelFits;
    hideResolveButton.value = !chosen.resolve;
  });
};

const toggleContactSidebar = () => {
  const isContactSidebarOpen = uiSettings.value.is_contact_sidebar_open;
  updateUISettings({
    is_contact_sidebar_open: !isContactSidebarOpen,
  });
};
onMounted(() => {
  resizeObserver = new ResizeObserver(scheduleHeaderMeasure);
  if (conversationHeader.value)
    resizeObserver.observe(conversationHeader.value);
  const observeStableWidths = () => {
    if (!headerActions.value) return;
    const selector = headerActions.value.querySelector(
      '[data-testid="assignee-selector-root"]'
    );
    [...headerActions.value.children].forEach(element => {
      if (element.matches('.actions--container')) {
        [...element.children].forEach(child => {
          if (child.matches('.resolve-actions')) {
            const button = child.querySelector('button');
            if (button) resizeObserver.observe(button);
          } else if (!selector || !child.contains(selector)) {
            resizeObserver.observe(child);
          }
        });
      } else resizeObserver.observe(element);
    });
    const expandedMeasure = headerActions.value.querySelector(
      '.assignee-expanded-measure'
    );
    if (expandedMeasure) resizeObserver.observe(expandedMeasure);
    const backLabel = conversationHeader.value?.querySelector(
      '[data-back-label-measure]'
    );
    if (backLabel) resizeObserver.observe(backLabel);
  };
  observeStableWidths();
  mutationObserver = new MutationObserver(() => {
    observeStableWidths();
    scheduleHeaderMeasure();
  });
  if (headerActions.value)
    mutationObserver.observe(headerActions.value, {
      childList: true,
      subtree: true,
    });
  document.fonts.ready.then(scheduleHeaderMeasure);
  scheduleHeaderMeasure();
});

watch(
  [
    width,
    isMobile,
    () => currentContact.value?.name,
    () => currentChat.value?.meta?.assignee?.id,
    () => currentChat.value?.meta?.assignee?.name,
    () => currentChat.value?.status,
    () => currentChat.value?.sla_policy_id,
    () => currentChat.value?.meta?.campaign?.id,
    () => currentChat.value?.meta?.campaign?.title,
    () => currentChat.value?.meta?.hmac_verified,
    () => isHMACVerified.value,
    () => currentChat.value?.snoozed_until,
    () => inbox.value?.name,
    () => hasSlaPolicyId.value,
    () => campaignMeta.value?.title,
    () => props.showBackButton,
  ],
  scheduleHeaderMeasure
);

onBeforeUnmount(() => {
  resizeObserver?.disconnect();
  mutationObserver?.disconnect();
  cancelAnimationFrame(measureFrame);
});
</script>

<template>
  <div
    ref="conversationHeader"
    class="flex flex-row gap-2 items-center justify-between shrink-0 w-full min-w-0 px-3 py-2 h-12"
  >
    <div class="flex items-center justify-start max-w-full min-w-0 flex-1">
      <BackButton
        :back-url="backButtonUrl"
        icon="i-lucide-arrow-left"
        measure-label
        large-icon
        :hide-label="hideBackLabel"
        :aria-label="t('GENERAL_SETTINGS.BACK')"
        class="me-2 shrink-0"
      />
      <button
        type="button"
        data-contact-header-trigger
        class="flex items-center min-w-[8.5rem] max-w-full p-0 border-0 bg-transparent cursor-pointer rounded-lg text-start hover:bg-n-alpha-2"
        @click="toggleContactSidebar"
      >
        <Avatar
          :name="currentContact.name"
          :src="currentContact.thumbnail"
          :size="32"
          :status="currentContact.availability_status"
          class="shrink-0"
          rounded-full
          hide-offline-status
        />
        <div
          data-contact-header-text
          class="flex flex-col items-start min-w-[6rem] ms-2 overflow-hidden"
        >
          <div
            data-contact-name-row
            class="flex flex-row items-center max-w-full gap-1.5 p-0 m-0 min-w-0"
          >
            <span
              data-contact-header-name
              class="min-w-[6rem] text-sm font-medium truncate leading-tight text-n-slate-12"
            >
              {{ currentContact.name }}
            </span>
            <span
              aria-hidden="true"
              data-contact-header-name-measure
              class="absolute -left-[10000px] invisible whitespace-nowrap pointer-events-none text-sm font-medium leading-tight"
            >
              {{ currentContact.name }}
            </span>
            <fluent-icon
              v-if="!isHMACVerified"
              v-tooltip="$t('CONVERSATION.UNVERIFIED_SESSION')"
              size="14"
              class="text-n-amber-10 my-0 mx-0 min-w-[14px] flex-shrink-0"
              icon="warning"
            />
          </div>

          <div
            class="flex items-center gap-1 overflow-hidden text-xs conversation--header--actions text-n-slate-11 text-ellipsis whitespace-nowrap"
          >
            <div
              v-if="channelInbox"
              class="flex items-center gap-1 min-w-0 truncate"
            >
              <ChannelIcon
                :inbox="channelInbox"
                use-brand-icon
                class="size-3.5 flex-shrink-0"
              />
              <span class="truncate text-label-small text-n-slate-11">
                {{ channelInbox.name }}
              </span>
            </div>
            <span v-if="isSnoozed">•</span>
            <span v-if="isSnoozed" class="font-medium text-n-amber-10">
              {{ snoozedDisplayText }}
            </span>
          </div>
        </div>
      </button>
    </div>
    <div
      ref="headerActions"
      class="flex flex-row items-center justify-end flex-shrink-0 gap-2 w-auto header-actions-wrap"
    >
      <ActivityButton trigger-only />
      <SLACardLabel
        v-if="hasSlaPolicyId"
        :chat="chat"
        show-extended-info
        :parent-width="width"
        class="hidden md:flex"
      />
      <CampaignCardBadge
        v-if="campaignMeta?.title"
        :title="campaignMeta.title"
        :display-id="campaignMeta.id"
        :color="campaignMeta.color"
      />
      <ConversationCallButton :inbox="inbox" :chat="currentChat" />
      <MoreActions
        :conversation-id="currentChat.id"
        :mobile="isMobile"
        :compact-assignee="compactAssignee"
        :hide-resolve-button="hideResolveButton"
      />
    </div>
  </div>
</template>
