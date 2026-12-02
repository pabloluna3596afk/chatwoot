import { mount, flushPromises } from '@vue/test-utils';
import OtherAttribute from '../OtherAttribute.vue';
import CustomAttribute from 'dashboard/components/CustomAttribute.vue';

describe('zero values in attribute editors', () => {
  it.each(['number', 'currency', 'percent'])(
    'displays and saves numeric zero for %s in the contact editor',
    async type => {
      const wrapper = mount(OtherAttribute, {
        props: {
          attribute: {
            attributeDisplayName: 'Amount',
            attributeDisplayType: type,
            value: 0,
          },
        },
      });
      expect(wrapper.text()).toContain('0');
      expect(wrapper.find('.opacity-0').exists()).toBe(false);
      await wrapper.get('[role=button]').trigger('keydown.enter');
      expect(wrapper.get('input').element.value).toBe('0');
      await wrapper.get('input').trigger('keyup.enter');
      await flushPromises();
      expect(wrapper.emitted('update')).toBeUndefined();
      expect(wrapper.find('input').exists()).toBe(true);
      await wrapper.get('input').setValue('2');
      await wrapper.get('input').setValue('0');
      await wrapper.get('input').trigger('keydown.enter');
      await flushPromises();
      expect(wrapper.emitted('update')[0]).toEqual([0]);
      wrapper.unmount();
    }
  );

  it.each(['number', 'currency', 'percent'])(
    'displays and saves zero for %s in the conversation editor',
    async attributeType => {
      const wrapper = mount(CustomAttribute, {
        props: {
          label: 'Amount',
          attributeKey: 'amount',
          attributeType,
          value: 0,
          showActions: true,
        },
      });
      expect(wrapper.text()).toContain('0');
      await wrapper.get('[role=button]').trigger('keydown.enter');
      expect(wrapper.get('input').element.value).toBe('0');
      await wrapper.get('input').trigger('keyup.enter');
      await flushPromises();
      expect(wrapper.emitted('update')).toBeUndefined();
      expect(wrapper.find('input').exists()).toBe(true);
      await wrapper.get('input').trigger('keydown.enter');
      await flushPromises();
      expect(wrapper.emitted('update')[0]).toEqual(['amount', 0]);
      wrapper.unmount();
    }
  );

  it('keeps a managed zero read-only and refreshes an unfocused value to zero', async () => {
    const wrapper = mount(OtherAttribute, {
      props: {
        attribute: { attributeDisplayType: 'number', value: 7 },
        readOnly: true,
      },
    });
    await wrapper.setProps({
      attribute: { attributeDisplayType: 'number', value: 0 },
    });
    await wrapper.get('[role=button]').trigger('keydown.enter');
    expect(wrapper.find('input').exists()).toBe(false);
    expect(wrapper.text()).toBe('0');
    expect(wrapper.emitted('update')).toBeUndefined();
    wrapper.unmount();
  });
});
