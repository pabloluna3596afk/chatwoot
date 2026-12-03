import { mount } from '@vue/test-utils';
import DeleteAttribute from '../DeleteAttribute.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';

it('requires the exact name and retains loading protection in the shared dialog', async () => {
  const wrapper = mount(DeleteAttribute, {
    props: {
      attribute: { attribute_display_name: 'DEMO Long attribute name' },
    },
    global: {
      stubs: {
        Dialog: {
          props: ['disableConfirmButton', 'isLoading'],
          template: '<div><slot /></div>',
          methods: { open() {} },
        },
      },
    },
  });
  expect(wrapper.getComponent(Dialog).props('disableConfirmButton')).toBe(true);
  await wrapper.getComponent(Input).setValue('Wrong name');
  expect(wrapper.getComponent(Dialog).props('disableConfirmButton')).toBe(true);
  await wrapper.getComponent(Input).setValue(' DEMO Long attribute name ');
  expect(wrapper.getComponent(Dialog).props('disableConfirmButton')).toBe(
    false
  );
  await wrapper.setProps({ isLoading: true });
  expect(wrapper.getComponent(Dialog).props('isLoading')).toBe(true);
  wrapper.getComponent(Dialog).vm.$emit('confirm');
  expect(wrapper.emitted('confirm')).toHaveLength(1);
  wrapper.getComponent(Dialog).vm.$emit('close');
  expect(wrapper.emitted('close')).toHaveLength(1);
  wrapper.unmount();
});
