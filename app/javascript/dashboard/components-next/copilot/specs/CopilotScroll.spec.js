import { nextTick } from 'vue';
import { shallowMount } from '@vue/test-utils';
import Copilot from '../Copilot.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import SidebarActionsHeader from 'dashboard/components-next/SidebarActionsHeader.vue';

vi.mock('../avatarSupport', () => ({ supportsCaptainAvatar: () => false }));
vi.mock('dashboard/composables', () => ({ useTrack: vi.fn() }));
vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ updateUISettings: vi.fn() }),
}));

describe('Copilot chat position', () => {
  let wrapper;
  let resize;
  const messages = [
    { id: 1, message_type: 'user', message: { content: 'Question' } },
    { id: 2, message_type: 'assistant', message: { content: 'Answer' } },
  ];

  beforeEach(() => {
    vi.stubGlobal(
      'ResizeObserver',
      class {
        constructor(callback) {
          resize = callback;
        }

        observe = vi.fn();

        disconnect = vi.fn();
      }
    );
    vi.spyOn(HTMLElement.prototype, 'scrollHeight', 'get').mockReturnValue(
      1800
    );
    vi.spyOn(HTMLElement.prototype, 'clientHeight', 'get').mockReturnValue(400);
    wrapper = shallowMount(Copilot, {
      global: {
        stubs: {
          transition: false,
          CopilotInput: {
            template: '<input />',
            methods: { focus() {} },
          },
        },
      },
      props: {
        onSendMessage: vi.fn(),
        selectedThreadId: 42,
        threads: [{ id: 42, title: 'Saved chat' }],
        messages,
      },
    });
  });

  afterEach(() => {
    wrapper.unmount();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('opens an already loaded chat at its last message', async () => {
    await nextTick();
    expect(wrapper.get('.overflow-y-auto').element.scrollTop).toBe(1800);
    expect(wrapper.findComponent(Button).exists()).toBe(false);
  });

  it.each(['toggle', 'same thread'])(
    'returns from history at the end: %s',
    async action => {
      await nextTick();
      const header = wrapper.getComponent(SidebarActionsHeader);
      await header.vm.$emit('click', 'history');
      if (action === 'toggle') await header.vm.$emit('click', 'history');
      else
        await wrapper
          .findAll('button')
          .find(b => b.text().includes('Saved chat'))
          .trigger('click');
      await nextTick();
      expect(wrapper.get('.overflow-y-auto').element.scrollTop).toBe(1800);
    }
  );

  it('waits until the selected thread has loaded', async () => {
    await wrapper.setProps({
      isLoadingSelectedThread: true,
      selectedThreadId: 43,
      messages: [],
    });
    wrapper.get('.overflow-y-auto').element.scrollTop = 0;
    await wrapper.setProps({ isLoadingSelectedThread: false, messages });
    await nextTick();
    expect(wrapper.get('.overflow-y-auto').element.scrollTop).toBe(1800);
  });

  it('shows a button after scrolling up, preserves reading, and jumps to the end', async () => {
    await nextTick();
    const chat = wrapper.get('.overflow-y-auto');
    chat.element.scrollTop = 200;
    await chat.trigger('scroll');
    expect(wrapper.getComponent(Button).props('icon')).toBe(
      'i-lucide-arrow-down'
    );
    const button = wrapper.getComponent(Button);
    expect(button.props('intent')).toBe('secondary');
    expect(button.props('label')).toBe('');
    expect(button.attributes('aria-label')).toBe(
      'CAPTAIN.COPILOT.JUMP_TO_LATEST'
    );
    expect(button.classes()).toEqual(
      expect.arrayContaining([
        '!rounded-full',
        '!size-10',
        '!bg-n-solid-1',
        'hover:enabled:!bg-n-solid-1',
        'text-n-slate-12',
        'ring-1',
        'ring-n-weak',
        'focus-visible:ring-n-brand',
      ])
    );
    expect(button.element.parentElement.className).toContain(
      'absolute -top-14 inset-x-0 mx-auto w-fit z-10 max-md:-top-12'
    );
    await wrapper.setProps({
      messages: [...messages, { ...messages[1], id: 3 }],
    });
    await nextTick();
    expect(chat.element.scrollTop).toBe(200);
    await wrapper.getComponent(Button).vm.$emit('click');
    await nextTick();
    expect(chat.element.scrollTop).toBe(1800);
    expect(wrapper.findComponent(Button).exists()).toBe(false);
  });

  it('hides the button within the follow distance and follows new messages', async () => {
    await nextTick();
    const chat = wrapper.get('.overflow-y-auto');
    chat.element.scrollTop = 1350;
    await chat.trigger('scroll');
    expect(wrapper.findComponent(Button).exists()).toBe(false);
    await wrapper.setProps({
      messages: [...messages, { ...messages[1], id: 3 }],
    });
    await nextTick();
    expect(chat.element.scrollTop).toBe(1800);
  });

  it('follows late layout changes without taking the agent away from older messages', async () => {
    await nextTick();
    const chat = wrapper.get('.overflow-y-auto');
    vi.spyOn(HTMLElement.prototype, 'scrollHeight', 'get').mockReturnValue(
      2400
    );
    resize();
    await nextTick();
    expect(chat.element.scrollTop).toBe(2400);

    chat.element.scrollTop = 200;
    await chat.trigger('scroll');
    vi.spyOn(HTMLElement.prototype, 'scrollHeight', 'get').mockReturnValue(
      3000
    );
    resize();
    await nextTick();
    expect(chat.element.scrollTop).toBe(200);
    expect(wrapper.findComponent(Button).exists()).toBe(true);
  });
});
