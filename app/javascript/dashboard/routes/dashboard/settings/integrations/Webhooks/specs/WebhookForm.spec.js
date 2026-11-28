import { mount, config } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import WebhookForm from '../WebhookForm.vue';
import en from 'dashboard/i18n/locale/en/integrations.json';
import es from 'dashboard/i18n/locale/es/integrations.json';

const { featureEnabled } = vi.hoisted(() => ({ featureEnabled: vi.fn() }));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ isCloudFeatureEnabled: featureEnabled }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

const renderForm = (locale = 'en', value = {}) =>
  mount(WebhookForm, {
    props: { value, submitLabel: 'Save' },
    global: {
      plugins: [createI18n({ legacy: false, locale, messages: { en, es } })],
      directives: { tooltip: {} },
      stubs: { NextButton: true },
    },
  });

describe('WebhookForm', () => {
  beforeEach(() => {
    config.global.plugins = [];
    window.chatwootConfig = {};
    featureEnabled.mockReturnValue(false);
  });

  it('hides article subscriptions while the flag is off', () => {
    const wrapper = renderForm();
    expect(wrapper.find('#article_created').exists()).toBe(false);
    expect(wrapper.find('#message_created').exists()).toBe(true);
  });

  it.each(['en', 'es'])(
    'shows translated article subscriptions in %s when enabled',
    locale => {
      featureEnabled.mockReturnValue(true);
      const wrapper = renderForm(locale);
      ['created', 'updated', 'deleted'].forEach(action => {
        expect(wrapper.find(`#article_${action}`).exists()).toBe(true);
        expect(
          wrapper.find(`label[for="article_${action}"]`).text()
        ).not.toContain('INTEGRATION_SETTINGS');
      });
    }
  );

  it('submits selected article events without changing the original subscriptions', async () => {
    featureEnabled.mockReturnValue(true);
    const value = {
      url: 'https://example.com/hook',
      name: 'Articles',
      subscriptions: ['message_created'],
    };
    const wrapper = renderForm('en', value);
    await wrapper.find('#article_created').setValue(true);
    await wrapper.find('form').trigger('submit');
    expect(wrapper.emitted('submit')[0][0]).toEqual({
      ...value,
      subscriptions: ['message_created', 'article_created'],
    });
    expect(value.subscriptions).toEqual(['message_created']);
  });

  it('preserves configured article subscriptions when the flag is off', async () => {
    const value = {
      url: 'https://example.com/hook',
      name: 'Articles',
      subscriptions: ['article_created'],
    };
    const wrapper = renderForm('en', value);
    await wrapper.find('form').trigger('submit');
    expect(wrapper.emitted('submit')[0][0]).toEqual(value);
  });

  it('preserves the existing inbox event setting', () => {
    window.chatwootConfig = { inboxEventsEnabled: 'true' };
    expect(renderForm().find('#inbox_updated').exists()).toBe(true);
  });
});
