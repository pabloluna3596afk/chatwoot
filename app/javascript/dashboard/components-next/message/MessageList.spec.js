import { computed } from 'vue';
import { mount } from '@vue/test-utils';
import { nextTick } from 'vue';
import MessageList from './MessageList.vue';
import MessageApi from 'dashboard/api/inbox/message.js';

const account = { id: 1, locale: 'en', settings: { auto_translate: true } };
let featureEnabled = true;
let conversationId = 42;
let translationDisabled = false;

vi.mock('dashboard/composables/store.js', () => ({
  useMapGetter: key =>
    computed(() => {
      if (key === 'getSelectedChat') {
        return {
          id: conversationId,
          additional_attributes: {
            auto_translate_disabled: translationDisabled,
          },
        };
      }
      return () => featureEnabled;
    }),
}));

vi.mock('./Message.vue', () => ({ default: { template: '<div />' } }));

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: computed(() => account) }),
}));

vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ uiSettings: computed(() => ({ locale: 'en' })) }),
}));

vi.mock('dashboard/composables/useDarkMode', () => ({
  useDarkMode: () => ({ isDark: computed(() => false) }),
}));

vi.mock('dashboard/composables/useChatCanvas', () => ({
  useChatCanvas: () => ({
    currentCanvasId: computed(() => null),
    currentCanvasColorId: computed(() => 'original'),
  }),
}));

vi.mock('dashboard/helper/chatSkin', () => ({ chatPanelStyle: () => ({}) }));

vi.mock('dashboard/composables/useTransformKeys', () => ({
  useCamelCase: value => value,
}));

vi.mock('dashboard/api/inbox/message.js', () => ({
  default: { autoTranslate: vi.fn(() => Promise.resolve()) },
}));

const incomingMessage = id => ({
  id,
  content: `Message ${id}`,
  message_type: 0,
  private: false,
  content_attributes: {},
});

const render = messages =>
  mount(MessageList, {
    props: { currentUserId: 7, messages },
    global: {
      stubs: {
        Message: true,
      },
      mocks: {
        $t: key => key,
      },
    },
  });

describe('MessageList automatic translation', () => {
  beforeEach(() => {
    featureEnabled = true;
    conversationId = 42;
    translationDisabled = false;
    MessageApi.autoTranslate.mockClear();
  });

  it('does not request translations when the account feature is off', async () => {
    featureEnabled = false;
    render([incomingMessage(1)]);
    await nextTick();

    expect(MessageApi.autoTranslate).not.toHaveBeenCalled();
  });

  it('does not request translations when switched off for this conversation', async () => {
    translationDisabled = true;
    render([incomingMessage(1)]);
    await nextTick();

    expect(MessageApi.autoTranslate).not.toHaveBeenCalled();
  });

  it('requests at most 20 untranslated incoming messages once per view', async () => {
    const messages = Array.from({ length: 25 }, (_, index) =>
      incomingMessage(index + 1)
    );
    const wrapper = render(messages);
    await nextTick();

    expect(MessageApi.autoTranslate).toHaveBeenCalledTimes(1);
    expect(MessageApi.autoTranslate).toHaveBeenCalledWith(
      42,
      Array.from({ length: 20 }, (_, index) => index + 6)
    );

    await wrapper.setProps({ messages: [...messages] });
    expect(MessageApi.autoTranslate).toHaveBeenCalledTimes(1);
  });

  it('does not automatically request messages already pending or failed', async () => {
    render([
      {
        ...incomingMessage(1),
        content_attributes: { translation_status: 'pending' },
      },
      {
        ...incomingMessage(2),
        content_attributes: { translation_status: 'failed' },
      },
    ]);
    await nextTick();

    expect(MessageApi.autoTranslate).not.toHaveBeenCalled();
  });
});

describe('MessageList minute grouping', () => {
  beforeEach(() => {
    featureEnabled = false;
  });

  it.each([
    [1795125601, 1795125659, true],
    [1795125659, 1795125660, false],
    [1795125659, 1795129201, false],
  ])('groups timestamps %s and %s: %s', (first, second, grouped) => {
    const wrapper = render([
      { id: 1, senderId: 9, messageType: 1, createdAt: first, content: 'A' },
      { id: 2, senderId: 9, messageType: 1, createdAt: second, content: 'B' },
    ]);
    const messages = wrapper.findAllComponents({ name: 'Message' });
    expect(messages[0].attributes('group-with-next')).toBe(String(grouped));
    expect(messages[1].attributes('group-with-next')).toBe('false');
  });

  it('ignores a hidden message when deciding the timestamp of the last visible one', () => {
    const wrapper = render([
      {
        id: 1,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125601,
        content: 'Visible',
      },
      {
        id: 2,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125602,
        content: '',
        contentAttributes: {},
      },
    ]);
    const messages = wrapper.findAllComponents({ name: 'Message' });
    expect(messages[0].attributes('group-with-next')).toBe('false');
  });

  it('still groups with the next visible message past a hidden one', () => {
    const wrapper = render([
      {
        id: 1,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125601,
        content: 'A',
      },
      {
        id: 2,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125602,
        content: '',
      },
      {
        id: 3,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125603,
        content: 'B',
      },
    ]);
    const messages = wrapper.findAllComponents({ name: 'Message' });
    expect(messages[0].attributes('group-with-next')).toBe('true');
  });

  it('does not group a private note with a public reply', () => {
    const wrapper = render([
      {
        id: 1,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125601,
        private: true,
        content: 'Nota',
      },
      {
        id: 2,
        senderId: 9,
        messageType: 1,
        createdAt: 1795125602,
        private: false,
        content: 'Respuesta',
      },
    ]);
    expect(
      wrapper
        .findAllComponents({ name: 'Message' })[0]
        .attributes('group-with-next')
    ).toBe('false');
  });
});
