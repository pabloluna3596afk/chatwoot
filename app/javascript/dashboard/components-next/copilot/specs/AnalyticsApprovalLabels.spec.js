import { mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import { createStore } from 'vuex';
import CopilotApprovalMessage from '../CopilotApprovalMessage.vue';
import { analyticsFilterLabels } from '../analyticsApprovalLabels';
import en from 'dashboard/i18n/locale/en/integrations.json';
import es from 'dashboard/i18n/locale/es/integrations.json';

const measures = [
  'count',
  'count_present',
  'sum',
  'average',
  'minimum',
  'maximum',
];
const operators = [
  'eq',
  'not_eq',
  'gt',
  'gte',
  'lt',
  'lte',
  'present',
  'missing',
];
const cases = measures.flatMap(measure =>
  ['contacts', 'conversations'].map(resource => [measure, resource])
);

describe.each(['en', 'es'])('analytics approval language %s', locale => {
  const i18n = createI18n({ legacy: false, locale, messages: { en, es } });
  const { t } = i18n.global;
  it.each(cases)(
    'renders %s on %s without changing API values',
    (measure, resource) => {
      const message = {
        run_id: 42,
        approval: {
          action: 'attribute_analytics',
          summary: 'ATTRIBUTE_ANALYTICS',
          status: 'awaiting_approval',
          count: 1,
          targets: [],
          expires_at: Math.floor(Date.now() / 1000) + 300,
          values: { units: 1, resource, attribute: 'DEMO Amount' },
          query_summary: {
            measure,
            dimensions: ['DEMO Currency'],
            unit: 'USD',
            filters: ['Date field: created_at', 'DEMO Amount: Gte 0'],
            filter_details: [
              { key: 'date_field', value: 'created_at' },
              { key: 'last_days', value: 30 },
              ...operators.map(operator => ({
                label: 'DEMO Amount',
                operator,
                ...(['present', 'missing'].includes(operator)
                  ? {}
                  : { value: 0 }),
              })),
            ],
          },
        },
      };
      const original = JSON.stringify(message);
      const wrapper = mount(CopilotApprovalMessage, {
        props: { message },
        global: {
          plugins: [
            i18n,
            createStore({ getters: { 'labels/getLabels': () => [] } }),
          ],
          stubs: { RouterLink: true },
        },
      });
      const text = wrapper.text();
      expect(text).not.toContain('CAPTAIN.COPILOT.');
      expect(text).toContain(
        t(
          'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.MEASURES.' + measure.toUpperCase()
        )
      );
      expect(text).toContain(
        t(
          'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.RESOURCES.' +
            resource.toUpperCase()
        )
      );
      operators.forEach(operator =>
        expect(text).toContain(
          t(
            'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.OPERATORS.' +
              operator.toUpperCase()
          )
        )
      );
      expect(text).toContain('DEMO Currency');
      expect(text).toContain('DEMO Amount');
      expect(text).toContain('created_at');
      expect(text).toContain('USD');
      if (locale === 'es')
        if (locale === 'es') expect(text).not.toContain('Date field:');
      expect(text).not.toContain('Gte');
      expect(JSON.stringify(message)).toBe(original);
      wrapper.unmount();
    }
  );
  it('preserves old persisted card scopes and custom filter identifiers and values', () => {
    expect(analyticsFilterLabels({ filters: ['Amount: Gt 100'] }, t)).toEqual([
      'Amount: Gt 100',
    ]);
    expect(
      analyticsFilterLabels(
        {
          filter_details: [
            { key: 'attributes', value: { custom_field: 'DEMO contacts sum' } },
          ],
        },
        t
      ).join()
    ).toContain('custom_field: DEMO contacts sum');
  });
});
