<script setup>
import { nextTick, computed, onUnmounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useMapGetter } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import DateField from 'next/date-field/DateField.vue';
import TimeField from 'next/time-field/TimeField.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import Checkbox from 'dashboard/components-next/checkbox/Checkbox.vue';
import InvitationEditor from 'dashboard/components-next/calendar/InvitationEditor.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import WhatsAppBubble from 'dashboard/components-next/whatsapp/WhatsAppBubble.vue';
import { bubbleFromTemplate } from 'dashboard/components-next/whatsapp/bubbleFromTemplate';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import googleMeetIcon from 'dashboard/assets/images/integrations/google-meet.svg';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import {
  calendarEventStyle,
  isCancelledEvent,
} from 'dashboard/helper/appointmentStatus';
import TagInput from 'dashboard/components-next/taginput/TagInput.vue';
import ContactAPI from 'dashboard/api/contacts';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import { useCalendarTime } from 'dashboard/composables/useCalendarTime';
import { SLOT_MINUTES, addMinutesToTime } from 'dashboard/helper/calendarTime';

import {
  invitationValues,
  renderInvitationHtml,
  unknownTokens,
  MAX_INVITATION_LENGTH,
} from 'dashboard/helper/invitationText';
import {
  calendarDisplayName,
  connectionDisplayName,
} from 'dashboard/helper/calendarLabels';

const props = defineProps({
  connections: {
    type: Array,
    default: () => [],
  },
});

const emit = defineEmits(['saved']);
const invitationEditorRef = ref(null);
const viewing = ref(false);
const newConversation = ref(false);

const { timezone, dateAndTimeParts, rangeFromStartEnd } = useCalendarTime();

const { t, locale } = useI18n();
const currentUser = useMapGetter('getCurrentUser');
const { currentAccount } = useAccount();
const calendarRequest = useAbortableRequest();
const contactRequest = useAbortableRequest();
const conversationRequest = useAbortableRequest();
const invitationRequest = useAbortableRequest();
const templateRequest = useAbortableRequest();
const confirmationTemplate = ref(null);
const noticeMode = ref('template');
const previewMode = ref('template');
const noticeAvailable = ref(false);
const noticeUnavailableReason = ref('');
const templateError = ref(false);
const messagePreviewRef = ref(null);
const lockRequest = useAbortableRequest();
const calendars = ref([]);
const calendarChoices = ref([]);
const calendarChoiceErrors = ref([]);
const calendarLoadFailed = ref(false);
const loadingCalendars = calendarRequest.isPending;
const isOpen = ref(false);

const dialogRef = ref(null);
const saving = ref(false);
const deleting = ref(false);
const confirmingDelete = ref(false);
const cancelDialogRef = ref(null);
const cancellationLockHeld = ref(false);
const deleteNote = ref('');
const readOnly = ref(false);
const lockHolder = ref('');
const isCreate = ref(true);
const eventId = ref(null);
const etag = ref('');
const connectionId = ref('');
const calendarId = ref('');
const summary = ref('');
const appointmentStatus = ref('confirmed');
const statusOptions = computed(() =>
  [
    'confirmed',
    'pending_confirmation',
    ...(appointmentStatus.value === 'none' ? ['none'] : []),
    'cancelled',
  ].map(value => ({
    value,
    label: t(`SIDEBAR.CALENDAR_PAGE.STATUS.${value.toUpperCase()}`),
  }))
);
const date = ref('');
const time = ref('09:00');
const endTime = ref('09:30');
const tabIndex = ref(0);
const includeMeet = ref(false);
const sendGoogleInvitation = ref(false);
const sendWhatsappTemplate = ref(false);
const contactId = ref(null);
const contactLabel = ref('');
const contactQuery = ref('');
const contactResults = ref([]);
const focusContactSearch = ref(false);
const conversationId = ref('');
const bookingSource = ref('manual');
const googleInvitationStatus = ref('');
const googleInvitationColor = computed(() => {
  if (googleInvitationStatus.value === 'accepted')
    return 'bg-n-teal-3 text-n-teal-11';
  if (googleInvitationStatus.value === 'declined')
    return 'bg-n-ruby-3 text-n-ruby-11';
  return 'bg-n-amber-3 text-n-amber-11';
});
const isDeleted = ref(false);
const activities = ref([]);
const existingMeet = ref(false);
const contactEmail = ref('');
const contactPhone = ref(null);
const inviteEmail = ref('');
const saveEmailOnContact = ref(true);
// The invitation the customer reads: the account's text (settings) unless this appointment has its own. `invitationOwn`
// is set once the agent writes one (or the appointment already had it): only then is it sent with the appointment.
const invitationAccount = ref({ template: '', location: '' });
const invitationLoadFailed = ref(false);
const invitationText = ref('');
const showInvitationPreview = ref(false);
const invitationExpanded = ref(false);
const invitationOwn = ref(false);
const invitationSaved = ref(false);
const meetLink = ref('');
let heartbeatTimer = null;

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

const resolveConversationId = (event, defaults) => {
  if (event?.conversation?.id) return String(event.conversation.id);
  if (defaults.conversationId) return String(defaults.conversationId);
  return '';
};

const calendarOptions = computed(() =>
  calendarChoices.value.map(item => ({
    value: `${item.connection.id}:${item.id}`,
    label: `${calendarDisplayName(item, t)} · ${item.connection.email || connectionDisplayName(item.connection, t)}`,
    group: String(item.connection.id),
  }))
);
const calendarGroups = computed(() =>
  props.connections.map(item => ({
    key: String(item.id),
    label: connectionDisplayName(item, t),
    emptyState: calendarChoiceErrors.value.includes(String(item.id))
      ? t('SIDEBAR.CALENDAR_PAGE.MODAL.CALENDAR_LOAD_ERROR')
      : '',
  }))
);
const selectedChoice = computed(
  () => `${connectionId.value}:${calendarId.value}`
);
const calendarLabel = computed(
  () =>
    calendarOptions.value.find(item => item.value === selectedChoice.value)
      ?.label || calendarId.value
);
const selectCalendar = value => {
  const choice = calendarChoices.value.find(
    item => `${item.connection.id}:${item.id}` === value
  );
  if (!choice) return;
  connectionId.value = String(choice.connection.id);
  calendarId.value = choice.id;
};

const loadCalendars = async () => {
  calendarRequest.abort();
  calendars.value = [];
  calendarLoadFailed.value = false;
  if (!isOpen.value || !connectionId.value) return;
  const pickerConnections = isCreate.value
    ? props.connections
    : [
        {
          ...props.connections.find(
            item => String(item.id) === connectionId.value
          ),
          id: connectionId.value,
        },
      ];
  try {
    const responses = await calendarRequest.run(signal =>
      Promise.allSettled(
        pickerConnections.map(async connection => {
          const { data } = await CalendarAPI.getCalendars(
            String(connection.id),
            { signal }
          );
          return (data.payload || [])
            .filter(item => item.enabled !== false)
            .map(item => ({ ...item, connection }));
        })
      )
    );
    if (!responses) return;
    calendarChoiceErrors.value = pickerConnections
      .filter((item, index) => responses[index].status === 'rejected')
      .map(item => String(item.id));
    const activeResponse =
      responses[
        pickerConnections.findIndex(
          item => String(item.id) === connectionId.value
        )
      ];
    if (activeResponse.status === 'rejected') throw activeResponse.reason;
    calendarChoices.value = responses
      .filter(response => response.status === 'fulfilled')
      .flatMap(response => response.value);
    calendars.value = calendarChoices.value
      .filter(item => String(item.connection.id) === connectionId.value)
      .map(({ connection, ...item }) => item);
    if (
      isCreate.value &&
      !calendars.value.some(item => item.id === calendarId.value)
    ) {
      calendarId.value = calendars.value[0]?.id || '';
    }
  } catch {
    calendarLoadFailed.value = true;
  }
};

