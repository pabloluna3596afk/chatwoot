import { vi } from 'vitest';
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: { value: {} } }),
}));

import { mount } from '@vue/test-utils';
import EventBlock from '../EventBlock.vue';

it('keeps the appointment title and time visible and emits selection for cancelled events', async () => {
  const event = {
    id: 'a',
    summary: 'Consultation',
    start: '2030-01-15T10:00:00-05:00',
    end: '2030-01-15T10:30:00-05:00',
    timeLabel: '10:00',
    appointment_status: 'cancelled',
  };
  const wrapper = mount(EventBlock, { props: { event } });
  expect(wrapper.text()).toContain('Consultation');
  expect(wrapper.text()).toContain('10:00');
  expect(wrapper.get('.bg-n-ruby-9').exists()).toBe(true);
  expect(wrapper.get('.line-through').text()).toBe('Consultation');
  expect(wrapper.attributes('title')).toBe(
    'Consultation\n10:00 – 10:30\nSIDEBAR.CALENDAR_PAGE.STATUS.CANCELLED'
  );
  await wrapper.trigger('click');
  expect(wrapper.emitted('select')[0]).toEqual([event]);
});

it('uses the confirmation palette for confirmed events', () => {
  const wrapper = mount(EventBlock, {
    props: {
      event: {
        summary: 'Consultation',
        start: '2030-01-15T10:00:00-05:00',
        end: '2030-01-15T10:30:00-05:00',
        appointment_status: 'confirmed',
      },
    },
  });
  expect(wrapper.get('.bg-n-teal-9').exists()).toBe(true);
  expect(wrapper.find('.line-through').exists()).toBe(false);
});

it.each(['Cita · Ana Pérez', 'Appointment · Ana Pérez', 'Reunión de equipo'])(
  'prioritizes the name in a narrow lane without changing the full title %s',
  summary => {
    const event = {
      summary,
      start: '2030-01-15T11:30:00-05:00',
      end: '2030-01-15T12:00:00-05:00',
      timeLabel: '11:30',
      rowSpan: 30,
      appointment_status: 'confirmed',
    };
    const wrapper = mount(EventBlock, { props: { event, compact: true } });
    expect(wrapper.text()).toBe(
      summary === 'Reunión de equipo' ? summary : 'Ana Pérez'
    );
    expect(wrapper.get('.truncate').text()).toBe(wrapper.text());
    expect(wrapper.text()).not.toContain('11:30');
    expect(wrapper.attributes('title')).toBe(
      `${summary}\n11:30 – 12:00\nSIDEBAR.CALENDAR_PAGE.STATUS.CONFIRMED`
    );
    expect(event.summary).toBe(summary);
  }
);

it.each([15, 30, 60])(
  'fits a %i minute appointment without crowding its title',
  rowSpan => {
    const wrapper = mount(EventBlock, {
      props: {
        event: {
          summary: 'Consulta',
          start: '2030-01-15T10:00:00-05:00',
          end: '2030-01-15T11:00:00-05:00',
          timeLabel: '10:00',
          rowSpan,
        },
      },
    });
    expect(wrapper.text()).toContain('Consulta');
    expect(wrapper.text().includes('10:00')).toBe(rowSpan >= 30);
    expect(wrapper.classes().includes('flex-col')).toBe(rowSpan > 30);
    wrapper.unmount();
  }
);

it.each([15, 30, 60])(
  'preserves accessible details in a compact %i minute event',
  rowSpan => {
    const event = {
      summary: 'Appointment · A very long consultation title',
      start: '2030-01-15T10:00:00-05:00',
      end: '2030-01-15T11:00:00-05:00',
      timeLabel: '10:00',
      rowSpan,
    };
    const wrapper = mount(EventBlock, { props: { event, compact: true } });
    expect(wrapper.attributes('aria-label')).toBe(wrapper.attributes('title'));
    expect(wrapper.attributes('aria-label')).toContain(event.summary);
    expect(wrapper.text().includes('10:00')).toBe(rowSpan > 30);
    expect(wrapper.find('.truncate').exists()).toBe(rowSpan <= 30);
    expect(wrapper.find('.line-clamp-2').exists()).toBe(rowSpan > 30);
    wrapper.unmount();
  }
);
