import { mount, flushPromises } from '@vue/test-utils';
import Modal from './ConversationResolveAttributesModal.vue';

vi.mock('dashboard/composables/useBusinessRulesStatusGuard', () => ({
  useBusinessRulesStatusGuard: () => ({ checkStatusChange: vi.fn() }),
}));

const Dialog = {
  template: '<div><slot /></div>',
  methods: { open() {}, close() {} },
};

describe('required datetime transport', () => {
  it.each(['conversation', 'contact'])(
    'submits a zoned timestamp for %s',
    async attributeModel => {
      const wrapper = mount(Modal, { global: { stubs: { Dialog } } });
      wrapper.vm.open([{ value: 'visit', type: 'datetime', attributeModel }]);
      await flushPromises();
      await wrapper
        .get('input[type="datetime-local"]')
        .setValue('2026-12-02T08:30');
      wrapper.findComponent(Dialog).vm.$emit('confirm');
      await flushPromises();
      const payload = wrapper.emitted('submit')[0][0];
      expect(
        payload[
          attributeModel === 'contact' ? 'contactAttributes' : 'attributes'
        ]
      ).toEqual({
        visit:
          process.env.TZ === 'America/Guayaquil'
            ? '2026-12-02T13:30:00.000Z'
            : '2026-12-02T08:30:00.000Z',
      });
      wrapper.unmount();
    }
  );

  it('displays a saved timestamp in local time before submitting', async () => {
    const wrapper = mount(Modal, { global: { stubs: { Dialog } } });
    const value =
      process.env.TZ === 'America/Guayaquil'
        ? '2026-12-02T13:30:00.000Z'
        : '2026-12-02T08:30:00.000Z';
    wrapper.vm.open([{ value: 'visit', type: 'datetime' }], { visit: value });
    await flushPromises();
    expect(wrapper.get('input').element.value).toBe('2026-12-02T08:30');
    wrapper.findComponent(Dialog).vm.$emit('confirm');
    await flushPromises();
    expect(wrapper.emitted('submit')[0][0].attributes).toEqual({
      visit: value,
    });
    wrapper.unmount();
  });
});
