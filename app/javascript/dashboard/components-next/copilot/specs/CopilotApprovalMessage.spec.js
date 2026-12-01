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

  it('shows analytics scope and filters and submits only one explicit approval', async () => {
    const card = { id: 1, message: { approval: { status: 'approved' } } };
    CopilotRunsAPI.approve.mockResolvedValue({ data: card });
    const wrapper = shallowMount(CopilotApprovalMessage, {
      props: {
        message: {
          ...message,
          approval: {
            ...message.approval,
            action: 'attribute_analytics',
            summary: 'ATTRIBUTE_ANALYTICS',
            values: { units: 1, resource: 'contacts', attribute: 'Amount' },
            targets: [],
            query_summary: {
              measure: 'sum',
              dimensions: ['Currency'],
              filters: ['Amount: Gt 100'],
              unit: null,
            },
          },
        },
      },
      global: { stubs: { RouterLink: true } },
    });
    expect(wrapper.text()).toContain('Currency');
    expect(wrapper.text()).toContain('Amount: Gt 100');
    expect(CopilotRunsAPI.approve).not.toHaveBeenCalled();
    const button = wrapper.findAllComponents({ name: 'Button' })[0];
    expect(button.props('label')).toBe(
      'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.CONFIRM'
    );
    button.vm.$emit('click');
    button.vm.$emit('click');
    await flushPromises();
    expect(CopilotRunsAPI.approve).toHaveBeenCalledExactlyOnceWith(42);
    expect(dispatch).toHaveBeenCalledWith('copilotMessages/upsert', card);
    wrapper.unmount();
  });

  it('reports a failed analytics run without offering another approval', () => {
    const wrapper = shallowMount(CopilotApprovalMessage, {
      props: {
        message: {
          ...message,
          approval: {
            ...message.approval,
            action: 'attribute_analytics',
            status: 'approved',
            query_summary: { measure: 'sum', dimensions: [], filters: [] },
            progress: { finished: true, done: 0, total: 1, not_changed: 1 },
          },
        },
      },
      global: { stubs: { RouterLink: true } },
    });
    expect(wrapper.text()).toContain(
      'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.FAILED'
    );
    expect(wrapper.findAllComponents({ name: 'Button' })).toHaveLength(0);
    wrapper.unmount();
  });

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

  it('shows the full reply and all recipients before the explicit Send reply button', () => {
    const content =
      'Your request is ready.\nThank you. <script>literal text</script>';
    const recipients = Array.from({ length: 12 }, (_, index) => ({
      label: `Customer ${index}`,
      destination: `customer${index}@example.com`,
      url: `/accounts/1/conversations/${index}`,
    }));
    const wrapper = shallowMount(CopilotApprovalMessage, {
      props: {
        message: {
          ...message,
          approval: {
            ...message.approval,
            action: 'send_reply',
            content,
            recipients,
          },
        },
      },
      global: { stubs: { RouterLink: { template: '<a><slot /></a>' } } },
    });
    expect(wrapper.text()).toContain(content);
    expect(wrapper.findAll('li')).toHaveLength(12);
    expect(wrapper.text()).toContain('customer11@example.com');
    expect(wrapper.find('script').exists()).toBe(false);
    expect(
      wrapper.findAllComponents({ name: 'Button' })[0].props('label')
    ).toBe('CAPTAIN.COPILOT.APPROVAL.CONFIRM.SEND_REPLY');
    expect(CopilotRunsAPI.approve).not.toHaveBeenCalled();
    wrapper.unmount();
  });
});
