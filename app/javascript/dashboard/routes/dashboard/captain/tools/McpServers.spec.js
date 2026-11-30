import { shallowMount, flushPromises } from '@vue/test-utils';
import McpServers from './McpServers.vue';
import McpServersAPI from 'dashboard/api/captain/mcpServers';

vi.mock('dashboard/api/captain/mcpServers', () => ({
  default: { get: vi.fn() },
}));
vi.mock('vue-router', async importOriginal => ({
  ...(await importOriginal()),
  useRoute: () => ({ params: { assistantId: '7' }, query: {} }),
  useRouter: () => ({ replace: vi.fn() }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

describe('McpServers', () => {
  it('loads servers without a commercial feature flag', async () => {
    McpServersAPI.get.mockResolvedValue({ data: { payload: [] } });
    const wrapper = shallowMount(McpServers);
    await flushPromises();
    expect(McpServersAPI.get).toHaveBeenCalledWith(
      expect.objectContaining({ assistantId: '7' })
    );
    wrapper.unmount();
  });
});
