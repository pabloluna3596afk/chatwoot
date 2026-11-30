import { shallowMount } from '@vue/test-utils';
import AgendaSidebar from '../AgendaSidebar.vue';
import AppointmentOriginLogo from 'dashboard/components/widgets/conversation/AppointmentOriginLogo.vue';

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: { value: {} } }),
}));

it.each(['confirmed', 'cancelled'])(
  'keeps one origin icon and accessible Captain details for %s events',
  appointmentStatus => {
    const event = {
      id: 'a',
      summary: 'Consultation',
      start: '2030-01-15T10:00:00-05:00',
      end: '2030-01-15T11:00:00-05:00',
      appointment_status: appointmentStatus,
      origin: { type: 'google', by_captain: true },
    };
    const wrapper = shallowMount(AgendaSidebar, {
      props: {
        groups: [{ key: '2030-01-15', label: 'Tuesday', events: [event] }],
      },
      global: { mocks: { $t: key => key } },
    });
    expect(
      wrapper.getComponent(AppointmentOriginLogo).props('singleIcon')
    ).toBe(true);
    const label = wrapper.get('button').attributes('aria-label');
    expect(label).toContain('Consultation');
    expect(label).toContain('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.GOOGLE');
    expect(label).toContain('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN');
    expect(wrapper.classes()).toContain('xl:flex');
    wrapper.unmount();
  }
);
