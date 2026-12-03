const FILTER_FIELDS = new Set([
  'since',
  'before',
  'last_days',
  'date_field',
  'labels',
  'search',
  'empty',
  'not_empty',
  'at_least',
  'at_most',
  'attributes',
  'created_at',
  'last_activity_at',
  'status',
  'priority',
  'assignee_id',
  'inbox_id',
  'team_id',
  'name',
  'email',
  'phone_number',
  'country_code',
  'city',
  'company_id',
  'contact_id',
  'blocked',
  'locale',
]);
const labelKey = key => 'CAPTAIN.COPILOT.APPROVAL.ANALYTICS.' + key;
const fieldLabel = (key, t) =>
  FILTER_FIELDS.has(key) ? t(labelKey('FIELDS.' + key.toUpperCase())) : key;
const filterValue = (value, t) => {
  if (Array.isArray(value))
    return value.map(item => filterValue(item, t)).join(', ');
  if (value && typeof value === 'object')
    return Object.entries(value)
      .map(([key, item]) => fieldLabel(key, t) + ': ' + filterValue(item, t))
      .join(', ');
  return String(value);
};

export const analyticsFilterLabels = (summary, t) => {
  // Older persisted cards only have display strings. Keep their exact scope visible.
  if (!summary.filter_details) return summary.filters;
  return summary.filter_details.map(filter => {
    if (filter.key)
      return fieldLabel(filter.key, t) + ': ' + filterValue(filter.value, t);
    const operator = t(labelKey('OPERATORS.' + filter.operator.toUpperCase()));
    const value = Object.hasOwn(filter, 'value')
      ? ' ' + filterValue(filter.value, t)
      : '';
    return filter.label + ': ' + operator + value;
  });
};
