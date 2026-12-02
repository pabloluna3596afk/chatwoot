import { nextTick, ref, reactive } from 'vue';
import {
  flushPromises,
  shallowMount,
  enableAutoUnmount,
} from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import CopilotActionItemsAPI from 'dashboard/api/captain/copilotActionItems';
import CopilotThreadsAPI from 'dashboard/api/captain/copilotThreads';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import CopilotContainer from './CopilotContainer.vue';

enableAutoUnmount(afterEach);

const testState = vi.hoisted(() => ({
  dispatch: vi.fn(),
  refs: {},
  uiSettings: null,
  route: null,
  push: vi.fn(),
  replace: vi.fn(),
  messages: null,
}));

vi.mock('vue-router', () => ({
  useRoute: () => testState.route,
  useRouter: () => ({ push: testState.push, replace: testState.replace }),
}));
vi.mock('dashboard/composables/useCopilotAskBar', () => ({
  useCopilotAskBar: () => ({ hasCopilotPage: ref(true) }),
}));
vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
  useTrack: vi.fn(),
}));
vi.mock('dashboard/api/captain/copilotActionItems', () => ({
  default: {
    get: vi.fn().mockResolvedValue({ data: [] }),
    approve: vi.fn().mockResolvedValue({ data: { id: 7, status: 'approved' } }),
    reject: vi.fn().mockResolvedValue({ data: { id: 8, status: 'rejected' } }),
    update: vi.fn().mockResolvedValue({ data: { id: 7, status: 'pending' } }),
  },
}));
vi.mock('dashboard/api/captain/copilotThreads', () => ({
  default: { stop: vi.fn().mockResolvedValue({}) },
}));
vi.mock('dashboard/composables/useConfig', () => ({
  useConfig: () => ({ isEnterprise: true }),
}));
vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref: createRef } = await import('vue');
  const uiSettings = createRef({});
  testState.uiSettings = uiSettings;
  return {
    useUISettings: () => ({
      uiSettings,
      updateUISettings: settings => Object.assign(uiSettings.value, settings),
    }),
  };
});
vi.mock('@vueuse/core', () => ({
  useWindowSize: () => ({ width: ref(1024) }),
}));
vi.mock('dashboard/composables/store', async () => {
  const { ref: createRef } = await import('vue');
  const refs = {
    getCurrentUser: createRef({ id: 1 }),
    'captainAssistants/getRecords': createRef([{ id: 7 }]),
    'captainAssistants/getUIFlags': createRef({ fetchingList: false }),
    getCopilotAssistant: createRef(null),
    getSelectedChat: createRef({ id: 1 }),
    getLastEmailInSelectedChat: createRef({ message_type: 0 }),
    getCurrentAccountId: createRef(1),
    'accounts/getAccount': createRef(() => ({
      limits: {
        captain: { copilot: { total_count: 10, current_available: 7 } },
      },
    })),
    'accounts/isFeatureEnabledonAccount': createRef(() => true),
  };
  testState.refs = refs;

  return {
    useMapGetter: key => refs[key],
    useStore: () => ({
      dispatch: testState.dispatch,
      getters: {
        'copilotMessages/getMessagesByThreadId': threadId =>
          testState.messages[threadId] || (threadId ? [{ id: threadId }] : []),
      },
    }),
  };
});

const mountComponent = () =>
  shallowMount(CopilotContainer, {
    global: {
      directives: { onClickOutside: {} },
      stubs: {
        Transition: { template: '<div><slot /></div>' },
        Copilot: {
          name: 'Copilot',
          props: ['messages', 'onSendMessage', 'onStop'],
          template: '<div />',
        },
      },
    },
  });

