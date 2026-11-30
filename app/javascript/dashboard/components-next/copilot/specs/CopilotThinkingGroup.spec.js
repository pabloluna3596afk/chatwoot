import { mount } from '@vue/test-utils';
import CopilotThinkingGroup from '../CopilotThinkingGroup.vue';

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));

describe('CopilotThinkingGroup', () => {
  it('deduplicates repeated steps at their last position and keeps failures visible', async () => {
    const message = (id, content, status = 'completed') => ({
      id,
      message: { run_id: 7, content, status },
    });
    const wrapper = mount(CopilotThinkingGroup, {
      props: {
        messages: [
          message(1, 'Read contacts'),
          message(2, 'Read conversations'),
          message(3, 'Read contacts'),
          message(4, 'Could not load report', 'failed'),
        ],
      },
      global: { stubs: { Icon: true } },
    });
    await wrapper.get('button').trigger('click');
    expect(wrapper.text().match(/Read contacts/g)).toHaveLength(1);
    expect(wrapper.text().indexOf('Read conversations')).toBeLessThan(
      wrapper.text().indexOf('Read contacts')
    );
    expect(wrapper.find('[icon="i-lucide-triangle-alert"]').exists()).toBe(
      true
    );
  });
  it('shows a live step only while the parent says the turn is active', async () => {
    const wrapper = mount(CopilotThinkingGroup, {
      props: {
        isActive: true,
        messages: [
          {
            id: 1,
            message: { run_id: 7, content: 'Reading', status: 'in_progress' },
          },
        ],
      },
      global: { stubs: { Icon: true, Spinner: true } },
    });
    expect(wrapper.find('spinner-stub').exists()).toBe(true);
    await wrapper.setProps({ isActive: false });
    expect(wrapper.find('spinner-stub').exists()).toBe(false);
  });
});
