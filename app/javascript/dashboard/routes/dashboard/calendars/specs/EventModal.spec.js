import { flushPromises, shallowMount } from '@vue/test-utils';
import EventModal from '../EventModal.vue';
import CalendarAPI from 'dashboard/api/integrations/calendar';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, values) =>
      key.endsWith('_CHANGED') ? `${values.from} \u2192 ${values.to}` : key,
    locale: { value: 'es' },
  }),
}));

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: () => ({ value: { name: 'Pablo' } }),
}));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: { value: { name: 'Clínica Sol' } } }),
}));

vi.mock('dashboard/api/integrations/calendar', () => ({
  default: {
    createEvent: vi.fn(),
    updateEvent: vi.fn(),
    lockEvent: vi.fn().mockResolvedValue({}),
    unlockEvent: vi.fn(),
    getCalendars: vi.fn().mockImplementation(async () => ({
      data: { payload: [{ id: 'cal-1' }] },
    })),
    getInvitation: vi.fn().mockResolvedValue({ data: {} }),
  },
}));

beforeEach(() => {
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'cal-1' }] },
  });
});

const mountModal = (props = {}) =>
  shallowMount(EventModal, {
    props: {
      connections: [{ id: 1, email: 'a@b.c' }],

      ...props,
    },
    global: {
      mocks: { $t: key => key },
      stubs: {
        Dialog: {
          name: 'Dialog',
          props: ['showConfirmButton'],
          template:
            '<div><slot /><footer><slot name="footer" /></footer></div>',
          methods: { open() {}, close() {} },
        },
        TabBar: true,
      },
    },
  });

const followupOptions = wrapper =>
  wrapper.findAll('button[data-followup]').map(input => input.element.value);

const openWithConversation = async wrapper => {
  await wrapper.vm.open({
    defaults: { connectionId: '1', calendarId: 'cal-1', conversationId: 9 },
  });
  await flushPromises();
};

describe('EventModal customer notification', () => {
  it('offers human notification options with no automatic notice by default', async () => {
    const wrapper = mountModal();
    await openWithConversation(wrapper);
    expect(followupOptions(wrapper)).toEqual(['none', 'notice_only']);
    expect(
      wrapper.find('button[value="none"]').attributes('aria-pressed')
    ).toBe('true');
    wrapper.unmount();
  });

  it('defaults an explicitly eligible new appointment to notice only', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open({
      defaults: {
        connectionId: '1',
        calendarId: 'cal-1',
        conversationId: 9,
        sendToContact: true,
      },
    });
    await flushPromises();
    expect(
      wrapper.find('button[value="notice_only"]').attributes('aria-pressed')
    ).toBe('true');
  });

  it('does not apply the notice default to an existing appointment', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open({
      event: {
        id: 'e1',
        summary: 'Cita',
        start: '2030-01-15T10:00:00-05:00',
        end: '2030-01-15T10:30:00-05:00',
        connection_id: 1,
        calendar_id: 'cal-1',
        conversation: { id: 9 },
      },
      defaults: { sendToContact: true },
    });
    await flushPromises();
    expect(
      wrapper.find('button[value="none"]').attributes('aria-pressed')
    ).toBe('true');
  });

  it('ignores the retired follow-up policy of an existing appointment', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open({
      event: {
        id: 'e1',
        summary: 'Cita',
        start: '2030-01-15T10:00:00-05:00',
        end: '2030-01-15T10:30:00-05:00',
        connection_id: 1,
        calendar_id: 'cal-1',
        conversation: { id: 9 },
        bot_followup_policy: { enabled: true, confirmation: true },
      },
      defaults: {},
    });
    await flushPromises();

    expect(followupOptions(wrapper)).toEqual(['none', 'notice_only']);
    expect(
      wrapper.find('button[value="none"]').attributes('aria-pressed')
    ).toBe('true');
  });

  it('explains every option and that Captain handles its own appointments', async () => {
    const wrapper = mountModal();
    await openWithConversation(wrapper);

    expect(wrapper.text()).toContain(
      'SIDEBAR.CALENDAR_PAGE.MODAL.FOLLOWUP_CAPTAIN_NOTE'
    );
    expect(wrapper.text()).toContain(
      'SIDEBAR.CALENDAR_PAGE.MODAL.FOLLOWUP_NONE_HELP'
    );
    await wrapper.find('button[value="notice_only"]').trigger('click');
    expect(wrapper.text()).toContain(
      'SIDEBAR.CALENDAR_PAGE.MODAL.FOLLOWUP_NOTICE_HELP'
    );
  });
});

