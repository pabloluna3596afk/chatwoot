import { createStore } from 'vuex';
import module from '../copilotMessages';
import API from 'dashboard/api/captain/copilotMessages';

vi.mock('dashboard/api/captain/copilotMessages', () => ({
  default: { get: vi.fn() },
}));

describe('Copilot messages reconnect', () => {
  it('deduplicates HTTP and socket messages and rejects an older update', async () => {
    const store = createStore({
      getters: { getCurrentAccountId: () => 1 },
      modules: {
        copilotMessages: {
          ...module,
          state: { records: [], uiFlags: {}, meta: {} },
        },
      },
    });
    const original = {
      account_id: 1,
      id: 7,
      copilot_thread: { id: 2 },
      updated_at: 1,
      message: { content: 'Help' },
    };
    const stopped = {
      ...original,
      updated_at: 2,
      message: { content: 'Help', status: 'stopped' },
    };
    await store.dispatch('copilotMessages/upsert', stopped);
    API.get.mockResolvedValue({ data: { payload: [original] } });
    await store.dispatch('copilotMessages/get', 2);
    await store.dispatch('copilotMessages/upsert', original);
    await store.dispatch('copilotMessages/upsert', stopped);
    expect(store.getters['copilotMessages/getMessagesByThreadId'](2)).toEqual([
      stopped,
    ]);
    expect(store.getters['copilotMessages/getMessagesByThreadId'](3)).toEqual(
      []
    );
    await store.dispatch('copilotMessages/upsert', {
      ...stopped,
      account_id: 2,
      updated_at: 3,
    });
    expect(store.getters['copilotMessages/getMessagesByThreadId'](2)).toEqual(
      []
    );
  });
});
