// API messages may be in the installation language. Render actionable UI copy
// using structured Rails fields/status, never arbitrary server or network text.
const FIELD_KEYS = {
  attribute_key: 'ATTRIBUTE_KEY',
  attribute_display_name: 'ATTRIBUTE_DISPLAY_NAME',
  featured: 'FEATURED',
  formula: 'FORMULA',
  analytics_unit: 'ANALYTICS_UNIT',
  analytics_unit_attribute_id: 'ANALYTICS_UNIT',
  ai_eligible: 'AI_ELIGIBLE',
};

export const attributeErrorMessage = (error, t, fallbackKey) => {
  const status = error?.response?.status;
  if ([401, 403].includes(status))
    return t('ATTRIBUTES_MGMT.API_ERRORS.FORBIDDEN');
  if (status === 404) return t('ATTRIBUTES_MGMT.API_ERRORS.NOT_FOUND');
  const fields = error?.response?.data?.attributes || [];
  const keys = [
    ...new Set(fields.map(field => FIELD_KEYS[field]).filter(Boolean)),
  ];
  if (keys.length)
    return keys.map(key => t(`ATTRIBUTES_MGMT.API_ERRORS.${key}`)).join(' ');
  if (error?.response?.data?.error === 'Invalid analytics metadata')
    return t('ATTRIBUTES_MGMT.API_ERRORS.INVALID_ANALYTICS');
  return t(fallbackKey);
};
