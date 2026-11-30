import { createMemoryHistory, createRouter } from 'vue-router';
import { routes } from '../routes';

vi.mock('../Index.vue', () => ({ default: { template: '<div />' } }));

describe('Copilot routes', () => {
  it('accepts numeric saved threads and rejects other path segments', () => {
    const router = createRouter({ history: createMemoryHistory(), routes });
    expect(router.resolve('/app/accounts/1/copilot/42').name).toBe(
      'copilot_index'
    );
    expect(router.resolve('/app/accounts/1/copilot').name).toBe(
      'copilot_index'
    );
    expect(
      router.resolve('/app/accounts/1/copilot/not-a-thread').matched
    ).toHaveLength(0);
  });
  it('lets custom roles expand under the existing Captain gate', () => {
    expect(routes[0].meta.permissions).toContain('custom_role');
    expect(routes[0].meta.featureFlag).toBe('captain_integration');
  });
});
