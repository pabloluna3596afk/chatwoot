import { nextTick, ref } from 'vue';
import {
  shallowMount,
  enableAutoUnmount,
  flushPromises,
} from '@vue/test-utils';
import { createStore } from 'vuex';
import conversations from 'dashboard/store/modules/conversations';
import ConversationApi from 'dashboard/api/inbox/conversation';
import EmptyState from './EmptyState.vue';

vi.mock('dashboard/api/inbox/conversation', () => ({
  default: { get: vi.fn(), filter: vi.fn() },
}));
vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin: ref(false) }),
}));
vi.mock('dashboard/composables/useCopilotAskBar', () => ({
  useCopilotAskBar: () => ({ showAskBar: ref(false) }),
}));

enableAutoUnmount(afterEach);

describe.each([
  ['fetchAllConversations', 'get'],
  ['fetchFilteredConversations', 'filter'],
])('EmptyState during %s', (action, method) => {
  let store;
  let wrapper;
  let resolveRequest;

  beforeEach(() => {
    store = createStore({
      ...conversations,
      state: {
        ...conversations.state,
        allConversations: [],
        conversationFilters: { page: 1 },
      },
      getters: {
        ...conversations.getters,
        'inboxes/getInboxes': () => [{ id: 1 }],
        'inboxes/getUIFlags': () => ({ isFetching: false }),
      },
      actions: {
        ...conversations.actions,
        'conversationStats/onListRequestStarted': vi.fn(),
        'conversationStats/set': vi.fn(),
        'conversationLabels/setBulkConversationLabels': vi.fn(),
        'conversationPage/setCurrentPage': vi.fn(),
        'conversationPage/setEndReached': vi.fn(),
      },
      mutations: {
        ...conversations.mutations,
        'contacts/SET_CONTACTS': vi.fn(),
      },
    });
    ConversationApi[method].mockImplementation(
      () =>
        new Promise(resolve => {
          resolveRequest = () => {
            const data = { payload: [], meta: {} };
            resolve({ data: method === 'get' ? { data } : data });
          };
        })
    );
    wrapper = shallowMount(EmptyState, {
      global: {
        plugins: [store],
        stubs: {
          WootLoadingState: {
            props: ['message'],
            template: '<p role="status">{{ message }}</p>',
          },
          EmptyStateMessage: {
            props: ['message'],
            template: '<p>{{ message }}</p>',
          },
        },
      },
    });
  });

  it('shows loading on the first page and clears it when the request finishes', async () => {
    expect(wrapper.text()).toContain('CONVERSATION.LOADING_CONVERSATIONS');
    const request = store.dispatch(action, { page: 1 });
    await flushPromises();
    expect(wrapper.text()).toContain('CONVERSATION.LOADING_CONVERSATIONS');
    resolveRequest();
    await request;
    await nextTick();
    expect(wrapper.text()).toContain('CONVERSATION.NO_MESSAGE_1');
    expect(wrapper.find('[role="status"]').exists()).toBe(false);
  });

  it('keeps the right panel stable while the next page loads', async () => {
    store.state.allConversations = [{ id: 1, messages: [] }];
    store.commit('CLEAR_LIST_LOADING_STATUS');
    await nextTick();
    const content = wrapper.html();
    store.state.conversationFilters.page = 2;
    const request = store.dispatch(action, { page: 2 });
    await flushPromises();
    expect(store.getters.getChatListLoadingStatus).toBe(true);
    expect(wrapper.html()).toBe(content);
    expect(wrapper.text()).not.toContain('CONVERSATION.LOADING_CONVERSATIONS');
    resolveRequest();
    await request;
  });

  it('shows loading again on a filter or inbox change even with cached conversations', async () => {
    store.state.allConversations = [{ id: 1, messages: [] }];
    store.commit('SET_LIST_LOADING_STATUS', 2);
    store.commit('CLEAR_LIST_LOADING_STATUS');
    await nextTick();
    expect(wrapper.text()).toContain('CONVERSATION.SELECT_A_CONVERSATION');
    const request = store.dispatch(action, { page: 1 });
    await flushPromises();
    expect(wrapper.text()).toContain('CONVERSATION.LOADING_CONVERSATIONS');
    resolveRequest();
    await request;
    await nextTick();
    expect(wrapper.text()).toContain('CONVERSATION.SELECT_A_CONVERSATION');
  });
});
