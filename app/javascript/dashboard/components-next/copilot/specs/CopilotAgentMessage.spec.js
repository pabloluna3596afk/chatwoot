import { mount } from '@vue/test-utils';
import CopilotAgentMessage from '../CopilotAgentMessage.vue';
import en from 'dashboard/i18n/locale/en/integrations.json';
import es from 'dashboard/i18n/locale/es/integrations.json';

describe('Copilot agent author', () => {
  it.each([en, es])('uses a bold blue translated label', locale => {
    const wrapper = mount(CopilotAgentMessage, {
      props: { message: { content: 'Question' } },
      global: { mocks: { $t: () => locale.CAPTAIN.COPILOT.YOU } },
    });
    const author = wrapper.get('.font-bold.text-n-blue-11');
    expect(author.text()).toBe(locale.CAPTAIN.COPILOT.YOU);
    expect(wrapper.get('.break-words').classes()).not.toContain(
      'text-n-blue-11'
    );
    wrapper.unmount();
  });
});
