import { mount, flushPromises } from '@vue/test-utils';
import CopilotInput from '../CopilotInput.vue';

const wrappers = [];

const mountCopilotInput = onSend => {
  const wrapper = mount(CopilotInput, {
    attachTo: document.body,
    props: { onSend },
    global: {
      mocks: { $t: key => key },
    },
  });
  wrappers.push(wrapper);
  return wrapper;
};

describe('CopilotInput', () => {
  afterEach(() => {
    wrappers.forEach(wrapper => wrapper.unmount());
    wrappers.length = 0;
  });

  it('clears the input and keeps focus after a successful send', async () => {
    const onSend = vi.fn().mockResolvedValue(true);
    const wrapper = mountCopilotInput(onSend);
    const textarea = wrapper.find('textarea');

    await textarea.setValue('Hello, how can you help me?');
    textarea.element.focus();
    await wrapper.find('form').trigger('submit');
    await flushPromises();

    expect(onSend).toHaveBeenCalledWith('Hello, how can you help me?');
    expect(textarea.element.value).toBe('');
    expect(document.activeElement).toBe(textarea.element);
  });

  it('preserves the input and focus when send fails', async () => {
    const onSend = vi.fn().mockResolvedValue(false);
    const wrapper = mountCopilotInput(onSend);
    const textarea = wrapper.find('textarea');

    await textarea.setValue('Hello, how can you help me?');
    textarea.element.focus();
    await wrapper.find('form').trigger('submit');
    await flushPromises();

    expect(onSend).toHaveBeenCalledWith('Hello, how can you help me?');
    expect(textarea.element.value).toBe('Hello, how can you help me?');
    expect(document.activeElement).toBe(textarea.element);
  });

  it('ignores a duplicate submit while a send is in flight', async () => {
    let resolveSend;
    const onSend = vi.fn(
      () =>
        new Promise(resolve => {
          resolveSend = resolve;
        })
    );
    const wrapper = mountCopilotInput(onSend);
    const textarea = wrapper.find('textarea');
    const form = wrapper.find('form');

    await textarea.setValue('Hello, how can you help me?');
    await form.trigger('submit');
    await form.trigger('submit');

    expect(onSend).toHaveBeenCalledTimes(1);

    resolveSend(true);
    await flushPromises();
  });

  it('preserves the next draft when an in-flight send fails', async () => {
    let resolveSend;
    const onSend = vi.fn(
      () =>
        new Promise(resolve => {
          resolveSend = resolve;
        })
    );
    const wrapper = mountCopilotInput(onSend);
    const textarea = wrapper.find('textarea');
    const button = wrapper.find('button');

    await textarea.setValue('Keep this message');
    textarea.element.focus();
    await wrapper.find('form').trigger('submit');

    expect(textarea.attributes('readonly')).toBeUndefined();
    expect(button.attributes('disabled')).toBeDefined();
    expect(textarea.element.value).toBe('');
    expect(document.activeElement).toBe(textarea.element);
    await textarea.setValue('Next draft');

    resolveSend(false);
    await flushPromises();

    expect(textarea.attributes('readonly')).toBeUndefined();
    expect(button.attributes('disabled')).toBeUndefined();
    expect(textarea.element.value).toBe('Keep this message\nNext draft');
    expect(document.activeElement).toBe(textarea.element);
  });

  it('stops once while working, blocks Enter sends and preserves the next draft', async () => {
    const onSend = vi.fn();
    let resolveStop;
    const onStop = vi.fn(
      () =>
        new Promise(resolve => {
          resolveStop = resolve;
        })
    );
    const wrapper = mountCopilotInput(onSend);
    await wrapper.setProps({ isWorking: true, onStop });
    await wrapper.find('textarea').setValue('My next question');
    await wrapper.find('textarea').trigger('keydown.enter');
    await wrapper.find('[aria-label="CAPTAIN.COPILOT.STOP"]').trigger('click');
    expect(onSend).not.toHaveBeenCalled();
    expect(onStop).toHaveBeenCalledTimes(1);
    expect(wrapper.find('button').attributes('disabled')).toBeDefined();
    resolveStop();
    await flushPromises();
    expect(wrapper.find('textarea').element.value).toBe('My next question');
  });

  it('allows vertical scrolling when the input reaches its max height', () => {
    const wrapper = mountCopilotInput(vi.fn());
    const textarea = wrapper.find('textarea');

    expect(textarea.classes()).toContain('max-h-[200px]');
    expect(textarea.classes()).toContain('overflow-y-auto');
    expect(textarea.classes()).not.toContain('overflow-hidden');
  });

  it('hides the character counter until the message nears the limit', async () => {
    const wrapper = mountCopilotInput(vi.fn());
    const textarea = wrapper.find('textarea');

    expect(wrapper.find('[aria-live="polite"]').exists()).toBe(false);

    await textarea.setValue('a'.repeat(3599));
    expect(wrapper.find('[aria-live="polite"]').exists()).toBe(false);

    await textarea.setValue('a'.repeat(3600));
    expect(wrapper.find('[aria-live="polite"]').text()).toContain(
      'CAPTAIN.COPILOT.MESSAGE_LENGTH'
    );
  });
});