describe('EventModal appointment status', () => {
  it('offers status chips and sends the selected status', async () => {
    CalendarAPI.createEvent.mockResolvedValue({ data: { payload: {} } });
    const wrapper = mountModal();
    await wrapper.vm.open({
      defaults: {
        connectionId: '1',
        calendarId: 'cal-1',
        start: '2030-01-15T10:00:00-05:00',
        conversationId: 9,
        sendToContact: true,
      },
    });
    expect(
      wrapper
        .findAll('[data-status]')
        .map(chip => chip.attributes('data-status'))
    ).toEqual(['confirmed', 'pending_confirmation', 'rescheduled', 'none']);
    expect(
      wrapper.get('[data-status="rescheduled"]').attributes('disabled')
    ).toBeDefined();
    expect(wrapper.find('select').exists()).toBe(false);
    await wrapper.get('[data-status="pending_confirmation"]').trigger('click');
    expect(
      wrapper
        .get('[data-status="pending_confirmation"]')
        .attributes('aria-pressed')
    ).toBe('true');
    wrapper
      .findAllComponents({ name: 'Input' })
      .find(
        input => input.props('label') === 'SIDEBAR.CALENDAR_PAGE.MODAL.TITLE'
      )
      .vm.$emit('update:modelValue', 'Consultation');
    await flushPromises();
    wrapper.findComponent({ name: 'Dialog' }).vm.$emit('confirm');
    await flushPromises();
    expect(CalendarAPI.createEvent).toHaveBeenCalledWith(
      expect.objectContaining({
        appointment_status: 'pending_confirmation',
        send_to_contact: true,
      })
    );
    expect(CalendarAPI.createEvent.mock.calls[0][0]).not.toHaveProperty(
      'bot_followup_policy'
    );
    wrapper.unmount();
  });

  it('keeps legacy status-only cancellations read-only', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open({
      event: {
        id: 'cancelled',
        summary: 'Consultation',
        appointment_status: 'cancelled',
        connection_id: 1,
        calendar_id: 'cal-1',
        start: '2030-01-15T10:00:00-05:00',
        end: '2030-01-15T10:30:00-05:00',
      },
      defaults: {},
    });
    await flushPromises();
    expect(
      wrapper.findComponent({ name: 'Dialog' }).props('showConfirmButton')
    ).toBe(false);
    expect(CalendarAPI.lockEvent).not.toHaveBeenCalled();
    wrapper.unmount();
  });
});

it('shows localized status and full date changes in the activity tab without broken text', async () => {
  const wrapper = mountModal();
  await wrapper.vm.open({
    event: {
      id: 'history',
      summary: 'Consultation',
      appointment_status: 'confirmed',
      connection_id: 1,
      calendar_id: 'cal-1',
      start: '2030-01-15T10:00:00-05:00',
      end: '2030-01-15T10:30:00-05:00',
      activities: [
        {
          id: 1,
          action: 'updated',
          created_at: '2030-01-14T09:00:00-05:00',
          details: {
            start_at: [
              '2030-01-15T10:00:00-05:00',
              '2030-01-16T11:00:00-05:00',
            ],
            appointment_status: ['pending_confirmation', 'confirmed'],
          },
        },
      ],
    },
    defaults: {},
  });
  wrapper
    .findComponent({ name: 'TabBar' })
    .vm.$emit('tabChanged', { value: 'activity' });
  await flushPromises();
  expect(wrapper.text()).toContain('2030');
  expect(wrapper.text()).toContain('10:00');
  expect(wrapper.text()).toContain('11:00');
  expect(wrapper.text()).toContain('\u2192');
  expect(wrapper.text()).toContain(
    'SIDEBAR.CALENDAR_PAGE.STATUS.PENDING_CONFIRMATION'
  );
  expect(wrapper.text()).toContain('SIDEBAR.CALENDAR_PAGE.STATUS.CONFIRMED');
  wrapper.unmount();
});

it('keeps cancellation as a red link and requires confirmation before deleting', async () => {
  const wrapper = mountModal();
  await wrapper.vm.open({
    event: {
      id: 'e1',
      connection_id: 1,
      calendar_id: 'cal-1',
      summary: 'Cita',
      start: '2030-01-15T10:00:00-05:00',
      end: '2030-01-15T10:30:00-05:00',
    },
  });
  await flushPromises();
  const actions = wrapper.get('footer').findAllComponents({ name: 'Button' });
  expect(actions.map(action => action.props('label'))).toEqual([
    'SIDEBAR.CALENDAR_PAGE.MODAL.DELETE',
    'CITAS_SCREEN.CLOSE',
    'SIDEBAR.CALENDAR_PAGE.MODAL.SAVE',
  ]);
  expect(actions[0].props()).toMatchObject({
    intent: 'destructive',
    variant: 'link',
    color: 'ruby',
  });
  expect(actions.every(action => !action.classes().includes('w-full'))).toBe(
    true
  );
  actions[0].vm.$emit('click');
  await flushPromises();
  expect(wrapper.vm.$.setupState.confirmingDelete).toBe(true);
  expect(wrapper.get('footer').text()).not.toContain('CITAS_SCREEN.CLOSE');
  wrapper.unmount();
});
