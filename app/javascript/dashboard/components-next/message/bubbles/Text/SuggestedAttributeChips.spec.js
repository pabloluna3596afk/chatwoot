import { mount, flushPromises } from '@vue/test-utils';
import { ref } from 'vue';
import SuggestedAttributeChips from './SuggestedAttributeChips.vue';

const dispatch = vi.fn();
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch }),
  useMapGetter: () =>
    ref({
      id: 1,
      contact_id: 2,
      custom_attributes: { amount: 'invalid history' },
    }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

it.each(['contact', 'conversation'])(
  'sends only the suggested civil date for %s',
  async target => {
    const wrapper = mount(SuggestedAttributeChips, {
      props: {
        suggestions: [
          {
            target,
            key: 'day',
            label: 'Day',
            value: '2026-12-01',
            hasField: true,
          },
        ],
      },
    });
    await wrapper.get('button').trigger('click');
    await flushPromises();
    expect(dispatch).toHaveBeenCalledWith(
      target === 'contact'
        ? 'contacts/update'
        : 'conversation/updateCustomAttributes',
      {
        ...(target === 'contact' ? { id: 2 } : { conversationId: 1 }),
        customAttributes: { day: '2026-12-01' },
      }
    );
    wrapper.unmount();
  }
);