describe('CopilotContainer', () => {
  it('stops the selected thread and refreshes its durable state', async () => {
    const wrapper = mountComponent();
    await flushPromises();
    wrapper
      .findComponent({ name: 'Copilot' })
      .vm.$emit('selectThread', { id: 42 });
    await flushPromises();
    await wrapper.findComponent({ name: 'Copilot' }).props('onStop')();
    expect(CopilotThreadsAPI.stop).toHaveBeenCalledWith(42);
    expect(testState.dispatch).toHaveBeenCalledWith('copilotMessages/get', 42);
  });

  it('refreshes the selected thread after reconnect and removes its listener on unmount', async () => {
    const wrapper = mountComponent();
    await flushPromises();
    wrapper
      .findComponent({ name: 'Copilot' })
      .vm.$emit('selectThread', { id: 42 });
    await flushPromises();
    testState.dispatch.mockClear();
    emitter.emit(BUS_EVENTS.WEBSOCKET_RECONNECT_COMPLETED);
    await flushPromises();
    expect(testState.dispatch).toHaveBeenCalledWith('copilotMessages/get', 42);
    wrapper.unmount();
    testState.dispatch.mockClear();
    emitter.emit(BUS_EVENTS.WEBSOCKET_RECONNECT_COMPLETED);
    await flushPromises();
    expect(testState.dispatch).not.toHaveBeenCalled();
  });
  beforeEach(() => {
    testState.messages = reactive({});
    testState.route = reactive({
      name: 'home',
      params: { accountId: 1 },
      fullPath: '/app/accounts/1/dashboard',
    });
    testState.push.mockReset();
    testState.replace.mockReset();
    testState.push.mockImplementation(async location => {
      if (typeof location === 'string') {
        testState.route.name = 'home';
        testState.route.params = { accountId: 1 };
      } else {
        testState.route.name = location.name;
        testState.route.params = location.params;
      }
    });
    testState.replace.mockImplementation(async location => {
      testState.route.name = location.name;
      testState.route.params = location.params;
    });
    testState.dispatch.mockReset();
    testState.dispatch.mockResolvedValue(undefined);
    vi.mocked(useAlert).mockClear();
    testState.refs.getCurrentAccountId.value = 1;
    testState.refs.getSelectedChat.value = { id: 1 };
    testState.refs.getCopilotAssistant.value = null;
    testState.refs['captainAssistants/getRecords'].value = [{ id: 7 }];
    testState.uiSettings.value = {
      is_copilot_panel_open: true,
      copilot_unread_count: 2,
    };
  });

  it.each(['panel', 'page', 'reload'])(
    'dismisses discovery when opening through %s',
    async entry => {
      testState.uiSettings.value.copilot_dot_dismissed = false;
      testState.uiSettings.value.copilot_active_thread_id = 23;
      testState.uiSettings.value.is_copilot_panel_open = entry === 'reload';
      if (entry === 'page') {
        testState.route.name = 'copilot_index';
        testState.route.params.threadId = '23';
      }
      mountComponent();
      await flushPromises();
      if (entry === 'panel') {
        expect(testState.uiSettings.value.copilot_dot_dismissed).toBe(false);
        testState.uiSettings.value.is_copilot_panel_open = true;
        await flushPromises();
      }
      expect(testState.uiSettings.value.copilot_dot_dismissed).toBe(true);
    }
  );

  it('does not accumulate unread counts from restored history, own messages or assistant replies', async () => {
    testState.uiSettings.value.is_copilot_panel_open = false;
    testState.uiSettings.value.copilot_active_thread_id = 23;
    testState.uiSettings.value.copilot_dot_dismissed = true;
    const wrapper = mountComponent();
    await flushPromises();
    testState.messages[23] = [{ id: 1, message_type: 'assistant' }];
    await flushPromises();
    testState.messages[23].push({ id: 2, message_type: 'user' });
    await flushPromises();
    testState.messages[23].push({ id: 3, message_type: 'assistant' });
    await flushPromises();
    wrapper.unmount();
    mountComponent();
    await flushPromises();
    expect(testState.uiSettings.value.copilot_unread_count).toBe(2);
    expect(testState.uiSettings.value.copilot_dot_dismissed).toBe(true);
  });

  it('keeps discovery dismissed across thread and account changes', async () => {
    testState.uiSettings.value.copilot_dot_dismissed = true;
    const wrapper = mountComponent();
    await flushPromises();
    wrapper
      .findComponent({ name: 'Copilot' })
      .vm.$emit('selectThread', { id: 42 });
    await flushPromises();
    testState.refs.getCurrentAccountId.value = 2;
    await flushPromises();
    expect(testState.uiSettings.value.copilot_dot_dismissed).toBe(true);
    expect(testState.uiSettings.value.copilot_unread_count).toBe(2);
  });

  it('minimizes without reopening or clearing the active thread and existing preferences', async () => {
    testState.uiSettings.value.is_contact_sidebar_open = true;
    testState.uiSettings.value.copilot_active_thread_id = 23;
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    await copilot.vm.$emit('close');
    await nextTick();

    expect(testState.uiSettings.value).toMatchObject({
      is_copilot_panel_open: false,
      is_contact_sidebar_open: true,
      copilot_active_thread_id: 23,
      copilot_unread_count: 2,
    });
    expect(wrapper.find('[role="dialog"]').exists()).toBe(false);
  });

  it('minimizes with Escape while preserving the active thread', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 23;
    const wrapper = mountComponent();

    window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
    await nextTick();

    expect(testState.uiSettings.value).toMatchObject({
      is_copilot_panel_open: false,
      copilot_active_thread_id: 23,
    });
    expect(wrapper.find('[role="dialog"]').exists()).toBe(false);
  });

  it('keeps the panel minimized when initialized from persisted settings', async () => {
    testState.uiSettings.value.is_copilot_panel_open = false;
    const wrapper = mountComponent();

    await nextTick();

    expect(wrapper.find('[role="dialog"]').exists()).toBe(false);
    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(false);
  });

  it.each(['copilot-launcher-button', 'copilot-sidepanel-button', 'askBar'])(
    'returns focus to %s after closing from the header',
    async entry => {
      const control = document.createElement(
        entry === 'askBar' ? 'input' : 'button'
      );
      const host = document.createElement('div');
      if (entry === 'askBar') host.setAttribute('data-copilot-ask-bar', '');
      else control.id = entry;
      host.append(control);
      document.body.append(host);
      try {
        const wrapper = mountComponent();
        await flushPromises();
        wrapper.findComponent({ name: 'Copilot' }).vm.$emit('close');
        await flushPromises();
        expect(testState.uiSettings.value.is_copilot_panel_open).toBe(false);
        expect(document.activeElement).toBe(control);
      } finally {
        host.remove();
      }
    }
  );

  it('leaves Copilot open when Escape has already been handled', async () => {
    mountComponent();
    const event = new KeyboardEvent('keydown', {
      key: 'Escape',
      cancelable: true,
    });
    event.preventDefault();
    window.dispatchEvent(event);
    await nextTick();
    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(true);
  });

  it('leaves Copilot open while a dialog handles Escape', async () => {
    const dialog = document.createElement('dialog');
    dialog.setAttribute('open', '');
    document.body.append(dialog);
    try {
      mountComponent();
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
      await nextTick();
      expect(testState.uiSettings.value.is_copilot_panel_open).toBe(true);
    } finally {
      dialog.remove();
    }
  });

  it('keeps the selected thread when the conversation changes', async () => {
    testState.uiSettings.value.copilot_active_thread_id = null;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotThreads/create'
        ? Promise.resolve({ id: 99 })
        : Promise.resolve()
    );
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const result = await copilot.props('onSendMessage')('Draft a reply');

    expect(result).toBe(true);
    expect(copilot.props('messages')).toEqual([{ id: 99 }]);

    testState.refs.getSelectedChat.value = { id: 2 };
    await nextTick();

    expect(copilot.props('messages')).toEqual([{ id: 99 }]);
  });

  it('creates a Copilot thread without an assistant id when none is available', async () => {
    testState.refs['captainAssistants/getRecords'].value = [];
    testState.uiSettings.value.copilot_active_thread_id = null;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotThreads/create'
        ? Promise.resolve({ id: 99 })
        : Promise.resolve()
    );
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    expect(await copilot.props('onSendMessage')('Help me')).toBe(true);

    expect(testState.dispatch).toHaveBeenCalledWith(
      'copilotThreads/create',
      expect.objectContaining({ message: 'Help me' })
    );
    const createCall = testState.dispatch.mock.calls.find(
      ([action]) => action === 'copilotThreads/create'
    );
    expect(createCall[1]).not.toHaveProperty('assistant_id');
  });

  it.each([
    [null, null, 7],
    [8, 7, 8],
    [99, 8, 8],
    [99, 99, 7],
  ])(
    'selects preference %s, inbox %s, then the first visible assistant',
    async (preferredId, inboxId, expectedId) => {
      testState.refs['captainAssistants/getRecords'].value = [
        { id: 7 },
        { id: 8 },
      ];
      testState.refs.getCopilotAssistant.value = inboxId
        ? { id: inboxId }
        : null;
      testState.uiSettings.value.preferred_captain_assistant_id = preferredId;
      testState.dispatch.mockImplementation(action =>
        action === 'copilotThreads/create'
          ? Promise.resolve({ id: 99 })
          : Promise.resolve()
      );
      const wrapper = mountComponent();
      await flushPromises();
      const copilot = wrapper.findComponent({ name: 'Copilot' });

      expect(await copilot.props('onSendMessage')('Help me')).toBe(true);
      expect(testState.dispatch).toHaveBeenCalledWith(
        'copilotThreads/create',
        expect.objectContaining({ assistant_id: expectedId })
      );
    }
  );

  it('selects only listed assistants across account A to B to A', async () => {
    testState.uiSettings.value.preferred_captain_assistant_id = 7;
    testState.refs.getCopilotAssistant.value = { id: 7 };
    testState.dispatch.mockImplementation(action =>
      action === 'copilotThreads/create'
        ? Promise.resolve({ id: 99 })
        : Promise.resolve()
    );
    const wrapper = mountComponent();
    await flushPromises();
    await [
      [1, 7],
      [2, 20],
      [1, 7],
    ].reduce(async (previous, [accountId, assistantId]) => {
      await previous;
      testState.refs.getCurrentAccountId.value = accountId;
      testState.refs['captainAssistants/getRecords'].value = [
        { id: assistantId },
      ];
      testState.uiSettings.value.copilot_active_threads = {};
      await flushPromises();
      const copilot = wrapper.findComponent({ name: 'Copilot' });
      copilot.vm.$emit('reset');
      await flushPromises();
      await copilot.props('onSendMessage')('Help me');
      const calls = testState.dispatch.mock.calls.filter(
        ([action]) => action === 'copilotThreads/create'
      );
      expect(calls.at(-1)[1].assistant_id).toBe(assistantId);
    }, Promise.resolve());
  });

  it('keeps the floating panel available with or without a selected conversation', async () => {
    const wrapper = mountComponent();

    expect(wrapper.find('[role="dialog"]').exists()).toBe(true);

    testState.refs.getSelectedChat.value = null;
    await nextTick();

    expect(wrapper.find('[role="dialog"]').exists()).toBe(true);
  });

  it('retains a thread created while the selected conversation changes', async () => {
    testState.uiSettings.value.copilot_active_thread_id = null;
    let resolveRequest;
    testState.dispatch.mockImplementation(action => {
      if (action !== 'copilotThreads/create') return Promise.resolve();
      return new Promise(resolve => {
        resolveRequest = resolve;
      });
    });
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const sendPromise = copilot.props('onSendMessage')('Draft a reply');
    await nextTick();
    testState.refs.getSelectedChat.value = { id: 2 };
    await nextTick();
    resolveRequest({ id: 99 });

    expect(await sendPromise).toBe(true);

    expect(copilot.props('messages')).toEqual([{ id: 99 }]);
  });

  it('keeps a successful send when loading action items fails', async () => {
    testState.uiSettings.value.copilot_active_thread_id = null;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotThreads/create'
        ? Promise.resolve({ id: 99 })
        : Promise.resolve()
    );
    vi.mocked(CopilotActionItemsAPI.get).mockRejectedValueOnce(
      new Error('Could not load action items')
    );
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const result = await copilot.props('onSendMessage')('Draft a reply');

    expect(result).toBe(true);
    expect(copilot.props('messages')).toEqual([{ id: 99 }]);
  });

  it('reports a failed send', async () => {
    testState.uiSettings.value.copilot_active_thread_id = null;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotThreads/create'
        ? Promise.reject(new Error('Could not send'))
        : Promise.resolve()
    );
    const wrapper = mountComponent();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const result = await copilot.props('onSendMessage')('Draft a reply');

    expect(result).toBe(false);
  });

  it('sends the thread id when approving, rejecting and editing a proposal', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 40;
    const wrapper = mountComponent();
    await flushPromises();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    copilot.vm.$emit('approveAction', 7);
    copilot.vm.$emit('rejectAction', 8);
    copilot.vm.$emit('editAction', {
      id: 7,
      payload: { label_name: 'Urgente' },
    });
    await flushPromises();

    expect(CopilotActionItemsAPI.approve).toHaveBeenCalledWith(7, 40);
    expect(CopilotActionItemsAPI.reject).toHaveBeenCalledWith(8, 40);
    expect(CopilotActionItemsAPI.update).toHaveBeenCalledWith(
      7,
      { label_name: 'Urgente' },
      40
    );
  });

  it('starts a new thread when the remembered one no longer exists', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 40;
    const notFound = new Error('');
    notFound.response = { status: 404 };
    testState.dispatch.mockImplementation(action => {
      if (action === 'copilotMessages/create') return Promise.reject(notFound);
      if (action === 'copilotThreads/create')
        return Promise.resolve({ id: 77 });
      return Promise.resolve();
    });
    vi.mocked(CopilotActionItemsAPI.get).mockResolvedValue({ data: [] });
    const wrapper = mountComponent();
    await flushPromises();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const result = await copilot.props('onSendMessage')('How many open chats?');

    expect(result).toBe(true);
    expect(testState.dispatch).toHaveBeenCalledWith(
      'copilotThreads/create',
      expect.objectContaining({ message: 'How many open chats?' })
    );
    expect(testState.uiSettings.value.copilot_active_thread_id).toBe(77);
    expect(useAlert).not.toHaveBeenCalled();
  });

  it('still reports other send failures without creating a new thread', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 40;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotMessages/create'
        ? Promise.reject(
            Object.assign(new Error('Server'), { response: { status: 500 } })
          )
        : Promise.resolve()
    );
    const wrapper = mountComponent();
    await flushPromises();
    const copilot = wrapper.findComponent({ name: 'Copilot' });

    const result = await copilot.props('onSendMessage')('Hello');

    expect(result).toBe(false);
    expect(testState.dispatch).not.toHaveBeenCalledWith(
      'copilotThreads/create',
      expect.anything()
    );
  });

  it('silently clears a legacy thread that is missing from the current account', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 23;
    const notFound = new Error('Not found');
    notFound.response = { status: 404 };
    testState.dispatch.mockImplementation(action =>
      action === 'copilotMessages/get'
        ? Promise.reject(notFound)
        : Promise.resolve()
    );

    const wrapper = mountComponent();
    await flushPromises();
    await nextTick();

    expect(testState.dispatch).toHaveBeenCalledWith('copilotMessages/get', 23);
    expect(testState.uiSettings.value).toMatchObject({
      copilot_active_thread_id: null,
      copilot_active_threads: { 1: null },
    });
    expect(useAlert).not.toHaveBeenCalled();
    expect(
      wrapper.findComponent({ name: 'Copilot' }).props('messages')
    ).toEqual([]);

    wrapper.unmount();
    mountComponent();
    await flushPromises();

    expect(
      testState.dispatch.mock.calls.filter(
        ([action]) => action === 'copilotMessages/get'
      )
    ).toEqual([['copilotMessages/get', 23]]);
  });

  it('migrates a valid legacy thread to its account before switching accounts', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 23;
    const wrapper = mountComponent();

    await flushPromises();
    testState.refs.getCurrentAccountId.value = 2;
    await flushPromises();

    expect(testState.uiSettings.value.copilot_active_threads).toEqual({
      1: 23,
    });
    expect(
      testState.dispatch.mock.calls.filter(
        ([action]) => action === 'copilotMessages/get'
      )
    ).toEqual([['copilotMessages/get', 23]]);
    expect(
      wrapper.findComponent({ name: 'Copilot' }).props('messages')
    ).toEqual([]);
  });

  it('restores a different active thread for each account', async () => {
    testState.uiSettings.value.copilot_active_threads = { 1: 23, 2: 45 };
    testState.dispatch.mockResolvedValue(undefined);
    const wrapper = mountComponent();

    await nextTick();
    testState.refs.getCurrentAccountId.value = 2;
    await nextTick();
    await nextTick();

    expect(testState.dispatch).toHaveBeenCalledWith('copilotMessages/get', 23);
    expect(testState.dispatch).toHaveBeenCalledWith('copilotMessages/get', 45);
    expect(
      wrapper.findComponent({ name: 'Copilot' }).props('messages')
    ).toEqual([{ id: 45 }]);
  });
});

