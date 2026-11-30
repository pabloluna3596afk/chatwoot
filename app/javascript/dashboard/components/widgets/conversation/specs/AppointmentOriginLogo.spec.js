import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import AppointmentOriginLogo from '../AppointmentOriginLogo.vue';

const mountLogo = (origin, singleIcon = false) =>
  mount(AppointmentOriginLogo, {
    props: { origin, singleIcon },
    global: {
      plugins: [
        createStore({
          getters: {
            'globalConfig/get': () => ({ logoThumbnail: '/custom-logo.svg' }),
          },
        }),
      ],
      mocks: { $t: key => key },
      directives: { tooltip: () => {} },
      stubs: { ChannelIcon: true, Icon: true },
    },
  });

describe('AppointmentOriginLogo', () => {
  it('shows the channel logo for an appointment booked from a conversation', () => {
    const wrapper = mountLogo({
      type: 'conversation',
      channel_type: 'Channel::Whatsapp',
      inbox_name: 'Ventas',
    });
    expect(
      wrapper.find('[data-testid="appointment-origin-conversation"]').exists()
    ).toBe(true);
    expect(wrapper.findComponent({ name: 'ChannelIcon' }).exists()).toBe(true);
  });

  it('shows the CRM mark when there is no conversation', () => {
    const wrapper = mountLogo({ type: 'crm' });
    expect(
      wrapper.find('[data-testid="appointment-origin-crm"]').exists()
    ).toBe(true);
    expect(wrapper.findComponent({ name: 'ChannelIcon' }).exists()).toBe(false);
    expect(
      wrapper
        .get('[data-testid="appointment-origin-crm"] img')
        .attributes('src')
    ).toContain('/custom-logo.svg');
  });

  it('shows the Google logo for what only exists in the calendar', () => {
    const wrapper = mountLogo({ type: 'google' });
    expect(
      wrapper.find('[data-testid="appointment-origin-google"] img').exists()
    ).toBe(true);
  });

  it('adds the Captain mark when Captain booked the appointment', () => {
    const wrapper = mountLogo({ type: 'crm', by_captain: true });
    expect(
      wrapper.find('[data-testid="appointment-origin-captain"]').exists()
    ).toBe(true);
    expect(
      mountLogo({ type: 'crm' })
        .find('[data-testid="appointment-origin-captain"]')
        .exists()
    ).toBe(false);
  });

  it('renders nothing without an origin', () => {
    expect(mountLogo(null).html()).toBe('<!--v-if-->');
  });
});

it.each(['conversation', 'crm', 'google'])(
  'keeps only the %s origin icon and explains Captain',
  async type => {
    const wrapper = mountLogo({ type, by_captain: true }, true);
    expect(
      wrapper.find('[data-testid="appointment-origin-captain"]').exists()
    ).toBe(false);
    expect(
      wrapper
        .get(`[data-testid="appointment-origin-${type}"]`)
        .attributes('aria-label')
    ).toContain('CONVERSATION_SIDEBAR.CALENDAR.ORIGIN.CAPTAIN');
    await wrapper.setProps({ origin: { type, by_captain: false } });
    expect(
      wrapper
        .get(`[data-testid="appointment-origin-${type}"]`)
        .attributes('aria-label')
    ).not.toContain('CAPTAIN');
    wrapper.unmount();
  }
);
