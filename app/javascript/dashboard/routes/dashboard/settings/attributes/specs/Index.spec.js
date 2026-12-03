import { shallowMount, flushPromises } from '@vue/test-utils';
import { h } from 'vue';
import { createStore } from 'vuex';
import { createI18n } from 'vue-i18n';
import Index from '../Index.vue';
import AttributeListItem from 'dashboard/components-next/ConversationWorkflow/AttributeListItem.vue';
import es from 'dashboard/i18n/locale/es/attributesMgmt.json';

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('../../components/BaseSettingsHeader.vue', () => ({
  default: { template: '<div />' },
}));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: { value: { settings: {} } } }),
}));

it('translates type badges and duplicates every type using its API identifier', async () => {
  const records = [
    'text',
    'number',
    'currency',
    'percent',
    'link',
    'date',
    'list',
    'checkbox',
    'datetime',
    'multi_list',
  ].map((type, id) => ({
    id,
    attribute_display_type: type,
    attribute_model: 'conversation_attribute',
    attribute_display_name: `DEMO ${type}`,
    attribute_key: `demo_${type}`,
  }));
  const store = createStore({
    getters: {
      'attributes/getUIFlags': () => ({}),
      'attributes/getAttributesByModel': () => () => records,
      'inboxes/getInboxes': () => [],
    },
    actions: { 'attributes/get': vi.fn() },
  });
  const dispatch = vi.spyOn(store, 'dispatch').mockResolvedValue();
  const wrapper = shallowMount(Index, {
    global: {
      plugins: [
        store,
        createI18n({ legacy: false, locale: 'es', messages: { es } }),
      ],
      stubs: {
        SettingsLayout: {
          render() {
            return h('div', this.$slots.body());
          },
        },
      },
    },
  });
  const cards = wrapper.findAllComponents(AttributeListItem);
  expect(cards).toHaveLength(10);
  const currency = cards.find(
    card => card.props('attribute').attribute_display_type === 'currency'
  );
  expect(currency.props('attribute')).toMatchObject({
    type: 'Moneda',
    value: 'demo_currency',
    attribute_key: 'demo_currency',
    attribute_display_type: 'currency',
  });
  expect(
    cards
      .find(
        card => card.props('attribute').attribute_display_type === 'multi_list'
      )
      .props('attribute').type
  ).toBe('Lista multi-selección');
  cards.forEach(card => {
    card.vm.$emit('duplicate', card.props('attribute'));
  });
  await flushPromises();
  cards.forEach(card => {
    expect(dispatch).toHaveBeenCalledWith(
      'attributes/create',
      expect.objectContaining({
        attribute_display_type: card.props('attribute').attribute_display_type,
        attribute_display_name: `${card.props('attribute').attribute_display_name} (copia)`,
      })
    );
  });
  const item = shallowMount(AttributeListItem, {
    props: { attribute: currency.props('attribute') },
    global: {
      stubs: {
        SettingsListItem: {
          render() {
            return h('div', this.$slots.icon());
          },
        },
      },
    },
  });
  expect(item.findComponent({ name: 'Icon' }).props('icon')).toBe(
    'i-lucide-coins'
  );
  item.unmount();
  wrapper.unmount();
});
