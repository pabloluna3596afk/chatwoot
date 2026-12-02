import { flushPromises, shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import CalendarView from '../CalendarView.vue';
import DropdownMenu from 'dashboard/components-next/dropdown-menu/DropdownMenu.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import Button from 'dashboard/components-next/button/Button.vue';
import CalendarLegend from '../CalendarLegend.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import WeekGrid from '../WeekGrid.vue';
import AppointmentOriginLogo from 'dashboard/components/widgets/conversation/AppointmentOriginLogo.vue';
import EventModal from '../EventModal.vue';

const { routerPush } = vi.hoisted(() => ({ routerPush: vi.fn() }));

it('opens the generic new appointment on the account day instead of the first day of the displayed week', async () => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date('2030-01-16T02:00:00Z'));
  const open = vi.fn();
  CalendarAPI.getConnections.mockResolvedValue({
    data: { payload: [{ id: 7, provider: 'google' }] },
  });
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'cal-1' }] },
  });
  const wrapper = shallowMount(CalendarView, {
    global: {
      mocks: { $t: key => key },
      stubs: { EventModal: { template: '<div />', methods: { open } } },
    },
  });
  try {
    await flushPromises();
    const button = wrapper
      .findAllComponents(Button)
      .find(item => item.props('label') === 'SIDEBAR.CALENDAR_PAGE.NEW_EVENT');
    expect(wrapper.findComponent(EventModal).exists()).toBe(true);
    button.vm.$emit('click');
    expect(open).toHaveBeenCalledWith(
      expect.objectContaining({
        defaults: expect.objectContaining({ dateKey: '2030-01-15' }),
      })
    );
  } finally {
    wrapper.unmount();
    vi.useRealTimers();
  }
});

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({
    accountScopedRoute: path => path,
    currentAccount: ref({}),
  }),
}));
vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin: true }),
}));
vi.mock('vue-router', () => ({ useRouter: () => ({ push: routerPush }) }));
vi.mock('dashboard/helper/useCalendarCancelledVisibility', () => ({
  useCalendarCancelledVisibility: () => ({ showCancelled: ref(false) }),
}));
vi.mock('dashboard/api/integrations/calendar', () => ({
  default: {
    getConnections: vi.fn().mockResolvedValue({
      data: {
        payload: [
          { id: 7, name: 'Consultas', provider: 'google' },
          { id: 8, name: 'Ventas', provider: 'microsoft' },
        ],
      },
    }),
    getCalendars: vi.fn().mockResolvedValue({ data: { payload: [] } }),
    getEvents: vi.fn().mockResolvedValue({ data: { payload: [] } }),
  },
}));

it.each([
  [[{ id: 7, provider: 'google' }], 'settings_citas'],
  [[{ id: 8, provider: 'microsoft' }], 'settings_integrations_calendars'],
  [[], 'settings_integrations_calendars'],
])(
  'routes calendar settings according to active Google connections: %j',
  async (payload, target) => {
    CalendarAPI.getConnections.mockResolvedValue({ data: { payload } });
    CalendarAPI.getCalendars.mockResolvedValue({ data: { payload: [] } });
    const wrapper = shallowMount(CalendarView, {
      global: { mocks: { $t: key => key } },
    });
    await flushPromises();
    const button = payload.length
      ? wrapper.getComponent('[data-testid="calendar-settings"]')
      : wrapper
          .findAllComponents(Button)
          .find(
            item => item.props('label') === 'SIDEBAR.CALENDAR_PAGE.CONNECT_CTA'
          );
    button.vm.$emit('click');
    expect(routerPush).toHaveBeenCalledWith(target);
    wrapper.unmount();
  }
);

it('groups calendars by account and selects the correct account for shared IDs', async () => {
  CalendarAPI.getConnections.mockResolvedValue({
    data: {
      payload: [
        { id: 7, email: 'first@example.com', provider: 'google' },
        { id: 8, email: 'second@example.com', provider: 'microsoft' },
      ],
    },
  });
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'shared', summary: 'Consultas' }] },
  });
  const wrapper = shallowMount(CalendarView, {
    global: { mocks: { $t: key => key } },
  });
  await flushPromises();
  const picker = wrapper.getComponent(ComboBox);
  expect(picker.props('groups').map(group => group.key)).toEqual(['7', '8']);
  expect(picker.props('options').map(option => option.value)).toEqual([
    '7:shared',
    '8:shared',
  ]);
  expect(picker.props('options')[0].label).toContain('first@example.com');
  picker.vm.$emit('update:modelValue', '8:shared');
  await flushPromises();
  expect(CalendarAPI.getEvents.mock.lastCall[0]).toMatchObject({
    connectionId: '8',
    calendarId: 'shared',
  });
  wrapper.unmount();
});

