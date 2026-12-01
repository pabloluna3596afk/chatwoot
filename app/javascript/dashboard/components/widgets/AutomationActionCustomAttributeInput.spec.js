import { mount, flushPromises } from '@vue/test-utils';
import AutomationInput from './AutomationActionCustomAttributeInput.vue';

vi.mock('dashboard/composables/useVariableCatalog', () => ({
  useVariableCatalog: () => ({
    variables: [
      {
        id: 'visit',
        key: 'visit',
        type: 'datetime',
        label: 'Visit',
        available: true,
        writable: true,
        writeContexts: ['automation'],
        reference: { kind: 'custom_attribute', scope: 'contact' },
      },
    ],
  }),
}));

describe('automation datetime transport', () => {
  it('emits ISO and shows the same local time when the parent echoes the value', async () => {
    const wrapper = mount(AutomationInput, {
      props: { modelValue: { attribute_key: 'visit', value: '' } },
      global: { stubs: { VariablePicker: true, InsertVariableButton: true } },
    });
    await wrapper
      .get('input[type="datetime-local"]')
      .setValue('2026-12-02T08:30');
    const payload = wrapper.emitted('update:modelValue')[0][0];
    expect(payload).toEqual({
      attribute_key: 'visit',
      value:
        process.env.TZ === 'America/Guayaquil'
          ? '2026-12-02T13:30:00.000Z'
          : '2026-12-02T08:30:00.000Z',
    });
    await wrapper.setProps({ modelValue: payload });
    expect(wrapper.get('input[type="datetime-local"]').element.value).toBe(
      '2026-12-02T08:30'
    );
    await wrapper.vm.applyLiquidValue('{{ date.now }}');
    await flushPromises();
    expect(wrapper.emitted('update:modelValue').at(-1)[0].value).toBe(
      '{{ date.now }}'
    );
    wrapper.unmount();
  });
});
