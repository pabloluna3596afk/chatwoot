// Creation and editing share the same field layout and ComboBox pickers.
const sources = import.meta.glob(['../AttributeForm.vue'], {
  query: '?raw',
  import: 'default',
  eager: true,
});

describe.each(Object.entries(sources))('%s', (file, source) => {
  it('has no native select', () => {
    expect(source).not.toContain('<select');
  });

  it('uses the shared ComboBox for its pickers', () => {
    expect(source).toContain('<ComboBox');
  });
});
