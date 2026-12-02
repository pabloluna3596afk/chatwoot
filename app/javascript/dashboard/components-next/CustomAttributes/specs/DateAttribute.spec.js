import { mount, flushPromises } from '@vue/test-utils';
import { format, parseISO } from 'date-fns';
import DateAttribute from '../DateAttribute.vue';
import CustomAttribute from 'dashboard/components/CustomAttribute.vue';

describe('date attribute transport', () => {
  it('keeps a civil date when displaying, editing and serializing it', async () => {
    const wrapper = mount(DateAttribute, {
      props: {
        attribute: { attributeDisplayType: 'date', value: '2026-12-01' },
      },
    });
    expect(wrapper.text()).toContain(
      parseISO('2026-12-01').toLocaleDateString()
    );
    await wrapper.get('span').trigger('click');
    expect(wrapper.get('input').element.value).toBe('2026-12-01');
    await wrapper.get('input').setValue('2026-12-02');
    await wrapper.get('input').trigger('keyup.enter');
    await flushPromises();
    expect(JSON.stringify(wrapper.emitted('update')[0][0])).toBe(
      '"2026-12-02"'
    );
    wrapper.unmount();
  });

  it('uses the local civil day as the default near UTC midnight', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-02T02:30:00Z'));
    const wrapper = mount(DateAttribute, {
      props: { attribute: { attributeDisplayType: 'date', value: '' } },
    });
    await wrapper.get('span').trigger('click');
    expect(wrapper.get('input').element.value).toBe(
      format(new Date(), 'yyyy-MM-dd')
    );
    wrapper.unmount();
    vi.useRealTimers();
  });

  it('retains a timestamp for datetime edits', async () => {
    const wrapper = mount(DateAttribute, {
      props: {
        attribute: {
          attributeDisplayType: 'datetime',
          value: '2026-12-01T13:30:00Z',
        },
      },
    });
    await wrapper.get('span').trigger('click');
    await wrapper.get('input').setValue('2026-12-02T08:30');
    await wrapper.get('input').trigger('keyup.enter');
    await flushPromises();
    expect(wrapper.emitted('update')[0][0]).toBe(
      new Date('2026-12-02T08:30').toISOString()
    );
    wrapper.unmount();
  });

  it.each(['date', 'datetime'])(
    'serializes %s correctly from the conversation editor',
    async attributeType => {
      const wrapper = mount(CustomAttribute, {
        props: {
          label: 'Date',
          attributeKey: 'date',
          attributeType,
          value: '2026-12-01',
          showActions: true,
        },
      });
      await wrapper.vm.onEdit();
      const value =
        attributeType === 'date' ? '2026-12-02' : '2026-12-02T08:30';
      await wrapper.get('input').setValue(value);
      await wrapper.get('input').trigger('keydown.enter');
      await flushPromises();
      expect(wrapper.emitted('update')[0]).toEqual([
        'date',
        attributeType === 'date' ? value : new Date(value).toISOString(),
      ]);
      wrapper.unmount();
    }
  );
});

it('keeps an explicit offset instant on save and prevents edits when read-only', async () => {
  const value = '2026-12-01T23:30:00-05:00';
  const wrapper = mount(DateAttribute, {
    props: {
      attribute: { attributeDisplayType: 'datetime', value },
      readOnly: true,
    },
  });
  expect(wrapper.text()).toBe(new Date(value).toLocaleString());
  await wrapper.get('span').trigger('click');
  expect(wrapper.find('input').exists()).toBe(false);
  await wrapper.setProps({ readOnly: false });
  await wrapper.get('span').trigger('click');
  await wrapper.get('input').trigger('keyup.enter');
  await flushPromises();
  expect(new Date(wrapper.emitted('update')[0][0]).getTime()).toBe(
    new Date(value).getTime()
  );
  wrapper.unmount();
});
