import { mount, flushPromises } from '@vue/test-utils';
import ContactCustomAttributeItem from './ContactCustomAttributeItem.vue';
import OtherAttribute from 'dashboard/components-next/CustomAttributes/OtherAttribute.vue';

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: { contactId: 1 } }),
}));
const dispatch = vi.fn();
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));

it.each([
  ['formula', 'total_citas', 'number', 3],
  ['calendar', 'total_citas', 'number', 3],
  ['calendar', 'estado_proxima_cita', 'text', 'confirmed'],
  ['calendar', 'citas_canceladas', 'number', 2],
])(
  'MV-14: prevents editing and deleting %s field %s',
  async (managedBy, attributeKey, attributeDisplayType, value) => {
    const wrapper = mount(ContactCustomAttributeItem, {
      props: {
        attribute: {
          attributeKey,
          attributeDisplayType,
          attributeDisplayName: attributeKey,
          value,
          managedBy,
        },
        isEditingView: true,
      },
    });
    const field = wrapper.findComponent(OtherAttribute);
    expect(field.props('readOnly')).toBe(true);
    await field.vm.$emit('update', 99);
    expect(dispatch).not.toHaveBeenCalled();
    expect(wrapper.find('button').exists()).toBe(false);
  }
);

it('dispatches a civil date patch from the actual date input', async () => {
  const wrapper = mount(ContactCustomAttributeItem, {
    props: {
      attribute: {
        attributeKey: 'day',
        attributeDisplayType: 'date',
        attributeDisplayName: 'Day',
        value: '2026-12-01',
      },
    },
  });
  await wrapper.get('span.cursor-pointer').trigger('click');
  await wrapper.get('input').setValue('2026-12-02');
  await wrapper.get('input').trigger('keydown.enter');
  await flushPromises();
  expect(dispatch).toHaveBeenCalledWith('contacts/update', {
    id: 1,
    customAttributes: { day: '2026-12-02' },
  });
  wrapper.unmount();
});

it('edits multi_list from the shared contact selector as arrays, including the empty array', async () => {
  const ListAttribute = (
    await import('dashboard/components-next/CustomAttributes/ListAttribute.vue')
  ).default;
  const DropdownMenu = (
    await import('dashboard/components-next/dropdown-menu/DropdownMenu.vue')
  ).default;
  const attribute = {
    attributeKey: 'tags',
    attributeDisplayType: 'multi_list',
    attributeDisplayName: 'Tags',
    attributeValues: ['One', 'Two'],
    value: ['One'],
  };
  const wrapper = mount(ContactCustomAttributeItem, { props: { attribute } });
  const field = wrapper.getComponent(ListAttribute);
  await field.get('button').trigger('click');
  await field.getComponent(DropdownMenu).findAll('button')[1].trigger('click');
  await flushPromises();
  expect(dispatch).toHaveBeenCalledWith('contacts/update', {
    id: 1,
    customAttributes: { tags: ['One', 'Two'] },
  });
  await wrapper.setProps({ attribute: { ...attribute, value: ['One'] } });
  await field.get('button').trigger('click');
  await field.getComponent(DropdownMenu).findAll('button')[0].trigger('click');
  await flushPromises();
  expect(dispatch).toHaveBeenLastCalledWith('contacts/update', {
    id: 1,
    customAttributes: { tags: [] },
  });
  await wrapper.setProps({
    attribute: { ...attribute, managedBy: 'calendar' },
  });
  expect(field.get('button').element.disabled).toBe(true);
  wrapper.unmount();
});
