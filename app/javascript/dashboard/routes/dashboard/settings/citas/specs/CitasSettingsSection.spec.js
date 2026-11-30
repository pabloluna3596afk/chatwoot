import { mount } from '@vue/test-utils';
import CitasSettingsSection from '../CitasSettingsSection.vue';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';

it('uses the shared settings shell with a status label and preserves collapsed content', async () => {
  const wrapper = mount(CitasSettingsSection, {
    attachTo: document.body,
    props: {
      title: 'Calendario',
      status: 'Conectado',
      description: 'citas@example.com',
      expanded: false,
    },
    slots: {
      default: '<input value="unsaved" />',
      actions: '<button>Administrar</button>',
    },
  });
  expect(wrapper.getComponent(SettingsToggleSection).props('hideToggle')).toBe(
    true
  );
  expect(wrapper.get('.text-heading-3').text()).toContain('Calendario');
  expect(wrapper.get('[data-testid="settings-section-status"]').text()).toBe(
    'Conectado'
  );
  expect(wrapper.find('input').isVisible()).toBe(false);
  expect(wrapper.find('svg').exists()).toBe(false);
  await wrapper.setProps({ expanded: true });
  expect(wrapper.get('input').isVisible(), wrapper.html()).toBe(true);
  expect(wrapper.get('input').element.value).toBe('unsaved');
  expect(wrapper.find('[role="switch"]').exists()).toBe(false);
  wrapper.unmount();
});
