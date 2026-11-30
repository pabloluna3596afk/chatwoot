import { flushPromises, shallowMount } from '@vue/test-utils';
import CopilotApprovalMessage from '../CopilotApprovalMessage.vue';
import CopilotRunsAPI from 'dashboard/api/captain/copilotRuns';
import { useAlert } from 'dashboard/composables';

const dispatch = vi.hoisted(() => vi.fn());
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('dashboard/api/captain/copilotRuns', () => ({
  default: { approve: vi.fn(), reject: vi.fn() },
}));

const message = {
  run_id: 42,
  approval: {
    action: 'add_labels',
    status: 'awaiting_approval',
    count: 1,
    summary: 'ADD_LABELS',
    targets: [{ label: '#10', url: '/accounts/1/conversations/10' }],
    expires_at: Math.floor(Date.now() / 1000) + 300,
  },
};

describe('CopilotApprovalMessage', () => {
  beforeEach(() => vi.clearAllMocks());

  it('does nothing until the explicit button is pressed, then upserts the saved card', async () => {
    const card = { id: 1, message: { approval: { status: 'approved' } } };
    CopilotRunsAPI.approve.mockResolvedValue({ data: card });
    const wrapper = shallowMount(CopilotApprovalMessage, {
      props: { message },
      global: { stubs: { RouterLink: true } },
    });
    expect(CopilotRunsAPI.approve).not.toHaveBeenCalled();
    const buttons = wrapper.findAllComponents({ name: 'Button' });
    buttons[0].vm.$emit('click');
    await flushPromises();
    expect(CopilotRunsAPI.approve).toHaveBeenCalledExactlyOnceWith(42);
    expect(dispatch).toHaveBeenCalledWith('copilotMessages/upsert', card);
    wrapper.unmount();
  });

  it('restores the server card when expiry or another decision wins the race', async () => {
    const card = { id: 1, message: { approval: { status: 'expired' } } };
    CopilotRunsAPI.reject.mockRejectedValue({
      response: { data: { error: 'Expired', message: card } },
    });
    const wrapper = shallowMount(CopilotApprovalMessage, {
      props: { message },
      global: { stubs: { RouterLink: true } },
    });
    wrapper.findAllComponents({ name: 'Button' })[1].vm.$emit('click');
    await flushPromises();
    expect(dispatch).toHaveBeenCalledWith('copilotMessages/upsert', card);
    expect(useAlert).toHaveBeenCalledWith('Expired');
    wrapper.unmount();
  });

  it('removes decision buttons for a durable terminal card', () => {
    const wrapper = shallowMount(CopilotApprovalMessage, {
      global: { stubs: { RouterLink: true } },
      props: {
        message: {
          ...message,
          approval: { ...message.approval, status: 'rejected' },
        },
      },
    });
    expect(wrapper.findAllComponents({ name: 'Button' })).toHaveLength(0);
    wrapper.unmount();
  });

  it.each(['block_contacts', 'mute'])(
    'requires a named destructive button and warning for %s',
    action => {
      const wrapper = shallowMount(CopilotApprovalMessage, {
        props: {
          message: {
            ...message,
            approval: {
              ...message.approval,
              action,
              warning: action.toUpperCase(),
            },
          },
        },
        global: { stubs: { RouterLink: true } },
      });
      const button = wrapper.findAllComponents({ name: 'Button' })[0];
      expect(button.props('intent')).toBe('destructive');
      expect(button.props('label')).toBe(
        `CAPTAIN.COPILOT.APPROVAL.CONFIRM.${action.toUpperCase()}`
      );
      expect(wrapper.text()).toContain(
        `CAPTAIN.COPILOT.APPROVAL.WARNINGS.${action.toUpperCase()}`
      );
      expect(CopilotRunsAPI.approve).not.toHaveBeenCalled();
      wrapper.unmount();
    }
  );
});