const cancelSearches = () => {
  contactRequest.abort();
  conversationRequest.abort();
  contactResults.value = [];
};

watch(
  connectionId,
  () => {
    cancelSearches();
    if (isCreate.value) calendarId.value = '';
    loadCalendars();
  },
  { flush: 'sync' }
);

const endContext = () => {
  isOpen.value = false;
  calendarRequest.abort();
  invitationRequest.abort();
  templateRequest.abort();
  showInvitationPreview.value = false;
  invitationExpanded.value = false;
  lockRequest.abort();
  cancelSearches();
};

const modalTabs = computed(() => [
  { label: t('SIDEBAR.CALENDAR_PAGE.MODAL.TAB_EVENT'), value: 'event' },
  {
    label: t('SIDEBAR.CALENDAR_PAGE.MODAL.TAB_ACTIVITY'),
    value: 'activity',
    count: activities.value.length,
  },
]);

const showEventTab = computed(() => isCreate.value || tabIndex.value === 0);

const hasContactEmail = computed(() => Boolean(contactEmail.value));

const attendeeEmail = computed(() => {
  if (contactEmail.value) return contactEmail.value;
  const typed = inviteEmail.value.trim();
  return EMAIL_PATTERN.test(typed) ? typed : '';
});

const title = computed(() =>
  isCreate.value
    ? t('SIDEBAR.CALENDAR_PAGE.MODAL.CREATE_TITLE')
    : t(
        viewing.value
          ? 'CALENDAR_INVITATION.MODAL.VIEW_TITLE'
          : 'SIDEBAR.CALENDAR_PAGE.MODAL.EDIT_TITLE'
      )
);

const activityLabel = item => {
  const name = item.user?.name || t('SIDEBAR.CALENDAR_PAGE.MODAL.SYSTEM');
  return t(`SIDEBAR.CALENDAR_PAGE.MODAL.ACTIVITY.${item.action}`, { name });
};

