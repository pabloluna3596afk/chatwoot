import { shallowMount, flushPromises } from '@vue/test-utils';
import { useCaptain } from 'dashboard/composables/useCaptain';
import { REPLY_EDITOR_MODES } from 'dashboard/components/widgets/WootWriter/constants';
import { nextTick } from 'vue';
import { createStore } from 'vuex';
import ReplyBox from '../ReplyBox.vue';
import WhatsappTemplates from '../WhatsappTemplates/Modal.vue';
import SendCenter from 'dashboard/components-next/whatsapp/send-center/SendCenter.vue';

vi.mock('dashboard/composables/useCaptain');

const CHANNELS = [
  { name: 'WhatsApp Cloud', inbox: { channel_type: 'Channel::Whatsapp' } },
  {
    name: 'Twilio WhatsApp',
    inbox: { channel_type: 'Channel::TwilioSms', medium: 'whatsapp' },
  },
  { name: 'API', inbox: { channel_type: 'Channel::Api' } },
  { name: 'Instagram', inbox: { channel_type: 'Channel::Instagram' } },
  { name: 'TikTok', inbox: { channel_type: 'Channel::Tiktok' } },
  { name: 'Facebook', inbox: { channel_type: 'Channel::FacebookPage' } },
  { name: 'Line', inbox: { channel_type: 'Channel::Line' } },
  { name: 'Telegram', inbox: { channel_type: 'Channel::Telegram' } },
  { name: 'Email', inbox: { channel_type: 'Channel::Email' } },
  { name: 'Web widget', inbox: { channel_type: 'Channel::WebWidget' } },
];

const exemptFromMessagingWindow = name =>
  ['WhatsApp Cloud', 'Twilio WhatsApp', 'API'].includes(name);

const REPLIABLE = {
  id: 1,
  inbox_id: 1,
  can_reply: true,
  status: 'open',
  meta: { sender: { id: 2 } },
  messages: [],
};

const buildStore = ({
  inbox,
  chat,
  templates,
  drafts = {},
  uiSettings = {},
  inboxes,
  lastEmail = null,
  isMetaMessageSendingDisabled = false,
}) =>
  createStore({
    state: {
      chat: { ...REPLIABLE, ...chat },
      replyEditorMode: REPLY_EDITOR_MODES.REPLY,
      drafts: { ...drafts },
    },
    mutations: {
      selectChat: (s, c) => {
        s.chat = c;
      },
      setReplyEditorMode: (s, mode) => {
        s.replyEditorMode = mode;
      },
      setDraft: (s, { key, message }) => {
        s.drafts = { ...s.drafts, [key]: message };
      },
    },
    actions: {
      'draftMessages/setReplyEditorMode': ({ commit }, { mode }) =>
        commit('setReplyEditorMode', mode),
      'draftMessages/set': ({ commit }, payload) => commit('setDraft', payload),
    },
    getters: {
      getSelectedChat: s => s.chat,
      getCurrentUser: () => ({ id: 7, name: 'Agent', accounts: [] }),
      getCurrentAccountId: () => 1,
      getMessageSignature: () => '',
      getUISettings: () => uiSettings,
      getLastEmailInSelectedChat: () => lastEmail,
      'globalConfig/get': () => ({}),
      'globalConfig/isMetaMessageSendingDisabled': () =>
        isMetaMessageSendingDisabled,
      'inboxes/getInbox': () => inboxId => ({
        id: inboxId,
        ...(inboxes?.[inboxId] || inbox),
      }),
      'inboxes/getWhatsAppTemplates': () => () => templates,
      'contacts/getContact': () => () => ({}),
      'draftMessages/get': s => key => s.drafts[key] || '',
      'draftMessages/getReplyEditorMode': s => s.replyEditorMode,
      'accounts/isFeatureEnabledonAccount': () => () => false,
      'accounts/getAccount': () => () => ({}),
      'portals/allPortals': () => [],
      'integrations/getUIFlags': () => ({ isFetching: false }),
    },
  });

