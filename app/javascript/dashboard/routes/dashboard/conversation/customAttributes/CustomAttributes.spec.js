import { ref } from 'vue';
import { mount, flushPromises } from '@vue/test-utils';
import { useStore, useStoreGetters } from 'dashboard/composables/store';
import CustomAttributes from './CustomAttributes.vue';
import CustomAttribute from 'dashboard/components/CustomAttribute.vue';

vi.mock('dashboard/composables/store');
vi.mock('dashboard/composables');
vi.mock('vue-router', () => ({ useRoute: () => ({ params: {} }) }));
vi.mock('dashboard/composables/useUISettings', () => ({
  SYSTEM_CATEGORY_SLUG: 'system',
  attributeCategorySlug: () => 'default',
  useUISettings: () => ({
    uiSettings: ref({}),
    updateUISettings: vi.fn(),
    isConversationSidebarCategoryVisible: () => true,
    conversationSidebarCategoryOrder: () => [],
  }),
}));

it('requests deletion of only the selected key from a stale conversation', async () => {
  const dispatch = vi.fn().mockResolvedValue(undefined);
  useStore.mockReturnValue({ dispatch });
  useStoreGetters.mockReturnValue({
    getSelectedChat: ref({
      id: 42,
      custom_attributes: { remove: 'old', keep: 'stale' },
    }),
    'attributes/getAttributesByModel': ref(() => [
      {
        attribute_key: 'remove',
        attribute_display_type: 'text',
        attribute_display_name: 'Remove',
      },
    ]),
  });
  const wrapper = mount(CustomAttributes, {
    props: { attributeFrom: 'conversation' },
    global: {
      stubs: {
        CustomAttribute: true,
        Draggable: {
          props: ['list'],
          template:
            '<div><template v-for="element in list"><slot name="item" :element="element" /></template></div>',
        },
      },
    },
  });
  wrapper.findComponent(CustomAttribute).vm.$emit('delete', 'remove');
  await flushPromises();
  expect(dispatch).toHaveBeenCalledWith('deleteCustomAttributes', {
    conversationId: 42,
    customAttributes: ['remove'],
  });
  wrapper.unmount();
});