describe('Copilot page navigation', () => {
  beforeEach(() => {
    testState.refs.getCurrentAccountId.value = 1;
    testState.refs['captainAssistants/getRecords'].value = [{ id: 7 }];
    testState.dispatch.mockReset();
    testState.route = reactive({
      name: 'home',
      params: { accountId: 1 },
      fullPath: '/app/accounts/1/dashboard',
    });
    testState.uiSettings.value = { is_copilot_panel_open: true };
    testState.dispatch.mockResolvedValue(undefined);
    testState.dispatch.mockImplementation(async action =>
      action === 'copilotThreads/create' ? { id: 42 } : undefined
    );
    testState.push.mockImplementation(async location => {
      testState.route.name =
        typeof location === 'string' ? 'home' : location.name;
      testState.route.params =
        typeof location === 'string' ? { accountId: 1 } : location.params;
    });
    testState.replace.mockImplementation(async location => {
      testState.route.name = location.name;
      testState.route.params = location.params;
    });
  });

  it('sends an ask-bar question through our thread action without stale conversation context and updates the URL', async () => {
    const wrapper = mountComponent();
    await flushPromises();
    emitter.emit('copilot_ask', 'Find urgent conversations');
    await flushPromises();
    expect(testState.dispatch).toHaveBeenCalledWith('copilotThreads/create', {
      assistant_id: 7,
      conversation_id: undefined,
      message: 'Find urgent conversations',
    });
    expect(testState.route.params.threadId).toBe(42);
    expect(
      wrapper.findComponent({ name: 'Copilot' }).attributes('is-expanded')
    ).toBe('true');
  });

  it('expands and shrinks the same chat without creating another thread', async () => {
    testState.uiSettings.value.copilot_active_thread_id = 23;
    const wrapper = mountComponent();
    await flushPromises();
    const copilot = wrapper.findComponent({ name: 'Copilot' });
    await copilot.vm.$emit('toggleExpand');
    await flushPromises();
    expect(testState.route.params.threadId).toBe(23);
    await copilot.vm.$emit('toggleExpand');
    await flushPromises();
    expect(testState.route.name).toBe('home');
    expect(testState.uiSettings.value.copilot_active_thread_id).toBe(23);
    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(true);
    expect(testState.dispatch).not.toHaveBeenCalledWith(
      'copilotThreads/create',
      expect.anything()
    );
  });

  it('restores the URL thread instead of the remembered thread on reload', async () => {
    testState.route.name = 'copilot_index';
    testState.route.params.threadId = '42';
    testState.uiSettings.value.copilot_active_threads = { 1: 23 };
    testState.uiSettings.value.copilot_active_thread_id = 23;
    mountComponent();
    await flushPromises();
    expect(testState.dispatch).toHaveBeenCalledWith(
      'copilotMessages/get',
      '42'
    );
    expect(testState.uiSettings.value.copilot_active_thread_id).toBe('42');
  });

  it('keeps the current URL thread when an earlier navigation finishes later', async () => {
    testState.route.name = 'copilot_index';
    testState.route.params.threadId = '23';
    testState.route.fullPath = '/app/accounts/1/copilot/23';
    const wrapper = mountComponent();
    await flushPromises();
    let resolveRequest;
    testState.dispatch.mockImplementation(action =>
      action === 'copilotMessages/get'
        ? new Promise(resolve => {
            resolveRequest = resolve;
          })
        : Promise.resolve()
    );
    testState.route.params.threadId = '42';
    testState.route.fullPath = '/app/accounts/1/copilot/42';
    await nextTick();
    testState.route.params.threadId = '23';
    testState.route.fullPath = '/app/accounts/1/copilot/23';
    await nextTick();
    resolveRequest();
    await flushPromises();

    expect(testState.route.params.threadId).toBe('23');
    expect(testState.uiSettings.value.copilot_active_thread_id).toBe('23');
    expect(
      wrapper.findComponent({ name: 'Copilot' }).props('messages')
    ).toEqual([{ id: '23' }]);
  });
});

describe('Copilot allowance', () => {
  it.each([
    [{ copilot: { total_count: 10, current_available: 0 } }, '0'],
    [{ copilot: { total_count: -1, current_available: -1 } }, '-1'],
    [{ responses: { total_count: 12, current_available: 4 } }, '4'],
  ])(
    'uses the real allowance including the entitlement legacy fallback (%o)',
    async (captain, expected) => {
      testState.refs['accounts/getAccount'].value = () => ({
        limits: { captain },
      });
      const wrapper = mountComponent();
      await flushPromises();
      expect(
        wrapper.findComponent({ name: 'Copilot' }).attributes('remaining')
      ).toBe(expected);
    }
  );
});