const mountWith = ({
  inbox,
  chat,
  templates = [{ name: 'greeting' }],
  drafts,
  uiSettings,
  inboxes,
  lastEmail,
  isMetaMessageSendingDisabled,
}) => {
  const store = buildStore({
    inbox,
    chat,
    templates,
    drafts,
    uiSettings,
    inboxes,
    lastEmail,
    isMetaMessageSendingDisabled,
  });
  const wrapper = shallowMount(ReplyBox, {
    global: {
      plugins: [store],
      mocks: { $t: key => key },
      // Exercise real transitions in the editor instead of stubbing their lifecycle.
      stubs: { transition: false },
    },
  });
  return { wrapper, store };
};

const topPanel = wrapper =>
  wrapper.findComponent({ name: 'ReplyTopPanel' }).props();
const bottomPanel = wrapper =>
  wrapper.findComponent({ name: 'ReplyBottomPanel' }).props();
const editor = wrapper =>
  wrapper.findComponent({ name: 'WootMessageEditor' }).props();

describe('ReplyBox', () => {
  beforeEach(() => {
    useCaptain.mockReturnValue({
      processEvent: vi.fn().mockResolvedValue({ message: 'Suggested reply' }),
      followUp: vi.fn(),
      currentChat: { value: { id: 1 } },
    });
  });

  it.each(['toggleCannedMenu', 'toggleMacrosMenu'])(
    'hides the bottom row only on mobile during %s and restores it on close',
    async method => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
      });
      const panel = wrapper.getComponent({ name: 'ReplyBottomPanel' });
      const input = wrapper.getComponent({ name: 'WootMessageEditor' });
      input.vm.closeComposerPickers = vi.fn();
      input.vm.focusEditorInputField = vi.fn();
      expect(panel.props('hideOnMobile')).toBe(false);
      wrapper.vm[method](true);
      await nextTick();
      expect(panel.props('hideOnMobile')).toBe(true);
      wrapper.vm[method](false);
      await nextTick();
      expect(panel.props('hideOnMobile')).toBe(false);
      wrapper.vm.openCannedResponsesModal();
      await nextTick();
      expect(panel.props('hideOnMobile')).toBe(true);
      wrapper.vm.hideCannedResponsesModal();
      await nextTick();
      expect(panel.props('hideOnMobile')).toBe(false);
      wrapper.unmount();
    }
  );

  it('closes pickers before sending and restores focus after dismissing canned responses', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    const input = wrapper.getComponent({ name: 'WootMessageEditor' });
    input.vm.closeComposerPickers = vi.fn();
    input.vm.focusEditorInputField = vi.fn();
    const proceed = vi
      .spyOn(wrapper.vm, 'proceedAfterAssignmentCheck')
      .mockResolvedValue();
    wrapper.vm.openCannedResponsesModal();
    expect(input.vm.closeComposerPickers).toHaveBeenCalledOnce();
    expect(wrapper.vm.showCannedResponsesModal).toBe(true);
    wrapper.vm.hideCannedResponsesModal();
    expect(input.vm.focusEditorInputField).toHaveBeenCalledWith(null);
    wrapper.vm.openCannedResponsesModal();
    await wrapper.vm.onSendReply();
    expect(input.vm.closeComposerPickers).toHaveBeenCalledTimes(3);
    expect(wrapper.vm.showCannedResponsesModal).toBe(false);
    expect(proceed).toHaveBeenCalledOnce();
    wrapper.unmount();
  });

  it.each([REPLY_EDITOR_MODES.NOTE, REPLY_EDITOR_MODES.REPLY])(
    'renders an intact return symbol in %s mode',
    async mode => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        uiSettings: { editor_message_key: 'enter' },
      });
      await wrapper.vm.setReplyMode(mode);
      expect(wrapper.vm.replyButtonLabel).toBe(
        `${mode === REPLY_EDITOR_MODES.NOTE ? 'CONVERSATION.REPLYBOX.CREATE' : 'CONVERSATION.REPLYBOX.SEND'} (↵)`
      );
      wrapper.unmount();
    }
  );

  it.each([false, true])(
    'joins the quote to the editor when private=%s',
    async isPrivate => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::Whatsapp' },
        chat: { can_reply: false },
      });
      if (isPrivate) await wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.NOTE);
      await wrapper.setData({
        inReplyTo: { id: 8, content: 'Long quoted text '.repeat(100) },
      });
      const quote = wrapper.getComponent({ name: 'ReplyToMessage' });
      const input = wrapper.getComponent({ name: 'WootMessageEditor' });
      expect(quote.classes().includes('!bg-n-amber-12/5')).toBe(isPrivate);
      expect(quote.element.nextElementSibling).toBe(input.element);
      expect(input.classes()).toContain('!rounded-t-none');
      expect(input.props('disabled')).toBe(!isPrivate);
      await wrapper.vm.copilot.execute('reply_suggestion', '');
      await nextTick();
      expect(wrapper.findComponent({ name: 'ReplyToMessage' }).exists()).toBe(
        false
      );
      wrapper.unmount();
    }
  );

  it.each([REPLY_EDITOR_MODES.NOTE, REPLY_EDITOR_MODES.REPLY])(
    'exits Copilot when switching to %s and preserves the draft',
    async mode => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
      });
      await wrapper.vm.setReplyMode(
        mode === REPLY_EDITOR_MODES.NOTE
          ? REPLY_EDITOR_MODES.REPLY
          : REPLY_EDITOR_MODES.NOTE
      );
      await wrapper.setData({ message: 'Original draft' });
      const draftKey = wrapper.vm.editorStateId;
      await wrapper.vm.copilot.execute('reply_suggestion', '');
      await nextTick();
      expect(
        wrapper.findComponent({ name: 'CopilotReplyBottomPanel' }).exists()
      ).toBe(true);
      wrapper
        .findComponent({ name: 'ReplyTopPanel' })
        .vm.$emit('setReplyMode', mode);
      await nextTick();
      expect(
        wrapper.findComponent({ name: 'CopilotReplyBottomPanel' }).exists()
      ).toBe(false);
      expect(wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()).toBe(
        true
      );
      expect(wrapper.vm.copilot.generatedContent.value).toBe('');
      expect(wrapper.vm.$store.state.drafts[draftKey]).toBe('Original draft');
      wrapper.unmount();
    }
  );

  it('dismisses the reply quote on Escape only when no other layer is open', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Whatsapp' },
      chat: { can_reply: false },
    });
    await wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.NOTE);
    await wrapper.setData({
      inReplyTo: { id: 8, content: 'Quoted text' },
      showCannedMenu: true,
    });
    const pressEscape = () =>
      document.dispatchEvent(
        new KeyboardEvent('keydown', {
          key: 'Escape',
          code: 'Escape',
          bubbles: true,
        })
      );
    pressEscape();
    await nextTick();
    expect(wrapper.findComponent({ name: 'ReplyToMessage' }).exists()).toBe(
      true
    );
    await wrapper.setData({ showCannedMenu: false });
    pressEscape();
    await nextTick();
    expect(wrapper.findComponent({ name: 'ReplyToMessage' }).exists()).toBe(
      false
    );
    wrapper.unmount();
  });

  it('restores the bottom bar on Escape while an input is focused', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    await flushPromises();
    await wrapper.vm.copilot.execute('reply_suggestion', '');
    const input = document.createElement('input');
    document.body.appendChild(input);
    input.focus();
    input.dispatchEvent(
      new KeyboardEvent('keydown', {
        key: 'Escape',
        code: 'Escape',
        bubbles: true,
      })
    );
    await nextTick();
    expect(wrapper.vm.copilot.isActive.value).toBe(false);
    expect(wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()).toBe(
      true
    );
    input.remove();
    wrapper.unmount();
  });

  it('aborts generation on A â†’ B â†’ A and ignores a late result', async () => {
    let resolveRequest;
    useCaptain().processEvent.mockImplementation(
      () =>
        new Promise(resolve => {
          resolveRequest = resolve;
        })
    );
    const { wrapper, store } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    const pending = wrapper.vm.copilot.execute('reply_suggestion', '');
    const signal = useCaptain().processEvent.mock.calls[0][2].signal;
    await nextTick();
    expect(
      wrapper.findComponent({ name: 'CopilotReplyBottomPanel' }).exists()
    ).toBe(true);
    store.commit('selectChat', { ...REPLIABLE, id: 2 });
    await nextTick();
    expect(signal.aborted).toBe(true);
    expect(wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()).toBe(
      true
    );
    store.commit('selectChat', { ...REPLIABLE });
    await nextTick();
    resolveRequest({ message: 'Old conversation reply' });
    await pending;
    await nextTick();
    expect(wrapper.vm.copilot.isActive.value).toBe(false);
    expect(wrapper.vm.copilot.generatedContent.value).toBe('');
    expect(wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()).toBe(
      true
    );
    wrapper.unmount();
  });

  it('keeps Copilot on same-conversation updates and clears it on navigation', async () => {
    const { wrapper, store } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    await wrapper.vm.copilot.execute('reply_suggestion', '');
    store.commit('selectChat', { ...REPLIABLE, messages: [{ id: 5 }] });
    await nextTick();
    expect(wrapper.vm.copilot.isActive.value).toBe(true);
    store.commit('selectChat', { ...REPLIABLE, id: 2 });
    await nextTick();
    expect(wrapper.vm.copilot.isActive.value).toBe(false);
    expect(wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()).toBe(
      true
    );
    wrapper.unmount();
  });

  it.each(['mode', 'cancel', 'unmount'])(
    'aborts generation on %s and ignores the late result',
    async exit => {
      let resolveRequest;
      useCaptain().processEvent.mockImplementation(
        () =>
          new Promise(resolve => {
            resolveRequest = resolve;
          })
      );
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
      });
      const copilot = wrapper.vm.copilot;
      const pending = copilot.execute('reply_suggestion', '');
      const signal = useCaptain().processEvent.mock.calls[0][2].signal;
      await nextTick();
      if (exit === 'mode') {
        wrapper
          .findComponent({ name: 'ReplyTopPanel' })
          .vm.$emit('setReplyMode', REPLY_EDITOR_MODES.NOTE);
      } else if (exit === 'cancel') {
        wrapper
          .findComponent({ name: 'CopilotReplyBottomPanel' })
          .vm.$emit('cancel');
      } else {
        wrapper.unmount();
      }
      await nextTick();
      expect(signal.aborted).toBe(true);
      resolveRequest({ message: 'Late reply' });
      await pending;
      expect(copilot.isActive.value).toBe(false);
      expect(copilot.generatedContent.value).toBe('');
      if (exit !== 'unmount') {
        expect(
          wrapper.findComponent({ name: 'ReplyBottomPanel' }).exists()
        ).toBe(true);
        wrapper.unmount();
      }
    }
  );

  it('discards recorded audio without sending and keeps other attachments', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    const send = vi.spyOn(wrapper.vm, 'onSendReply');
    const attachment = { id: 'document', isVoiceMessage: false };
    await wrapper.setData({
      isRecordingAudio: true,
      hasRecordedAudio: true,
      recordingAudioState: 'stopped',
      recordingAudioDurationText: '00:12',
      attachedFiles: [attachment, { id: 'audio', isVoiceMessage: true }],
    });
    bottomPanel(wrapper).toggleAudioRecorder();
    await nextTick();
    expect(wrapper.vm.isRecordingAudio).toBe(false);
    expect(wrapper.vm.hasRecordedAudio).toBe(false);
    expect(wrapper.vm.recordingAudioDurationText).toBe('00:00');
    expect(wrapper.vm.recordingAudioState).toBe('');
    expect(wrapper.vm.attachedFiles).toEqual([attachment]);
    expect(send).not.toHaveBeenCalled();
    wrapper.unmount();
  });

  it('uses full-bleed chrome and keeps note amber', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    const bar = wrapper.get('.reply-box');
    expect(bar.classes()).toContain('bg-n-surface-1');
    expect(bar.classes()).not.toEqual(
      expect.arrayContaining(['mx-2', 'rounded-xl'])
    );
    expect(bottomPanel(wrapper).sendButtonText).toContain(
      'CONVERSATION.REPLYBOX.SEND'
    );
    await wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.NOTE);
    expect(bar.classes()).toContain('bg-n-solid-amber');
    expect(bar.classes()).not.toContain('bg-n-surface-1');
    wrapper.unmount();
  });

  it('uses touch placeholders in both modes', async () => {
    vi.stubGlobal(
      'matchMedia',
      vi.fn(query => ({
        matches: query === '(hover: none)',
        media: query,
        addEventListener: vi.fn(),
        removeEventListener: vi.fn(),
      }))
    );
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    expect(editor(wrapper).placeholder).toBe(
      'CONVERSATION.FOOTER.MSG_INPUT_TOUCH'
    );
    await wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.NOTE);
    expect(editor(wrapper).placeholder).toBe(
      'CONVERSATION.FOOTER.PRIVATE_MSG_INPUT_TOUCH'
    );
    wrapper.unmount();
    vi.unstubAllGlobals();
  });

  it('keeps composer placeholders on one truncated line on small screens', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
    });
    const editorComponent = wrapper.findComponent({
      name: 'WootMessageEditor',
    });

    expect(editorComponent.classes()).toEqual(
      expect.arrayContaining([
        'max-sm:[&_.empty-node::before]:max-w-full',
        'max-sm:[&_.empty-node::before]:overflow-hidden',
        'max-sm:[&_.empty-node::before]:text-ellipsis',
        'max-sm:[&_.empty-node::before]:whitespace-nowrap',
      ])
    );
    wrapper.unmount();
  });

  it('opens the shared center on Cloud with no templates and removes the loose Flow entry', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Whatsapp', provider: 'whatsapp_cloud' },
      templates: [],
    });
    expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(true);
    wrapper
      .findComponent({ name: 'ReplyBottomPanel' })
      .vm.$emit('selectWhatsappTemplate');
    await nextTick();
    expect(wrapper.findComponent(SendCenter).props('show')).toBe(true);
    expect(wrapper.findComponent({ name: 'WhatsappFlowSend' }).exists()).toBe(
      false
    );
    expect(wrapper.findComponent(WhatsappTemplates).props('show')).toBe(false);
  });

  it('keeps the request-contact-info picker separate from the unified toolbar action', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Whatsapp', provider: 'whatsapp_cloud' },
      templates: [],
    });
    wrapper
      .findComponent({ name: 'ReplyBottomPanel' })
      .vm.$emit('requestContactInfoTemplate');
    await nextTick();
    expect(wrapper.findComponent(SendCenter).props('show')).toBe(false);
    expect(wrapper.findComponent(WhatsappTemplates).props()).toMatchObject({
      show: true,
      requestContactInfoOnly: true,
    });
  });

  it('passes the selected conversation and reply context to the top panel', async () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Api' },
      chat: {
        id: 45,
        messages: [{ message_type: 0, private: false }],
      },
    });

    expect(topPanel(wrapper)).toMatchObject({
      conversationId: 45,
      mode: REPLY_EDITOR_MODES.REPLY,
    });
  });
  describe('Instagram incident restriction', () => {
    it('opens in note mode and restores only the private-note draft', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::Instagram' },
        isMetaMessageSendingDisabled: true,
        drafts: {
          'draft-1-REPLY': 'unsent public reply',
          'draft-1-NOTE': 'incident note',
        },
      });
      await nextTick();

      expect(topPanel(wrapper).mode).toBe(REPLY_EDITOR_MODES.NOTE);
      expect(topPanel(wrapper).isReplyRestricted).toBe(true);
      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
      expect(editor(wrapper).editorId).toBe('draft-1-NOTE');
      expect(wrapper.vm.message).toBe('incident note');
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
      expect(store.getters['draftMessages/get']('draft-1-REPLY')).toBe(
        'unsent public reply'
      );
    });

    it('preserves draft ownership when switching to a restricted conversation', async () => {
      const drafts = {
        'draft-1-REPLY': 'conversation A reply',
        'draft-1-NOTE': 'conversation A note',
        'draft-2-REPLY': 'conversation B reply',
        'draft-2-NOTE': 'conversation B note',
      };
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        inboxes: {
          1: { channel_type: 'Channel::WebWidget' },
          2: { channel_type: 'Channel::Instagram' },
        },
        drafts,
        isMetaMessageSendingDisabled: true,
      });
      await nextTick();

      store.commit('selectChat', { ...REPLIABLE, id: 2, inbox_id: 2 });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-2-NOTE',
        modelValue: 'conversation B note',
      });
      Object.entries(drafts).forEach(([key, message]) => {
        expect(store.getters['draftMessages/get'](key)).toBe(message);
      });
    });
  });

  describe.each(CHANNELS)('$name', ({ name, inbox }) => {
    it('locks the composer and hides template sends when a bot owns a pending conversation', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
      });

      expect(topPanel(wrapper).isReplyRestricted).toBe(true);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(false);
      expect(bottomPanel(wrapper).enableContentTemplates).toBe(false);
      // The note composer stays usable â€” this is a restriction, not a lockout.
      expect(topPanel(wrapper).isEditorDisabled).toBe(false);
    });

    it('opens directly in note mode when a bot already owns the pending conversation', () => {
      const { wrapper, store } = mountWith({
        inbox,
        chat: {
          can_reply: false,
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
      expect(topPanel(wrapper).isEditorDisabled).toBe(false);
    });

    it('opens in reply mode for every other conversation', () => {
      const { wrapper, store } = mountWith({ inbox });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.REPLY
      );
    });

    it.each(['open', 'resolved', 'snoozed'])(
      'leaves the composer open when a bot owns a %s conversation',
      status => {
        const { wrapper } = mountWith({
          inbox,
          chat: {
            status,
            meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
          },
        });

        expect(topPanel(wrapper).isReplyRestricted).toBe(false);
        expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(true);
      }
    );

    it('leaves the composer open when a human owns a pending conversation', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'User' },
        },
      });

      expect(topPanel(wrapper).isReplyRestricted).toBe(false);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(true);
    });

    it('matches the existing messaging-window rule when no bot is involved', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: { can_reply: false, status: 'resolved' },
      });

      const stillRepliable = exemptFromMessagingWindow(name);
      expect(topPanel(wrapper).isReplyRestricted).toBe(!stillRepliable);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(stillRepliable);
      // WhatsApp/API disable the editor and steer to templates; everywhere
      // else the composer falls back to a usable private note.
      expect(topPanel(wrapper).isEditorDisabled).toBe(stillRepliable);
    });
  });

  it('hides the template action when the inbox has no templates synced', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Whatsapp' },
      chat: { can_reply: false, status: 'open' },
      templates: [],
    });

    expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(false);
    expect(topPanel(wrapper).isReplyRestricted).toBe(false);
  });

  describe('drafts', () => {
    const DRAFTS = {
      'draft-1-REPLY': 'half typed reply',
      'draft-1-NOTE': 'a note',
    };

    it('loads the note draft while a bot owns the conversation', async () => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
        drafts: DRAFTS,
      });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-1-NOTE',
        modelValue: 'a note',
      });
    });

    it('leaves the saved reply draft intact and restores it on takeover', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
        drafts: DRAFTS,
      });
      await nextTick();
      expect(store.getters['draftMessages/get']('draft-1-REPLY')).toBe(
        'half typed reply'
      );

      store.commit('selectChat', {
        ...REPLIABLE,
        status: 'open',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-1-REPLY',
        modelValue: 'half typed reply',
      });
    });
  });

  it('offers content templates on Twilio WhatsApp when no bot owns the conversation', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::TwilioSms', medium: 'whatsapp' },
      chat: { can_reply: true, status: 'open' },
    });

    expect(bottomPanel(wrapper).enableContentTemplates).toBe(true);
  });

  describe('on selecting a conversation', () => {
    const selectChat = async chat => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
      });
      store.commit('selectChat', { ...REPLIABLE, id: 99, ...chat });
      await nextTick();
      return { wrapper, store };
    };

    it('switches to note mode when a bot owns a pending conversation', async () => {
      const { wrapper } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
    });

    it('stays in reply mode when a human owns a pending conversation', async () => {
      const { wrapper } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
    });

    it('closes an open template modal when a bot takes over the conversation', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::Whatsapp' },
      });
      wrapper
        .findComponent({ name: 'ReplyBottomPanel' })
        .vm.$emit('selectWhatsappTemplate');
      await nextTick();
      expect(wrapper.findComponent(SendCenter).props('show')).toBe(true);

      store.commit('selectChat', {
        ...REPLIABLE,
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });
      await nextTick();

      expect(wrapper.findComponent(SendCenter).props('show')).toBe(false);
    });

    it('returns to reply mode once the agent takes over', async () => {
      const { wrapper, store } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });
      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);

      store.commit('selectChat', {
        ...REPLIABLE,
        id: 99,
        status: 'open',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });
      await nextTick();

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
      expect(topPanel(wrapper).isReplyRestricted).toBe(false);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.REPLY
      );
    });

    it('keeps the agent in note mode after they chose it themselves', async () => {
      const { wrapper } = await selectChat({});
      wrapper
        .findComponent({ name: 'ReplyTopPanel' })
        .vm.$emit('setReplyMode', REPLY_EDITOR_MODES.NOTE);
      await nextTick();

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
    });

    it('mirrors the forced note mode into the draftMessages store', async () => {
      const { store } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });

      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
    });
  });
  describe('email quote flag', () => {
    const EMAIL_INBOX = {
      channel_type: 'Channel::Email',
      email: 'support@acme.inc',
    };
    const LAST_EMAIL = {
      id: 5,
      message_type: 0,
      content: 'Where is my order?',
      created_at: 1700000000,
      content_attributes: { email: { from: ['priya@example.com'] } },
    };
    const mountEmail = () =>
      mountWith({
        inbox: EMAIL_INBOX,
        chat: REPLIABLE,
        lastEmail: LAST_EMAIL,
        uiSettings: { channel_email_quoted_reply_enabled: true },
      });

    it('flags a reply that ends with the appended thread', () => {
      const { wrapper } = mountEmail();

      const payload = wrapper.vm.getMessagePayload('It ships today.');

      expect(payload.message).toContain('> Where is my order?');
      expect(payload.contentAttributes).toEqual({ email_quote_appended: true });
      wrapper.unmount();
    });

    it('marks the reply as unquoted when the agent disables the thread', () => {
      const { wrapper } = mountWith({
        inbox: EMAIL_INBOX,
        chat: REPLIABLE,
        lastEmail: LAST_EMAIL,
        uiSettings: { channel_email_quoted_reply_enabled: false },
      });

      const payload = wrapper.vm.getMessagePayload('It ships today.');

      expect(payload.message).toBe('It ships today.');
      expect(payload.contentAttributes).toEqual({
        email_quote_appended: false,
      });
      wrapper.unmount();
    });

    it('sends no flag on a private note', async () => {
      const { wrapper } = mountEmail();
      wrapper
        .findComponent({ name: 'ReplyTopPanel' })
        .vm.$emit('setReplyMode', REPLY_EDITOR_MODES.NOTE);
      await nextTick();

      const payload = wrapper.vm.getMessagePayload('Internal note');

      expect(payload.contentAttributes).toBeUndefined();
      wrapper.unmount();
    });
  });
});