const activityStamp = value => {
  if (!value) return '';
  return new Date(value).toLocaleString(locale.value, {
    timeZone: timezone.value,
    hourCycle: 'h23',
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
};

const activityChange = item => {
  if (item.details?.note) return item.details.note;
  const changes = [];
  const times = item.details?.start_at;
  if (Array.isArray(times) && times.length === 2) {
    changes.push(
      t('SIDEBAR.CALENDAR_PAGE.MODAL.TIME_CHANGED', {
        from: activityStamp(times[0]),
        to: activityStamp(times[1]),
      })
    );
  }
  const statuses = item.details?.appointment_status;
  if (Array.isArray(statuses)) {
    changes.push(
      t('SIDEBAR.CALENDAR_PAGE.MODAL.STATUS_CHANGED', {
        from: t(`SIDEBAR.CALENDAR_PAGE.STATUS.${statuses[0].toUpperCase()}`),
        to: t(`SIDEBAR.CALENDAR_PAGE.STATUS.${statuses[1].toUpperCase()}`),
      })
    );
  }
  return changes.join(' \u00b7 ');
};

const activityIcon = action =>
  ({
    created: 'i-lucide-plus',
    updated: 'i-lucide-pencil',
    deleted: 'i-lucide-trash-2',
    moved_in_google: 'i-lucide-calendar',
  })[action] || 'i-lucide-dot';

const activityColor = action =>
  ({
    created: 'bg-n-teal-3 text-n-teal-11',
    moved_in_google: 'bg-n-iris-3 text-n-iris-11',
    deleted: 'bg-n-ruby-3 text-n-ruby-11',
    updated: 'bg-n-slate-3 text-n-slate-11',
  })[action] || 'bg-n-slate-3 text-n-slate-11';

const originalRange = ref({});
const originalEvent = ref(null);
const noticeContactId = computed(() =>
  confirmingDelete.value ? originalEvent.value?.contact?.id : contactId.value
);
const noticeContactPhone = computed(() =>
  confirmingDelete.value
    ? originalEvent.value?.contact?.phone_number
    : contactPhone.value
);
const currentRange = computed(() =>
  rangeFromStartEnd(date.value, time.value, endTime.value, originalRange.value)
);
const timeChanged = computed(
  () =>
    !isCreate.value &&
    Boolean(originalRange.value.start && currentRange.value.start) &&
    (new Date(currentRange.value.start).getTime() !==
      new Date(originalRange.value.start).getTime() ||
      new Date(currentRange.value.end).getTime() !==
        new Date(originalRange.value.end).getTime())
);
const googleInvitationEnabled = computed(
  () => !isCreate.value || sendGoogleInvitation.value
);
watch(googleInvitationEnabled, active => {
  if (!active) includeMeet.value = false;
});
const effectiveAppointmentStatus = computed(() => {
  if (isCreate.value) {
    return sendWhatsappTemplate.value ||
      (sendGoogleInvitation.value && attendeeEmail.value)
      ? 'pending_confirmation'
      : 'confirmed';
  }
  return appointmentStatus.value;
});
const creationStatusLabel = computed(() =>
  effectiveAppointmentStatus.value === 'confirmed'
    ? t('CALENDAR_INVITATION.MODAL.CREATED_CONFIRMED')
    : t('CALENDAR_INVITATION.MODAL.CREATED_PENDING')
);
const selectedAppointmentStatus = computed(() =>
  confirmingDelete.value || isDeleted.value
    ? 'cancelled'
    : effectiveAppointmentStatus.value
);
const invalidRange = computed(() =>
  Boolean(
    date.value &&
      time.value &&
      endTime.value &&
      (!currentRange.value.start ||
        !currentRange.value.end ||
        new Date(currentRange.value.end) <= new Date(currentRange.value.start))
  )
);

const onTabChanged = tab => {
  tabIndex.value = modalTabs.value.findIndex(item => item.value === tab.value);
};

const onStartTimeInput = value => {
  time.value = value;
  if (!endTime.value || endTime.value <= value) {
    endTime.value = addMinutesToTime(value, SLOT_MINUTES);
  }
};

const confirmDisabled = computed(
  () =>
    viewing.value ||
    readOnly.value ||
    loadingCalendars.value ||
    templateRequest.isPending.value ||
    calendarLoadFailed.value ||
    saving.value ||
    (invitationOwn.value &&
      (unknownTokens(invitationText.value).length > 0 ||
        invitationText.value.length > MAX_INVITATION_LENGTH)) ||
    !summary.value.trim() ||
    !connectionId.value ||
    !calendarId.value ||
    !date.value ||
    !time.value ||
    !endTime.value ||
    invalidRange.value
);

const invitationShown = computed(() =>
  invitationOwn.value ? invitationText.value : invitationAccount.value.template
);
const invitationPreview = computed(() =>
  renderInvitationHtml(
    invitationShown.value,
    invitationValues({
      contactName: contactLabel.value,
      contactEmail: contactEmail.value,
      contactPhone: contactPhone.value,
      agentName: currentUser.value?.name,
      accountName: currentAccount.value?.name,
      date: date.value,
      time: time.value,
      summary: summary.value.trim(),
      location: invitationAccount.value.location,
      meetLink: meetLink.value,
      conversationId: conversationId.value,
      locale: locale.value,
    })
  )
);
const openMessagePreview = async () => {
  if (!noticeContactId.value) return;
  showInvitationPreview.value = true;
  await nextTick();
  messagePreviewRef.value?.open();
};
const openInvitationEditor = async () => {
  invitationExpanded.value = true;
  await nextTick();
  invitationEditorRef.value?.open();
};
const onInvitationInput = value => {
  invitationText.value = value;
  invitationOwn.value = true;
};
const whatsappPreview = computed(() => {
  if (!confirmationTemplate.value) return null;
  const saved = confirmingDelete.value ? originalEvent.value : null;
  const parts = saved ? dateAndTimeParts(saved.start) : null;
  const [year, month, day] = (parts?.date || date.value).split('-');
  return bubbleFromTemplate(confirmationTemplate.value, {
    nombre: saved ? saved.contact?.name : contactLabel.value,
    cita: saved ? saved.summary : summary.value,
    fecha:
      confirmationTemplate.value.language === 'en'
        ? `${month}/${day}/${year}`
        : `${day}/${month}/${year}`,
    hora: parts?.time || time.value,
  });
});
const noticeReason = computed(() => {
  if (
    confirmingDelete.value ||
    effectiveAppointmentStatus.value === 'cancelled'
  )
    return 'cancellation';
  if (timeChanged.value) return 'reschedule';
  return 'confirmation';
});
const statusSendsNotice = computed(
  () =>
    confirmingDelete.value ||
    timeChanged.value ||
    ['pending_confirmation', 'cancelled'].includes(
      effectiveAppointmentStatus.value
    )
);
const googleOffReason = computed(() => {
  if (!contactId.value) return t('CALENDAR_INVITATION.MODAL.NO_CONTACT');
  if (!attendeeEmail.value) return t('SIDEBAR.CALENDAR_PAGE.MODAL.NO_EMAIL');
  return '';
});
watch(googleOffReason, reason => {
  if (reason) {
    sendGoogleInvitation.value = false;
    if (!existingMeet.value) includeMeet.value = false;
  }
});
const googlePreviewOffReason = computed(
  () => googleOffReason.value || t('CALENDAR_INVITATION.MODAL.GOOGLE_OFF')
);
const googleWillSend = computed(
  () => googleInvitationEnabled.value && !googleOffReason.value
);
const noticeBlocker = computed(() => {
  if (readOnly.value)
    return isDeleted.value
      ? t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETED_BANNER')
      : t('SIDEBAR.CALENDAR_PAGE.MODAL.LOCKED', { name: lockHolder.value });
  if (!noticeContactId.value) return t('CALENDAR_INVITATION.MODAL.NO_CONTACT');
  if (!noticeContactPhone.value)
    return t('CALENDAR_INVITATION.MODAL.NO_NUMBER');
  if (!isCreate.value && !statusSendsNotice.value)
    return t('CALENDAR_INVITATION.MODAL.BLOCKED_STATUS');
  if (
    confirmingDelete.value &&
    new Date(originalEvent.value.start).getTime() <= Date.now()
  )
    return t('CALENDAR_INVITATION.MODAL.CANCELLATION_PAST');
  if (templateRequest.isPending.value)
    return t('CALENDAR_INVITATION.MODAL.CHECKING_WHATSAPP');
  if (templateError.value) return t('CALENDAR_INVITATION.MODAL.TEMPLATE_ERROR');
  if (noticeUnavailableReason.value)
    return t(
      `CALENDAR_INVITATION.MODAL.BLOCKED.${noticeUnavailableReason.value}`
    );
  return noticeAvailable.value
    ? ''
    : t('CALENDAR_INVITATION.MODAL.TEMPLATE_REQUIRED');
});
const noticeLabel = computed(() =>
  sendWhatsappTemplate.value &&
  noticeMode.value === 'template' &&
  !noticeBlocker.value
    ? t('CALENDAR_INVITATION.MODAL.TEMPLATE_MODE', {
        name: confirmationTemplate.value?.name || '',
      })
    : ''
);
const whatsappOffReason = computed(
  () => noticeBlocker.value || t('CALENDAR_INVITATION.MODAL.WHATSAPP_OFF')
);
const whatsappWillSend = computed(
  () =>
    sendWhatsappTemplate.value &&
    statusSendsNotice.value &&
    !noticeBlocker.value
);
const onWhatsappToggle = value => {
  if (value && noticeBlocker.value) {
    useAlert(noticeBlocker.value);
    return;
  }
  sendWhatsappTemplate.value = value;
};
watch(appointmentStatus, () => {
  if (!isCreate.value && !statusSendsNotice.value)
    sendWhatsappTemplate.value = false;
});
watch(confirmingDelete, () => {
  sendWhatsappTemplate.value = false;
});
watch([noticeContactId, isOpen, noticeReason], async ([id, opened, reason]) => {
  templateRequest.abort();
  confirmationTemplate.value = null;
  noticeAvailable.value = false;
  noticeUnavailableReason.value = '';
  templateError.value = false;
  newConversation.value = false;
  noticeMode.value = 'template';
  previewMode.value = 'template';
  if (!opened || !id) return;
  try {
    const response = await templateRequest.run(signal =>
      CalendarAPI.getConfirmationTemplate(undefined, {
        signal,
        reason,
        contactId: id,
      })
    );
    if (response) {
      if (response.data.contact && !confirmingDelete.value) {
        contactEmail.value = response.data.contact.email || '';
        contactPhone.value = response.data.contact.phone_number || '';
      }
      newConversation.value = response.data.new_conversation === true;
      confirmationTemplate.value =
        response.data.preview_template || response.data.template;
      noticeMode.value = response.data.mode || 'template';
      previewMode.value =
        response.data.preview_source === 'canonical'
          ? 'free'
          : noticeMode.value;
      noticeUnavailableReason.value = response.data.unavailable_reason || '';
      noticeAvailable.value =
        response.data.available !== false && Boolean(response.data.template);
      if (!noticeAvailable.value) sendWhatsappTemplate.value = false;
    }
  } catch {
    templateError.value = true;
    sendWhatsappTemplate.value = false;
  }
});
const useAccountInvitation = () => {
  invitationText.value = '';
  invitationOwn.value = false;
};

// Only a text written for this appointment travels; nothing means the account's text (which follows a new time).
// Dropping a text it already had sends it empty, which clears it.
const invitationPayload = () => {
  if (invitationOwn.value) return { description: invitationText.value.trim() };
  return invitationSaved.value ? { description: '' } : {};
};

const payload = () => {
  const range = currentRange.value;
  return {
    connection_id: connectionId.value,
    calendar_id: calendarId.value,
    summary: summary.value.trim(),
    appointment_status: effectiveAppointmentStatus.value,
    start: range.start,
    end: range.end,
    etag: etag.value,
    contact_id: contactId.value,
    conversation_id: conversationId.value || undefined,
    include_meet:
      googleInvitationEnabled.value && includeMeet.value && !existingMeet.value,
    send_whatsapp_template: sendWhatsappTemplate.value,
    ...(isCreate.value
      ? { send_google_invitation: sendGoogleInvitation.value }
      : {}),
    attendee_email: attendeeEmail.value || undefined,
    ...invitationPayload(),
  };
};

const stopHeartbeat = () => {
  if (heartbeatTimer) {
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
  }
};

const releaseLock = async () => {
  endContext();
  stopHeartbeat();
  if (
    isCreate.value ||
    !eventId.value ||
    readOnly.value ||
    (viewing.value && !cancellationLockHeld.value)
  )
    return;
  try {
    await CalendarAPI.unlockEvent(eventId.value, {
      connection_id: connectionId.value,
    });
  } catch {
    // lock TTL covers abandoned edits
  } finally {
    cancellationLockHeld.value = false;
  }
};

const startHeartbeat = () => {
  stopHeartbeat();
  heartbeatTimer = setInterval(async () => {
    if (!eventId.value) return;
    try {
      await CalendarAPI.lockEvent(eventId.value, {
        connection_id: connectionId.value,
        heartbeat: true,
      });
    } catch {
      // ignore; save still uses etag
    }
  }, 60000);
};

const applyEvent = (event, defaults) => {
  originalEvent.value = event || null;
  originalRange.value =
    event && !event.all_day ? { start: event.start, end: event.end } : {};
  isCreate.value = !event;
  eventId.value = event?.id || null;
  etag.value = event?.etag || '';
  connectionId.value = String(
    event?.connection_id ||
      defaults.connectionId ||
      props.connections[0]?.id ||
      ''
  );
  calendarId.value = event?.calendar_id || defaults.calendarId || '';
  summary.value = event?.summary || '';
  const parts = dateAndTimeParts(event?.start || defaults.start);
  date.value = parts.date;
  time.value = parts.time;
  endTime.value = event
    ? dateAndTimeParts(event.end).time
    : addMinutesToTime(parts.time, defaults.duration || SLOT_MINUTES);
  includeMeet.value = Boolean(event?.meet_link);
  sendGoogleInvitation.value = false;
  existingMeet.value = Boolean(event?.meet_link);
  meetLink.value = event?.meet_link || '';
  invitationText.value = event?.invitation_text || '';
  showInvitationPreview.value = false;
  invitationExpanded.value = false;
  invitationOwn.value = Boolean(event?.invitation_text);
  invitationSaved.value = Boolean(event?.invitation_text);
  contactId.value = event?.contact?.id || defaults.contactId || null;
  contactLabel.value = event?.contact?.name || defaults.contactName || '';
  contactQuery.value = contactLabel.value;
  focusContactSearch.value = false;
  conversationId.value = resolveConversationId(event, defaults);
  sendWhatsappTemplate.value = !event && defaults.sendToContact === true;
  appointmentStatus.value =
    (event?.appointment_status === 'rescheduled'
      ? 'pending_confirmation'
      : event?.appointment_status) ||
    (sendWhatsappTemplate.value ? 'pending_confirmation' : 'confirmed');
  contactEmail.value = event?.contact?.email || defaults.contactEmail || '';
  contactPhone.value =
    event?.contact?.phone_number ?? defaults.contactPhoneNumber ?? null;
  inviteEmail.value = contactEmail.value;
  saveEmailOnContact.value = !contactEmail.value;
  bookingSource.value = event?.booking_source || 'manual';
  googleInvitationStatus.value = event?.invitation_status || '';
  activities.value = event?.activities || [];
  isDeleted.value = isCancelledEvent(event);
  deleteNote.value = event?.deleted_note || '';
  confirmingDelete.value = false;
  cancellationLockHeld.value = false;
  readOnly.value = isDeleted.value;
  lockHolder.value = event?.deleted_by?.name || '';
  tabIndex.value = isDeleted.value ? 1 : 0;
};

const acquireLock = async () => {
  if (isCreate.value || !eventId.value || isDeleted.value) return false;
  try {
    const acquired = await lockRequest.run(async signal => {
      await CalendarAPI.lockEvent(
        eventId.value,
        {
          connection_id: connectionId.value,
        },
        { signal }
      );
      return true;
    });
    if (!acquired) return false;
    startHeartbeat();
    return true;
  } catch (error) {
    if (error.response?.status === 423) {
      readOnly.value = true;
      lockHolder.value = error.response?.data?.payload?.name || '';
      useAlert(
        error.response?.data?.error ||
          t('SIDEBAR.CALENDAR_PAGE.MODAL.LOCKED', { name: lockHolder.value })
      );
      return false;
    }
    readOnly.value = true;
    useAlert(t('SIDEBAR.CALENDAR_PAGE.MODAL.LOCK_ERROR'));
    return false;
  }
};

const loadInvitation = async () => {
  invitationLoadFailed.value = false;
  try {
    const response = await invitationRequest.run(signal =>
      CalendarAPI.getInvitation({ signal })
    );
    if (!response) return;
    const { data } = response;
    invitationAccount.value = {
      template: data.template || data.default_template || '',
      location: data.location || '',
    };
  } catch {
    invitationLoadFailed.value = true;
    invitationAccount.value = { template: '', location: '' };
  }
};

const open = async ({ event = null, defaults = {}, mode = 'view' } = {}) => {
  endContext();
  stopHeartbeat();
  applyEvent(event, defaults);
  viewing.value = Boolean(event) && mode !== 'edit';
  isOpen.value = true;
  loadCalendars();
  loadInvitation();
  if (defaults.dateKey) {
    date.value = defaults.dateKey;
    time.value = `${String(defaults.hours ?? 9).padStart(2, '0')}:${String(defaults.minutes ?? 0).padStart(2, '0')}`;
    endTime.value = addMinutesToTime(time.value, SLOT_MINUTES);
  }
  if (defaults.startIso) {
    const parts = dateAndTimeParts(defaults.startIso);
    date.value = parts.date;
    time.value = parts.time;
    endTime.value = addMinutesToTime(parts.time, SLOT_MINUTES);
  }
  dialogRef.value?.open();
  if (!viewing.value) await acquireLock();
};

const startEditing = async () => {
  const acquired = await acquireLock();
  if (acquired) viewing.value = false;
};

const close = async () => {
  await releaseLock();
  dialogRef.value?.close();
};

const onSearchContacts = async query => {
  cancelSearches();
  contactQuery.value = query;
  if (contactId.value) focusContactSearch.value = true;
  if (contactId.value || query !== contactLabel.value) {
    contactId.value = null;
    contactLabel.value = '';
    contactEmail.value = '';
    contactPhone.value = null;
    inviteEmail.value = '';
    saveEmailOnContact.value = true;
    includeMeet.value = false;
    sendGoogleInvitation.value = false;
    sendWhatsappTemplate.value = false;
    conversationId.value = '';
  }
  if (query.trim().length < 2) return;
  try {
    const response = await contactRequest.run(signal =>
      ContactAPI.search(query.trim(), 1, 'name', '', { signal })
    );
    if (!response) return;
    contactResults.value = response.data.payload || [];
  } catch {
    useAlert(t('SIDEBAR.CALENDAR_PAGE.LOAD_ERROR'));
  }
};

const selectContact = contact => {
  focusContactSearch.value = false;
  includeMeet.value = false;
  sendGoogleInvitation.value = false;
  sendWhatsappTemplate.value = false;
  cancelSearches();
  conversationId.value = '';
  contactId.value = contact.id;
  contactLabel.value = contact.name;
  contactQuery.value = contact.name;
  contactEmail.value = contact.email || '';
  contactPhone.value = contact.phone_number || '';
  inviteEmail.value = contact.email || '';
  saveEmailOnContact.value = !contact.email;
  contactResults.value = [];
};

const persistContactEmail = async () => {
  if (
    !contactId.value ||
    contactEmail.value ||
    !saveEmailOnContact.value ||
    !attendeeEmail.value
  ) {
    return;
  }
  await ContactAPI.update(contactId.value, { email: attendeeEmail.value });
  contactEmail.value = attendeeEmail.value;
};

const save = async () => {
  if (confirmDisabled.value) return;
  saving.value = true;
  try {
    await persistContactEmail();
    let savedEvent = null;
    if (isCreate.value) {
      const { data } = await CalendarAPI.createEvent(payload());
      savedEvent = data.payload;
      useAlert(t('SIDEBAR.CALENDAR_PAGE.MODAL.CREATE_SUCCESS'));
    } else {
      const { data } = await CalendarAPI.updateEvent(eventId.value, payload());
      savedEvent = data.payload;
      useAlert(t('SIDEBAR.CALENDAR_PAGE.MODAL.UPDATE_SUCCESS'));
    }
    emit('saved', savedEvent);
    await close();
  } catch (error) {
    useAlert(
      error.response?.data?.error || t('SIDEBAR.CALENDAR_PAGE.MODAL.SAVE_ERROR')
    );
  } finally {
    saving.value = false;
  }
};

const requestCancellation = async () => {
  if (isCreate.value || readOnly.value) return;
  confirmingDelete.value = true;
  await nextTick();
  cancelDialogRef.value?.open();
};

const remove = async () => {
  if (isCreate.value || readOnly.value || deleting.value) return;
  deleting.value = true;
  try {
    if (viewing.value) {
      cancellationLockHeld.value = await acquireLock();
      if (!cancellationLockHeld.value) return;
    }
    const { data } = await CalendarAPI.deleteEvent(eventId.value, {
      connection_id: connectionId.value,
      calendar_id: calendarId.value,
      etag: etag.value,
      note: t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETE'),
      send_whatsapp_template: whatsappWillSend.value,
    });
    useAlert(t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETE_SUCCESS'));
    emit('saved', {
      ...(data?.payload || { id: eventId.value }),
      deleted: true,
    });
    confirmingDelete.value = false;
    cancelDialogRef.value?.close();
    await close();
  } catch (error) {
    useAlert(
      error.response?.data?.error ||
        t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETE_ERROR')
    );
  } finally {
    deleting.value = false;
  }
};

onUnmounted(() => {
  endContext();
  stopHeartbeat();
});

defineExpose({ open, close });
</script>

<template>
  <Dialog
    ref="dialogRef"
    type="edit"
    width="calendar"
    body-scroll
    :title="title"
    :is-loading="saving"
    :disable-confirm-button="confirmDisabled"
    :confirm-button-label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.SAVE')"
    :show-confirm-button="
      !viewing && !readOnly && showEventTab && !confirmingDelete
    "
    @confirm="save"
    @close="releaseLock"
  >
    <div class="flex flex-col gap-4 pt-1">
      <p
        v-if="isDeleted"
        class="flex flex-wrap items-center gap-2 bg-n-ruby-3 px-3 py-2 text-sm text-n-ruby-11"
      >
        <Icon icon="i-lucide-circle-alert" class="size-4 shrink-0" />
        <span class="font-medium">
          {{ $t('SIDEBAR.CALENDAR_PAGE.DELETED') }}
        </span>
        <span v-if="lockHolder" class="block text-xs mt-0.5">
          {{
            $t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETED_BY', { name: lockHolder })
          }}
        </span>
        <span v-if="deleteNote" class="block text-xs mt-0.5">
          {{ deleteNote }}
        </span>
      </p>
      <p
        v-else-if="readOnly"
        class="flex items-center gap-2 bg-n-amber-3 px-3 py-2 text-sm text-n-amber-11"
      >
        <Icon icon="i-lucide-lock" class="size-4 shrink-0" />
        {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.LOCKED', { name: lockHolder }) }}
      </p>
      <TabBar
        v-if="!isCreate"
        :tabs="modalTabs"
        :initial-active-tab="tabIndex"
        @tab-changed="onTabChanged"
      />
      <template v-if="showEventTab && viewing">
        <dl
          class="grid grid-cols-[7rem_minmax(0,1fr)] gap-x-3 gap-y-4 text-body-main text-n-slate-12 [&>dd]:min-w-0 [&>dd]:break-words"
          data-testid="appointment-readonly"
        >
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.CALENDAR') }}
          </dt>
          <dd class="m-0">{{ calendarLabel }}</dd>
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.TITLE') }}
          </dt>
          <dd class="m-0 font-medium">{{ summary }}</dd>
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.APPOINTMENT_STATUS') }}
          </dt>
          <dd class="m-0">
            <span
              class="inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-xs font-medium"
              :class="
                calendarEventStyle({ appointment_status: appointmentStatus })
                  .surface
              "
            >
              <span
                class="size-2 rounded-full"
                :class="
                  calendarEventStyle({ appointment_status: appointmentStatus })
                    .dot
                "
              />
              {{
                $t(
                  'SIDEBAR.CALENDAR_PAGE.STATUS.' +
                    appointmentStatus.toUpperCase()
                )
              }}
            </span>
            <span
              v-if="bookingSource === 'ai'"
              class="ms-2 inline-flex items-center gap-1 text-xs text-n-teal-11"
            >
              <Icon icon="i-lucide-sparkles" class="size-3" />
              {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.AI_BOOKED') }}
            </span>
          </dd>
          <template v-if="googleInvitationStatus">
            <dt class="text-n-slate-11">
              {{ $t('CALENDAR_INVITATION.MODAL.GOOGLE_INVITATION') }}
            </dt>
            <dd class="m-0">
              <span
                class="inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-xs font-medium"
                :class="googleInvitationColor"
                data-testid="google-invitation-status"
              >
                <Icon icon="i-lucide-mail" class="size-3" />
                {{
                  $t(
                    `CALENDAR_INVITATION.MODAL.INVITATION_STATES.${googleInvitationStatus.toUpperCase()}`
                  )
                }}
              </span>
            </dd>
          </template>
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.DATE') }}
          </dt>
          <dd class="m-0">{{ date }}</dd>
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.START_TIME') }}
          </dt>
          <dd class="m-0">{{ [time, endTime].join(' – ') }}</dd>
          <dt class="text-n-slate-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.CONTACT') }}
          </dt>
          <dd class="m-0">
            {{ [contactLabel, contactEmail].filter(Boolean).join(' · ') }}
          </dd>
          <dt class="text-n-slate-11">
            {{ $t('CALENDAR_INVITATION.MODAL.MEETING_TYPE') }}
          </dt>
          <dd class="m-0">
            <a
              v-if="meetLink"
              :href="meetLink"
              target="_blank"
              rel="noopener noreferrer"
              class="inline-flex items-center gap-2 rounded-lg bg-n-blue-3 px-3 py-2 text-sm text-n-blue-11 hover:bg-n-blue-4"
              data-testid="appointment-meet-link"
            >
              <img :src="googleMeetIcon" alt="Google Meet" class="size-4" />
              {{ $t('CALENDAR_INVITATION.MODAL.INCLUDE_MEET') }}
              <Icon icon="i-lucide-external-link" class="size-3" />
            </a>
            <span v-else class="text-n-slate-11">{{
              $t('CALENDAR_INVITATION.MODAL.NO_VIDEO_LINK')
            }}</span>
          </dd>
        </dl>
      </template>
      <template v-else-if="showEventTab">
        <div
          class="grid gap-2 sm:grid-cols-[7rem_minmax(0,1fr)] sm:items-center"
        >
          <span class="text-body-main text-n-slate-11">{{
            $t('SIDEBAR.CALENDAR_PAGE.CALENDAR')
          }}</span>
          <span
            v-if="
              !isCreate ||
              (calendarOptions.length === 1 && !calendarChoiceErrors.length)
            "
            class="text-body-main text-n-slate-12"
            data-testid="appointment-calendar-text"
            >{{ calendarLabel }}</span
          >
          <ComboBox
            v-else
            :model-value="selectedChoice"
            :options="calendarOptions"
            :groups="calendarGroups"
            :allow-deselect="false"
            :disabled="readOnly || loadingCalendars || calendarLoadFailed"
            :aria-label="$t('SIDEBAR.CALENDAR_PAGE.CALENDAR')"
            data-testid="appointment-calendar"
            teleport
            @update:model-value="selectCalendar"
          />
        </div>
        <Input
          v-model="summary"
          class="sm:!grid sm:grid-cols-[7rem_minmax(0,1fr)] sm:items-center sm:gap-2 [&>label]:text-body-main [&>label]:font-normal [&>label]:text-n-slate-11"
          :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.TITLE')"
          :placeholder="$t('SIDEBAR.CALENDAR_PAGE.MODAL.TITLE_PLACEHOLDER')"
          :disabled="readOnly"
        />
        <div
          v-if="!isCreate"
          class="grid gap-2 sm:grid-cols-[7rem_minmax(0,1fr)] sm:items-center"
        >
          <span class="text-body-main text-n-slate-11">{{
            $t('SIDEBAR.CALENDAR_PAGE.MODAL.APPOINTMENT_STATUS')
          }}</span>
          <div
            class="flex flex-wrap gap-2"
            data-testid="appointment-status"
            role="group"
            :aria-label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.APPOINTMENT_STATUS')"
          >
            <button
              v-for="option in statusOptions"
              :key="option.value"
              type="button"
              :data-status="option.value"
              :aria-pressed="selectedAppointmentStatus === option.value"
              :disabled="readOnly"
              class="flex shrink-0 whitespace-nowrap min-h-11 sm:min-h-8 items-center gap-1.5 rounded-md px-2.5 py-1.5 text-xs text-n-slate-12 ring-1 ring-inset focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand disabled:opacity-50"
              :class="
                selectedAppointmentStatus === option.value
                  ? 'ring-n-brand bg-n-alpha-2'
                  : 'ring-n-weak'
              "
              @click="
                option.value === 'cancelled'
                  ? requestCancellation()
                  : (appointmentStatus = option.value)
              "
            >
              <span
                class="size-2 rounded-full"
                :class="
                  calendarEventStyle({ appointment_status: option.value }).dot
                "
                aria-hidden="true"
              />{{ option.label }}
            </button>
          </div>
        </div>

        <p
          v-if="loadingCalendars"
          role="status"
          class="m-0 text-sm text-n-slate-11"
        >
          {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.LOADING_CALENDARS') }}
        </p>
        <div
          v-else-if="calendarLoadFailed"
          role="alert"
          class="flex items-center gap-2 text-sm text-n-ruby-11"
        >
          <span>{{
            $t('SIDEBAR.CALENDAR_PAGE.MODAL.CALENDAR_LOAD_ERROR')
          }}</span>
          <Button
            type="button"
            sm
            faded
            slate
            :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.RETRY_CALENDARS')"
            @click="loadCalendars"
          />
        </div>
        <div
          class="grid gap-3 md:grid-cols-[16.5rem_9rem_9rem]"
          data-testid="appointment-time-row"
        >
          <label
            class="flex min-w-0 items-center gap-2 text-body-main text-n-slate-11"
          >
            <span class="sm:w-28 sm:shrink-0">{{
              $t('SIDEBAR.CALENDAR_PAGE.MODAL.DATE')
            }}</span>
            <DateField
              v-model="date"
              class="min-w-0 flex-1"
              :disabled="readOnly"
            />
          </label>
          <label
            class="flex min-w-0 items-center gap-2 text-body-main text-n-slate-11"
          >
            <span>{{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.START_TIME') }}</span>
            <TimeField
              :model-value="time"
              class="min-w-0 flex-1"
              :aria-label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.START_TIME')"
              :disabled="readOnly"
              @update:model-value="onStartTimeInput"
            />
          </label>
          <label
            class="flex min-w-0 items-center gap-2 text-body-main text-n-slate-11"
          >
            <span>{{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.END_TIME') }}</span>
            <TimeField
              v-model="endTime"
              class="min-w-0 flex-1"
              :aria-label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.END_TIME')"
              :disabled="readOnly"
              :message="
                invalidRange
                  ? $t('SIDEBAR.CALENDAR_PAGE.MODAL.INVALID_RANGE')
                  : ''
              "
              :message-type="invalidRange ? 'error' : 'info'"
            />
          </label>
        </div>
        <div
          class="grid gap-2 sm:grid-cols-[7rem_minmax(0,1fr)] sm:items-center"
        >
          <span class="text-body-main text-n-slate-11">{{
            $t('SIDEBAR.CALENDAR_PAGE.MODAL.CONTACT')
          }}</span>
          <div
            class="min-w-0 rounded-md border px-3 py-2"
            :class="contactId ? 'border-n-weak' : 'border-n-ruby-9'"
            data-testid="appointment-contact"
            :aria-invalid="!contactId"
          >
            <div
              v-if="contactId"
              class="flex items-center justify-between gap-2"
            >
              <span class="truncate text-sm text-n-slate-12">{{
                [contactLabel, contactEmail].filter(Boolean).join(' · ')
              }}</span>
              <Button
                type="button"
                intent="tertiary"
                size="sm"
                icon="i-lucide-x"
                :aria-label="$t('CALENDAR_INVITATION.MODAL.CHANGE_CONTACT')"
                :disabled="readOnly"
                @click="onSearchContacts('')"
              />
            </div>
            <TagInput
              v-else
              :key="isOpen"
              mode="single"
              :focus-on-mount="focusContactSearch"
              :placeholder="
                $t('SIDEBAR.CALENDAR_PAGE.MODAL.CONTACT_PLACEHOLDER')
              "
              :menu-items="
                contactResults.map(contact => ({
                  ...contact,
                  value: contact.id,
                  label: [contact.name, contact.email, contact.phone_number]
                    .filter(Boolean)
                    .join(' · '),
                  action: 'contact',
                }))
              "
              :show-dropdown="Boolean(contactQuery.trim())"
              :is-loading="contactRequest.isPending.value"
              :disabled="readOnly"
              @input="onSearchContacts"
              @add="selectContact"
            />
            <p
              v-if="!contactId"
              class="m-0 mt-1 text-xs text-n-ruby-11"
              role="status"
            >
              {{ $t('CALENDAR_INVITATION.MODAL.NO_CONTACT') }}
            </p>
          </div>
        </div>
        <div
          v-if="contactId && !hasContactEmail"
          class="flex flex-col gap-3 rounded-lg border border-n-weak bg-n-alpha-1 p-3 sm:ms-[7.5rem]"
        >
          <p class="m-0 text-sm text-n-amber-11">
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.NO_EMAIL') }}
          </p>
          <Input
            v-model="inviteEmail"
            type="email"
            :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.INVITE_EMAIL')"
            :placeholder="
              $t('SIDEBAR.CALENDAR_PAGE.MODAL.INVITE_EMAIL_PLACEHOLDER')
            "
            :disabled="readOnly"
          />
          <label class="flex items-center gap-2 text-sm text-n-slate-12">
            <Checkbox v-model="saveEmailOnContact" :disabled="readOnly" />
            {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.SAVE_EMAIL_ON_CONTACT') }}
          </label>
        </div>
        <div
          class="flex flex-wrap items-center gap-2"
          data-testid="appointment-notices"
        >
          <label
            v-if="isCreate"
            class="inline-flex items-center gap-2 rounded-full border border-n-weak px-3 py-1.5 text-xs text-n-slate-12"
            :title="googleOffReason"
          >
            <Switch
              v-model="sendGoogleInvitation"
              :disabled="readOnly || Boolean(googleOffReason)"
              :aria-label="$t('CALENDAR_INVITATION.MODAL.GOOGLE_INVITATION')"
              data-testid="send-google-invitation"
            />
            {{ $t('CALENDAR_INVITATION.MODAL.GOOGLE_INVITATION') }}
          </label>
          <label
            class="inline-flex items-center gap-2 rounded-full border border-n-weak px-3 py-1.5 text-xs text-n-slate-12"
            :title="noticeBlocker"
          >
            <Switch
              :model-value="sendWhatsappTemplate"
              :disabled="readOnly"
              :aria-disabled="Boolean(noticeBlocker)"
              :class="{ 'opacity-50': Boolean(noticeBlocker) }"
              :aria-label="$t('CALENDAR_INVITATION.MODAL.WHATSAPP_NOTICE')"
              data-testid="send-whatsapp-template"
              @update:model-value="onWhatsappToggle"
            />
            {{ $t('CALENDAR_INVITATION.MODAL.WHATSAPP_NOTICE') }}
          </label>
          <Button
            type="button"
            intent="tertiary"
            size="sm"
            icon="i-lucide-eye"
            :label="$t('CALENDAR_INVITATION.MODAL.SHOW_PREVIEW')"
            :disabled="
              !contactId ||
              invitationLoadFailed ||
              templateError ||
              invitationRequest.isPending.value ||
              templateRequest.isPending.value
            "
            data-testid="message-preview-toggle"
            @click="openMessagePreview"
          />
          <div
            v-if="googleInvitationEnabled && !googleOffReason"
            class="basis-full"
          >
            <label
              class="inline-flex items-center gap-2 rounded-full border border-n-weak px-3 py-1.5 text-xs text-n-slate-12"
              data-testid="google-meet-option"
            >
              <Switch
                v-model="includeMeet"
                :disabled="readOnly || existingMeet"
                :aria-label="$t('CALENDAR_INVITATION.MODAL.INCLUDE_MEET')"
                data-testid="include-google-meet"
              />
              <img :src="googleMeetIcon" alt="Google Meet" class="size-4" />
              {{ $t('CALENDAR_INVITATION.MODAL.INCLUDE_MEET') }}
            </label>
          </div>
        </div>
        <p
          v-if="isCreate"
          class="m-0 text-xs text-n-slate-11"
          data-testid="creation-status"
          aria-live="polite"
        >
          {{ creationStatusLabel }}
        </p>
        <p
          v-if="noticeLabel"
          class="m-0 text-xs text-n-slate-11"
          data-testid="notice-mode"
          aria-live="polite"
        >
          {{ noticeLabel }}
        </p>
        <p
          v-if="sendWhatsappTemplate && newConversation"
          class="m-0 text-xs text-n-slate-11"
          data-testid="new-conversation"
        >
          {{ $t('CALENDAR_INVITATION.MODAL.NEW_CONVERSATION') }}
        </p>
      </template>
      <div v-else class="min-h-32 pt-1">
        <p
          v-if="!activities.length"
          class="py-10 text-sm text-center text-n-slate-11"
        >
          {{ $t('SIDEBAR.CALENDAR_PAGE.MODAL.EMPTY_ACTIVITY') }}
        </p>
        <ol v-else class="flex flex-col list-none m-0 p-0">
          <li
            v-for="(item, index) in activities"
            :key="item.id"
            class="flex gap-3"
          >
            <div class="flex flex-col items-center">
              <span
                class="flex size-6 shrink-0 items-center justify-center rounded-full"
                :class="activityColor(item.action)"
              >
                <Icon :icon="activityIcon(item.action)" class="size-3" />
              </span>
              <span
                v-if="index < activities.length - 1"
                class="w-px flex-1 bg-n-weak my-1"
              />
            </div>
            <div
              class="min-w-0 pb-5"
              :class="{ 'pb-0': index === activities.length - 1 }"
            >
              <p class="pt-1.5 text-sm font-medium text-n-slate-12">
                {{ activityLabel(item) }}
              </p>
              <p
                v-if="activityChange(item)"
                class="mt-0.5 text-xs text-n-slate-11"
              >
                {{ activityChange(item) }}
              </p>
              <p class="mt-0.5 text-xs text-n-slate-10">
                {{ activityStamp(item.created_at) }}
              </p>
            </div>
          </li>
        </ol>
      </div>
    </div>
    <template #footer>
      <div class="flex w-full flex-wrap items-center justify-end gap-2">
        <Button
          v-if="!isCreate && !readOnly && showEventTab"
          intent="destructive"
          class="me-auto min-h-11 md:min-h-0"
          :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETE')"
          data-testid="cancel-appointment"
          type="button"
          @click="requestCancellation"
        />
        <Button
          intent="secondary"
          class="min-h-11 md:min-h-0"
          :label="
            isCreate ? $t('DIALOG.BUTTONS.CANCEL') : $t('CITAS_SCREEN.CLOSE')
          "
          :disabled="saving || deleting"
          type="button"
          @click="close"
        />
        <Button
          v-if="viewing && !readOnly && showEventTab"
          intent="primary"
          class="min-h-11 md:min-h-0"
          :label="$t('CALENDAR_INVITATION.MODAL.EDIT_EVENT')"
          data-testid="edit-appointment"
          type="button"
          @click="startEditing"
        />
        <Button
          v-else-if="!viewing && !readOnly && showEventTab"
          intent="primary"
          class="min-h-11 md:min-h-0"
          :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.SAVE')"
          :is-loading="saving"
          :disabled="confirmDisabled"
          type="button"
          @click="save"
        />
      </div>
    </template>
  </Dialog>
  <Dialog
    v-if="confirmingDelete"
    ref="cancelDialogRef"
    type="alert"
    width="sm"
    :title="$t('SIDEBAR.CALENDAR_PAGE.MODAL.CANCEL_CONFIRM_TITLE')"
    :description="
      $t('SIDEBAR.CALENDAR_PAGE.MODAL.CANCEL_CONFIRM_DESCRIPTION', {
        title: originalEvent.summary,
      })
    "
    :is-loading="deleting"
    @confirm="remove"
    @close="confirmingDelete = false"
  >
    <p class="m-0 text-xs text-n-slate-11">
      {{ $t('CALENDAR_INVITATION.MODAL.CANCEL_GOOGLE_EMAIL') }}
    </p>
    <div
      v-if="noticeContactId && noticeContactPhone"
      class="flex flex-col gap-2"
    >
      <p class="m-0 text-xs text-n-slate-11">
        {{ originalEvent.contact.name }} · {{ noticeContactPhone }}
      </p>
      <div class="flex flex-wrap items-center gap-2">
        <label
          class="inline-flex items-center gap-2 text-sm text-n-slate-12"
          :title="noticeBlocker"
        >
          <Switch
            :model-value="sendWhatsappTemplate"
            :disabled="deleting || readOnly"
            :aria-disabled="Boolean(noticeBlocker)"
            :class="{ 'opacity-50': Boolean(noticeBlocker) }"
            :aria-label="$t('CALENDAR_INVITATION.MODAL.SEND_WHATSAPP')"
            data-testid="cancel-send-whatsapp"
            @update:model-value="onWhatsappToggle"
          />
          {{ $t('CALENDAR_INVITATION.MODAL.SEND_WHATSAPP') }}
        </label>
        <Button
          v-if="sendWhatsappTemplate"
          intent="tertiary"
          size="sm"
          icon="i-lucide-eye"
          :label="$t('CALENDAR_INVITATION.MODAL.SHOW_PREVIEW')"
          :disabled="deleting || Boolean(noticeBlocker)"
          data-testid="cancel-message-preview"
          type="button"
          @click="openMessagePreview"
        />
      </div>
      <p v-if="noticeBlocker" class="m-0 text-xs text-n-slate-11" role="status">
        {{ noticeBlocker }}
      </p>
    </div>
    <template #footer>
      <div class="flex flex-wrap justify-end gap-2">
        <Button
          intent="secondary"
          class="min-h-11 md:min-h-0"
          :label="$t('DIALOG.BUTTONS.CANCEL')"
          :disabled="deleting"
          type="button"
          @click="cancelDialogRef.close()"
        />
        <Button
          intent="destructive"
          class="min-h-11 md:min-h-0"
          :label="$t('SIDEBAR.CALENDAR_PAGE.MODAL.DELETE_CONFIRM')"
          :is-loading="deleting"
          type="button"
          data-testid="confirm-cancel-appointment"
          @click="remove"
        />
      </div>
    </template>
  </Dialog>
  <Dialog
    v-if="showInvitationPreview"
    ref="messagePreviewRef"
    :width="confirmingDelete ? 'md' : '2xl'"
    body-scroll
    :title="$t('CALENDAR_INVITATION.MODAL.PREVIEW')"
    :show-confirm-button="false"
    :cancel-button-label="$t('CITAS_SCREEN.CLOSE')"
    @close="showInvitationPreview = false"
  >
    <div
      class="grid gap-x-5 gap-y-3"
      :class="{ 'sm:grid-cols-2 sm:grid-rows-[auto_1fr]': !confirmingDelete }"
    >
      <section
        v-if="!confirmingDelete"
        class="flex min-w-0 flex-col gap-3 sm:row-span-2 sm:grid sm:grid-rows-subgrid"
        :class="{ 'opacity-50': !googleWillSend }"
        data-testid="google-preview-channel"
      >
        <div class="flex flex-col items-start gap-3">
          <h4 class="m-0 text-heading-3 text-n-slate-12">
            {{ $t('CALENDAR_INVITATION.MODAL.EMAIL_PREVIEW') }}
          </h4>
          <p class="m-0 text-xs text-n-slate-11">
            {{ $t('CALENDAR_INVITATION.MODAL.GOOGLE_EMAIL') }}
          </p>
          <Button
            type="button"
            intent="link"
            size="sm"
            :label="$t('CALENDAR_INVITATION.MODAL.EDIT_GOOGLE_MESSAGE')"
            :aria-expanded="invitationExpanded"
            data-testid="invitation-expand"
            :disabled="readOnly || viewing"
            @click="openInvitationEditor"
          />
          <p
            v-if="invitationOwn"
            class="m-0 text-xs text-n-slate-11"
            data-testid="invitation-custom"
          >
            {{ $t('CALENDAR_INVITATION.MODAL.CUSTOM') }}
          </p>
        </div>
        <div class="flex min-w-0 flex-col gap-3">
          <div
            v-dompurify-html="invitationPreview"
            data-testid="invitation-preview"
            class="m-0 w-full self-start break-words rounded-lg border border-n-weak p-3 text-sm text-n-slate-12 [&_p]:mb-3 [&_p:last-child]:mb-0 [&_a]:text-n-blue-11 [&_a]:underline [&_ul]:list-disc [&_ul]:ps-5 [&_ol]:list-decimal [&_ol]:ps-5"
          />
          <div
            v-if="!googleWillSend"
            class="flex flex-col gap-1 text-sm text-n-slate-11"
            data-testid="google-off-reason"
          >
            <p class="m-0">{{ $t('CALENDAR_INVITATION.MODAL.NOT_SENT') }}</p>
            <p class="m-0 text-xs">{{ googlePreviewOffReason }}</p>
          </div>
        </div>
      </section>
      <section
        class="flex min-w-0 flex-col gap-3 sm:row-span-2 sm:grid sm:grid-rows-subgrid"
        :class="{ 'opacity-50': !whatsappWillSend }"
        data-testid="whatsapp-preview-channel"
      >
        <div class="flex flex-col items-start gap-3">
          <h4 class="m-0 text-heading-3 text-n-slate-12">
            {{ $t('CALENDAR_INVITATION.MODAL.WHATSAPP_NOTICE') }}
          </h4>
          <p
            v-if="whatsappPreview"
            class="m-0 text-xs text-n-slate-11"
            data-testid="whatsapp-mode"
          >
            {{
              previewMode === 'free'
                ? $t('CALENDAR_INVITATION.MODAL.FREE_TEXT')
                : $t('CALENDAR_INVITATION.MODAL.META_APPROVED', {
                    language: confirmationTemplate.language,
                  })
            }}
          </p>
        </div>
        <div class="flex min-w-0 flex-col gap-3">
          <WhatsAppBubble v-if="whatsappPreview" v-bind="whatsappPreview" />
          <div
            v-if="!whatsappWillSend"
            class="flex flex-col gap-1 text-sm text-n-slate-11"
            data-testid="whatsapp-off-reason"
          >
            <p class="m-0">{{ $t('CALENDAR_INVITATION.MODAL.NOT_SENT') }}</p>
            <p class="m-0 text-xs">{{ whatsappOffReason }}</p>
          </div>
          <p
            v-if="sendWhatsappTemplate && noticeMode === 'template'"
            class="m-0 text-xs text-n-slate-11"
          >
            {{ $t('CALENDAR_INVITATION.MODAL.META_COST') }}
          </p>
        </div>
      </section>
    </div>
    <template #footer>
      <div class="flex justify-end">
        <Button
          intent="secondary"
          class="min-h-11 md:min-h-0"
          :label="$t('CITAS_SCREEN.CLOSE')"
          type="button"
          @click="messagePreviewRef.close()"
        />
      </div>
    </template>
  </Dialog>
  <Dialog
    v-if="invitationExpanded"
    ref="invitationEditorRef"
    width="3xl"
    body-scroll
    :title="$t('CALENDAR_INVITATION.MODAL.EDIT_GOOGLE_MESSAGE')"
    :description="$t('CALENDAR_INVITATION.MODAL.HELP')"
    :show-confirm-button="false"
    :cancel-button-label="$t('CITAS_SCREEN.CLOSE')"
    @close="invitationExpanded = false"
  >
    <InvitationEditor
      :model-value="invitationShown"
      :preview="invitationPreview"
      :preview-title="summary"
      :preview-recipient="attendeeEmail"
      :disabled="readOnly"
      data-testid="invitation-section"
      @update:model-value="onInvitationInput"
    />
    <div class="flex items-center gap-2">
      <Button
        v-if="invitationOwn"
        type="button"
        intent="link"
        size="sm"
        :label="$t('CALENDAR_INVITATION.MODAL.USE_ACCOUNT')"
        :disabled="readOnly"
        data-testid="invitation-use-account"
        @click="useAccountInvitation"
      />
    </div>
    <template #footer>
      <div class="flex justify-end">
        <Button
          intent="secondary"
          class="min-h-11 md:min-h-0"
          :label="$t('CITAS_SCREEN.CLOSE')"
          type="button"
          @click="invitationEditorRef.close()"
        />
      </div>
    </template>
  </Dialog>
</template>
