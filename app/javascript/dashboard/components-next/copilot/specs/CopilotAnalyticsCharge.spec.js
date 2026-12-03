import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { createI18n } from 'vue-i18n';
import CopilotApprovalMessage from '../CopilotApprovalMessage.vue';
import es from 'dashboard/i18n/locale/es/integrations.json';

it.each([
  ['attribute_analytics', 'ATTRIBUTE_ANALYTICS', true],
  ['add_labels', 'ADD_LABELS', false],
])(
  'shows the extra Copilot charge only for %s',
  (action, summary, hasCharge) => {
    const wrapper = mount(CopilotApprovalMessage, {
      props: {
        message: {
          run_id: 42,
          approval: {
            action,
            summary,
            status: 'awaiting_approval',
            count: 1,
            targets: [],
            expires_at: Math.floor(Date.now() / 1000) + 300,
            values: {
              units: 1,
              resource: 'contacts',
              attribute: 'Importe',
              labels: ['Demo'],
            },
            query_summary: { measure: 'sum', dimensions: [], filters: [] },
          },
        },
      },
      global: {
        plugins: [
          createStore({ getters: { 'labels/getLabels': () => [] } }),
          createI18n({ legacy: false, locale: 'es', messages: { es } }),
        ],
        stubs: { RouterLink: true },
      },
    });
    expect(wrapper.text().includes('unidad adicional de Copilot')).toBe(
      hasCharge
    );
    if (hasCharge)
      expect(wrapper.text()).toContain('1 unidad adicional de Copilot');
    wrapper.unmount();
  }
);
