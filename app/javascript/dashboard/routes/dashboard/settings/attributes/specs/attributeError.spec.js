import { createI18n } from 'vue-i18n';
import { attributeErrorMessage } from '../attributeError';
import en from 'dashboard/i18n/locale/en/attributesMgmt.json';
import es from 'dashboard/i18n/locale/es/attributesMgmt.json';

describe.each(['en', 'es'])('API error language %s', locale => {
  const { t } = createI18n({
    legacy: false,
    locale,
    messages: { en, es },
  }).global;
  const fallback = 'ATTRIBUTES_MGMT.ADD.API.ERROR_MESSAGE';
  it('uses structured Rails fields and deduplicates unit errors', () => {
    const error = {
      response: {
        status: 422,
        data: {
          message: 'Analytics unit requires a numeric attribute',
          attributes: [
            'analytics_unit',
            'analytics_unit_attribute_id',
            'attribute_key',
          ],
        },
      },
    };
    expect(attributeErrorMessage(error, t, fallback)).toBe(
      t('ATTRIBUTES_MGMT.API_ERRORS.ANALYTICS_UNIT') +
        ' ' +
        t('ATTRIBUTES_MGMT.API_ERRORS.ATTRIBUTE_KEY')
    );
  });
  it.each([401, 403, 404])('translates HTTP %s', status => {
    expect(attributeErrorMessage({ response: { status } }, t, fallback)).toBe(
      t(
        'ATTRIBUTES_MGMT.API_ERRORS.' +
          (status === 404 ? 'NOT_FOUND' : 'FORBIDDEN')
      )
    );
  });
  it('translates the boundary metadata error', () => {
    expect(
      attributeErrorMessage(
        {
          response: {
            status: 422,
            data: { error: 'Invalid analytics metadata' },
          },
        },
        t,
        fallback
      )
    ).toBe(t('ATTRIBUTES_MGMT.API_ERRORS.INVALID_ANALYTICS'));
  });
  it.each([
    new Error('Network Error'),
    { response: { status: 500, data: { error: 'Internal error in English' } } },
  ])('never displays unknown raw error text', error => {
    expect(attributeErrorMessage(error, t, fallback)).toBe(t(fallback));
  });
});
