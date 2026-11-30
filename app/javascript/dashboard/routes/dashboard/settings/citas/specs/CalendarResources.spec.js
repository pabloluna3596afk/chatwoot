import { shallowMount } from '@vue/test-utils';
import CalendarResources from '../CalendarResources.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ accountScopedRoute: vi.fn() }),
}));

it('distinguishes loading from an error and allows retrying the affected connection', async () => {
  const connection = { id: 7, email: 'calendar@example.com' };
  const wrapper = shallowMount(CalendarResources, {
    props: {
      connections: [connection],
      calendarErrors: {},
      calendarLoading: { 7: true },
      calendars: [],
      assistants: [],
      withoutCalendar: [],
    },
    global: { mocks: { $t: key => key } },
  });
  expect(wrapper.get('[role="status"]').classes()).toContain('text-n-slate-11');
  expect(wrapper.find('.i-lucide-triangle-alert').exists()).toBe(false);
  expect(wrapper.findComponent(Spinner).exists()).toBe(true);
  await wrapper.setProps({ calendarErrors: { 7: true }, calendarLoading: {} });
  expect(wrapper.get('[role="alert"]').classes()).toContain('text-n-ruby-11');
  expect(wrapper.find('.i-lucide-triangle-alert').exists()).toBe(true);
  expect(wrapper.findComponent(Spinner).exists()).toBe(false);
  wrapper.getComponent(Button).vm.$emit('click');
  expect(wrapper.emitted('retryCalendar')).toEqual([[connection]]);
  wrapper.unmount();
});