it('opens a floating options menu, filters cancelled appointments and closes with Escape', async () => {
  CalendarAPI.getConnections.mockResolvedValue({
    data: { payload: [{ id: 7, provider: 'google' }] },
  });
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'cal-1' }] },
  });
  const events = [
    {
      id: 'live',
      summary: 'Consultation',
      start: '2030-01-15T10:00:00-05:00',
      end: '2030-01-15T10:30:00-05:00',
    },
    {
      id: 'cancelled',
      summary: 'Cancelled',
      start: '2030-01-15T11:00:00-05:00',
      end: '2030-01-15T11:30:00-05:00',
      appointment_status: 'cancelled',
    },
  ];
  CalendarAPI.getEvents.mockResolvedValue({ data: { payload: events } });
  const wrapper = shallowMount(CalendarView, {
    attachTo: document.body,
    global: {
      mocks: { $t: key => key },
      stubs: {
        MenuPopover: false,
        DropdownMenu: false,
        teleport: false,
        Button: false,
      },
    },
  });
  try {
    await flushPromises();
    const toggle = wrapper.get(
      'button[aria-label="SIDEBAR.CALENDAR_PAGE.MORE_OPTIONS"]'
    );
    expect(wrapper.getComponent(WeekGrid).props('events')).toEqual([events[0]]);
    await toggle.trigger('click');
    const menu = wrapper.getComponent(DropdownMenu);
    expect(menu.element.parentElement).toBe(document.body);
    expect(menu.getComponent(CalendarLegend).exists()).toBe(true);
    menu.getComponent(Switch).vm.$emit('update:modelValue', true);
    await flushPromises();
    expect(wrapper.getComponent(WeekGrid).props('events')).toEqual(events);
    await menu.trigger('keydown', { key: 'Escape' });
    await flushPromises();
    expect(wrapper.findComponent(DropdownMenu).exists()).toBe(false);
    expect(toggle.attributes('aria-expanded')).toBe('false');
    expect(document.activeElement).toBe(toggle.element);
  } finally {
    wrapper.unmount();
  }
});

it('disables Today in the current week and enables it after navigating', async () => {
  CalendarAPI.getConnections.mockResolvedValue({
    data: { payload: [{ id: 7, provider: 'google' }] },
  });
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'cal-1' }] },
  });
  CalendarAPI.getEvents.mockResolvedValue({ data: { payload: [] } });
  const wrapper = shallowMount(CalendarView, {
    global: { mocks: { $t: key => key } },
  });
  await flushPromises();
  const today = wrapper.getComponent('[data-testid="calendar-today"]');
  expect(today.attributes('disabled')).toBe('true');
  wrapper
    .findAllComponents(Button)
    .find(button => button.props('icon') === 'i-lucide-chevron-left')
    .vm.$emit('click');
  await flushPromises();
  expect(today.attributes('disabled')).toBe('false');
  today.vm.$emit('click');
  await flushPromises();
  expect(today.attributes('disabled')).toBe('true');
  wrapper.unmount();
});

it('keeps the active calendar usable when another account cannot load', async () => {
  CalendarAPI.getConnections.mockResolvedValue({
    data: {
      payload: [
        { id: 7, provider: 'google' },
        { id: 8, provider: 'google' },
      ],
    },
  });
  CalendarAPI.getCalendars.mockImplementation(async id => {
    if (id === '8') throw new Error('expired connection');
    return { data: { payload: [{ id: 'cal-1' }] } };
  });
  CalendarAPI.getEvents.mockResolvedValue({ data: { payload: [] } });
  const wrapper = shallowMount(CalendarView, {
    global: { mocks: { $t: key => key } },
  });
  await flushPromises();
  expect(wrapper.getComponent(WeekGrid).exists()).toBe(true);
  expect(CalendarAPI.getEvents.mock.lastCall[0].calendarId).toBe('cal-1');
  expect(wrapper.vm.$.setupState.calendarGroups[1].emptyState).toBeTruthy();
  wrapper.unmount();
});

it('uses a single origin icon with accessible Captain details in the mobile list', async () => {
  CalendarAPI.getConnections.mockResolvedValue({
    data: { payload: [{ id: 7, provider: 'google' }] },
  });
  CalendarAPI.getCalendars.mockResolvedValue({
    data: { payload: [{ id: 'cal-1' }] },
  });
  const start = new Date().toISOString();
  const end = new Date(Date.now() + 30 * 60 * 1000).toISOString();
  CalendarAPI.getEvents.mockResolvedValue({
    data: {
      payload: [
        {
          id: 'mobile-event',
          summary: 'Mobile consultation',
          start,
          end,
          origin: { type: 'google', by_captain: true },
        },
      ],
    },
  });
  const wrapper = shallowMount(CalendarView, {
    global: { mocks: { $t: key => key } },
  });
  await flushPromises();
  expect(wrapper.getComponent(AppointmentOriginLogo).props('singleIcon')).toBe(
    true
  );
  const row = wrapper
    .findAll('button')
    .find(button =>
      button.attributes('title')?.includes('Mobile consultation')
    );
  expect(row.attributes('aria-label')).toContain(
    'CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN'
  );
  wrapper.unmount();
});
