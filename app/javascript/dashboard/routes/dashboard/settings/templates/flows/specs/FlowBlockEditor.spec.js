import VariablesAPI from 'dashboard/api/variables';
import catalog from 'dashboard/components-next/variable-picker/specs/catalog.json';
vi.mock('dashboard/api/variables', () => ({ default: { catalog: vi.fn() } }));
let accountId = 500;
import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import FlowBlockEditor from '../FlowBlockEditor.vue';
import FilterSelect from 'dashboard/components-next/filter/inputs/FilterSelect.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key, te: () => false }),
}));

vi.mock(
  'dashboard/routes/dashboard/settings/attributes/AddAttribute.vue',
  () => ({
    __esModule: true,
    default: {
      name: 'AddAttribute',
      props: ['onClose', 'selectedAttributeModelTab'],
      template: '<div />',
    },
  })
);

const definition = {
  screens: [
    {
      blocks: [
        {
          type: 'dropdown',
          key: 'tipo',
          label: 'Tipo',
          options: [
            { id: 'a', title: 'A' },
            { id: 'otro', title: 'Otro' },
          ],
        },
        { type: 'short_text', key: 'detalle', label: 'Detalle' },
      ],
    },
  ],
};

const mountBlock = (
  blockIndex,
  props = {},
  role = 'administrator',
  refresh = vi.fn()
) => {
  accountId += 1;
  VariablesAPI.catalog.mockResolvedValue({
    data: {
      variables: [
        ...catalog.variables.filter(item => item.reference.kind === 'system'),
        ...(props.attributes || []).map((attribute, index) => {
          const scope = attribute.attribute_model.replace('_attribute', '');
          const path = `${scope}.custom_attribute.${attribute.attribute_key}`;
          return {
            id: `${scope}.custom_attribute:${index}`,
            reference: { kind: 'custom_attribute', scope, definitionId: index },
            key: attribute.attribute_key,
            label: attribute.attribute_display_name || attribute.attribute_key,
            group: scope,
            aliases: [],
            expression: `{{ ${path} }}`,
            legacyPaths: [path],
            available: true,
            writable: true,
            readable: true,
            writeContexts: ['whatsapp_flow'],
            type: attribute.attribute_display_type,
            options: [],
          };
        }),
      ],
    },
  });
  const wrapper = mount(FlowBlockEditor, {
    props: {
      modelValue: definition.screens[0].blocks[blockIndex],
      definition,
      screenIndex: 0,
      blockIndex,
      ...props,
    },
    global: {
      plugins: [
        createStore({
          getters: {
            getCurrentRole: () => role,
            getCurrentAccountId: () => accountId,
          },
          modules: {
            attributes: { namespaced: true, actions: { get: refresh } },
          },
        }),
      ],
      mocks: { $t: key => key },
      stubs: {
        Dialog: {
          data: () => ({ isOpen: false }),
          methods: {
            open() {
              this.isOpen = true;
            },
            close() {
              this.isOpen = false;
            },
          },
          template:
            '<div v-if="isOpen"><slot /><button data-testid="option-confirm" @click="$emit(\'confirm\')" /></div>',
        },
        Teleport: true,
        AddAttribute: {
          name: 'AddAttribute',
          props: ['onClose', 'selectedAttributeModelTab'],
          template: '<div />',
        },
      },
    },
  });
  return wrapper;
};

const lastUpdate = wrapper => wrapper.emitted('update:modelValue').at(-1)[0];

describe('FlowBlockEditor', () => {
  it('explains missing and incompatible attributes, with an admin CTA in both cases', async () => {
    const wrapper = mountBlock(1);
    await flushPromises();
    const combo = wrapper.findComponent('[data-testid="flow-save-to"]');
    expect(combo.props('groups')).toHaveLength(1);
    expect(
      wrapper.find('[data-testid="variable-create-attribute"]').exists()
    ).toBe(true);
    await wrapper.setProps({
      attributes: [
        {
          attribute_model: 'contact_attribute',
          attribute_key: 'date',
          attribute_display_type: 'date',
        },
      ],
    });
    expect(combo.props('groups')).toHaveLength(1);
    expect(
      combo.props('options').some(option => option.value.endsWith('.date'))
    ).toBe(false);
    expect(
      wrapper.find('[data-testid="variable-create-attribute"]').exists()
    ).toBe(true);
  });

  it('keeps the CTA for admins with compatible attributes, opens the existing contact modal and refreshes on close', async () => {
    const refresh = vi.fn();
    const wrapper = mountBlock(
      1,
      {
        attributes: [
          {
            attribute_model: 'contact_attribute',
            attribute_key: 'identity',
            attribute_display_type: 'text',
          },
        ],
      },
      'administrator',
      refresh
    );
    expect(
      wrapper.find('[data-testid="variable-create-attribute"]').exists()
    ).toBe(true);
    await wrapper
      .get('[data-testid="variable-create-attribute"]')
      .trigger('click');
    await flushPromises();
    const modal = wrapper.findComponent({ name: 'AddAttribute' });
    expect(modal.exists()).toBe(true);
    expect(modal.props('selectedAttributeModelTab')).toBe(1);
    VariablesAPI.catalog.mockResolvedValueOnce({
      data: {
        variables: [
          ...catalog.variables,
          {
            ...catalog.variables.find(item => item.key === 'plan'),
            id: 'contact.custom_attribute:19',
            label: 'New attribute',
            legacyPaths: ['contact.custom_attribute.new_attribute'],
          },
        ],
      },
    });
    await modal.props('onClose')();
    expect(refresh).toHaveBeenCalledOnce();
    await wrapper.setProps({
      attributes: [
        {
          attribute_model: 'contact_attribute',
          attribute_key: 'new_attribute',
          attribute_display_name: 'New attribute',
          attribute_display_type: 'text',
        },
      ],
    });
    await flushPromises();
    const combo = wrapper.findComponent('[data-testid="flow-save-to"]');
    expect(
      combo
        .props('options')
        .some(
          option => option.value === 'contact.custom_attribute.new_attribute'
        )
    ).toBe(true);
    combo.vm.$emit(
      'update:modelValue',
      'contact.custom_attribute.new_attribute'
    );
    expect(lastUpdate(wrapper).save_to.target).toBe(
      'contact.custom_attribute.new_attribute'
    );
  });

  it('keeps the empty-state text but hides the CTA for agents', async () => {
    const wrapper = mountBlock(1, {}, 'agent');
    await flushPromises();
    expect(
      wrapper.findComponent('[data-testid="flow-save-to"]').props('groups')
    ).toHaveLength(1);
    expect(
      wrapper.find('[data-testid="variable-create-attribute"]').exists()
    ).toBe(false);
  });

  it('groups writable targets, saves the Liquid path and removes the optional mapping', async () => {
    const wrapper = mountBlock(1, {
      attributes: [
        {
          attribute_key: 'cedula',
          attribute_model: 'company_attribute',
          attribute_display_type: 'text',
        },
        {
          attribute_key: 'cedula',
          attribute_display_name: 'Cedula',
          attribute_model: 'contact_attribute',
          attribute_display_type: 'text',
        },
        {
          attribute_key: 'secret',
          attribute_model: 'conversation_attribute',
          attribute_display_type: 'text',
        },
      ],
    });
    await flushPromises();
    const select = wrapper.findComponent('[data-testid="flow-save-to"]');
    expect(select.props('groups')).toHaveLength(2);
    expect(select.props('options').map(option => option.value)).toContain(
      'contact.custom_attribute.cedula'
    );
    expect(select.html()).not.toContain('conversation.custom_attribute');
    expect(select.html()).not.toContain('contact.first_name');
    select.vm.$emit('update:modelValue', 'contact.email');
    expect(lastUpdate(wrapper).save_to).toEqual({ target: 'contact.email' });
    select.vm.$emit('update:modelValue', '');
    expect(lastUpdate(wrapper)).not.toHaveProperty('save_to');
  });

  it('restricts optin to checkbox attributes and does not offer destinations for files', async () => {
    const attributes = [
      {
        attribute_key: 'accept',
        attribute_model: 'contact_attribute',
        attribute_display_type: 'checkbox',
      },
    ];
    const optin = mountBlock(1, {
      modelValue: { type: 'optin', key: 'accept', label: 'Accept' },
      attributes,
    });
    await flushPromises();
    expect(
      optin
        .findComponent('[data-testid="flow-save-to"]')
        .props('options')
        .map(option => option.value)
    ).toEqual(['', 'contact.custom_attribute.accept']);
    expect(
      mountBlock(1, {
        modelValue: { type: 'photo', key: 'photo', label: 'Photo' },
      })
        .find('[data-testid="flow-save-to"]')
        .exists()
    ).toBe(false);
  });
  it('keeps existing answer keys stable when labels change', async () => {
    const wrapper = mountBlock(1, {
      modelValue: { type: 'short_text', key: 'short_text', label: '' },
    });

    await wrapper
      .get('[data-testid="flow-block-label"] input')
      .setValue('Número de cédula');
    expect(lastUpdate(wrapper)).toMatchObject({
      label: 'Número de cédula',
      key: 'short_text',
    });

    const custom = mountBlock(1, {
      modelValue: { type: 'short_text', key: 'mi_dato', label: 'Detalle' },
    });
    await custom
      .get('[data-testid="flow-block-label"] input')
      .setValue('Detalle nuevo');
    expect(lastUpdate(custom)).toEqual({
      type: 'short_text',
      key: 'mi_dato',
      label: 'Detalle nuevo',
    });
  });

  it('keeps an option id when its title changes and adds options', async () => {
    const wrapper = mountBlock(0);

    await wrapper
      .findAll('[data-testid="flow-options"] input')[0]
      .setValue('Sí, claro');
    expect(lastUpdate(wrapper).options[0]).toEqual({
      id: 'a',
      title: 'Sí, claro',
    });

    await wrapper.get('[data-testid="flow-option-add"]').trigger('click');
    expect(lastUpdate(wrapper).options).toHaveLength(2);
    await wrapper
      .get('[data-testid="flow-new-option-title"] input')
      .setValue('Another choice');
    await wrapper.get('[data-testid="option-confirm"]').trigger('click');
    expect(lastUpdate(wrapper).options).toHaveLength(3);
    expect(lastUpdate(wrapper).options[2].title).toBe('Another choice');
  });

  it('commits a key rename once after typing finishes, even through a duplicate intermediate value', async () => {
    const wrapper = mountBlock(1);
    const input = wrapper.get('[data-testid="flow-block-key"] input');
    await input.setValue('tipo');
    await input.setValue('tipo_nuevo');
    expect(wrapper.emitted('update:modelValue')).toBeUndefined();

    await input.trigger('blur');
    expect(wrapper.emitted('update:modelValue')).toHaveLength(1);
    expect(lastUpdate(wrapper)).toMatchObject({ key: 'tipo_nuevo' });
  });

  it('commits a valid key on Enter and synchronizes later model changes', async () => {
    const wrapper = mountBlock(1);
    const input = wrapper.get('[data-testid="flow-block-key"] input');
    await input.setValue('detalle_nuevo');
    await input.trigger('keyup', { key: 'Enter' });
    expect(lastUpdate(wrapper).key).toBe('detalle_nuevo');

    await wrapper.setProps({
      modelValue: { ...definition.screens[0].blocks[1], key: 'actualizado' },
    });
    expect(input.element.value).toBe('actualizado');
  });

  it.each([
    ['', 'key_invalid'],
    ['1detalle', 'key_invalid'],
    ['Detalle', 'key_invalid'],
    ['a'.repeat(41), 'key_invalid'],
    ['tipo', 'key_duplicate'],
  ])(
    'reverts an invalid key %j visibly without changing the saved definition',
    async (value, error) => {
      const wrapper = mountBlock(1);
      const field = wrapper.get('[data-testid="flow-block-key"]');
      const input = field.get('input');
      await input.setValue(value);
      await input.trigger('blur');

      expect(wrapper.emitted('update:modelValue')).toBeUndefined();
      expect(input.element.value).toBe('detalle');
      expect(field.text()).toContain(`WHATSAPP_FLOWS.ERRORS.${error}`);
      expect(input.attributes('aria-invalid')).toBe('true');
    }
  );

  describe('"Mostrar este campo" (the condition)', () => {
    const comboOf = (wrapper, testid) =>
      wrapper.findComponent(`[data-testid="${testid}"]`);

    it('offers "Siempre" and one "Solo si ..." per earlier pick-one question', () => {
      const wrapper = mountBlock(1);

      const options = comboOf(wrapper, 'flow-show').props('options');
      expect(options.map(option => option.value)).toEqual(['', 'tipo']);
      expect(options[0].label).toBe('WHATSAPP_FLOWS.EDITOR.SHOW_ALWAYS');
      expect(options[1].label).toBe('WHATSAPP_FLOWS.EDITOR.SHOW_IF');
      expect(wrapper.find('[data-testid="flow-condition-hint"]').exists()).toBe(
        false
      );
    });

    it('with no earlier pick-one question only offers "Siempre" and says what to add', () => {
      const wrapper = mountBlock(0);

      const options = comboOf(wrapper, 'flow-show').props('options');
      expect(options.map(option => option.value)).toEqual(['']);
      expect(wrapper.get('[data-testid="flow-condition-hint"]').text()).toBe(
        'WHATSAPP_FLOWS.EDITOR.SHOW_NEEDS_QUESTION'
      );
      expect(wrapper.find('[data-testid="flow-show-value"]').exists()).toBe(
        false
      );
    });

    it('does not offer a short text as the question of a condition', () => {
      const wrapper = mountBlock(1, {
        definition: {
          screens: [
            {
              blocks: [
                { type: 'short_text', key: 'nombre', label: 'Nombre' },
                { type: 'short_text', key: 'detalle', label: 'Detalle' },
              ],
            },
          ],
        },
      });

      expect(
        comboOf(wrapper, 'flow-show')
          .props('options')
          .map(option => option.value)
      ).toEqual(['']);
    });

    it('picking a question starts the condition with its first option and makes the field optional', async () => {
      const wrapper = mountBlock(1, {
        modelValue: { ...definition.screens[0].blocks[1], required: true },
      });

      comboOf(wrapper, 'flow-show').vm.$emit('update:modelValue', 'tipo');

      expect(lastUpdate(wrapper)).toMatchObject({
        required: false,
        visible_when: { key: 'tipo', op: 'equals', value: 'a' },
      });
    });

    it('shows the value select once a question is picked and writes the value', async () => {
      const wrapper = mountBlock(1, {
        modelValue: {
          ...definition.screens[0].blocks[1],
          visible_when: { key: 'tipo', op: 'equals', value: 'a' },
        },
      });

      const operator = wrapper.findComponent(FilterSelect);
      expect(operator.props('options').map(option => option.value)).toEqual([
        'equals',
        'not_equals',
      ]);
      operator.vm.$emit('update:modelValue', 'not_equals');
      expect(lastUpdate(wrapper).visible_when).toEqual({
        key: 'tipo',
        op: 'not_equals',
        value: 'a',
      });
      expect(
        comboOf(wrapper, 'flow-show-value')
          .props('options')
          .map(option => option.value)
      ).toEqual(['a', 'otro']);
      comboOf(wrapper, 'flow-show-value').vm.$emit('update:modelValue', 'otro');
      expect(lastUpdate(wrapper).visible_when).toEqual({
        key: 'tipo',
        op: 'equals',
        value: 'otro',
      });
    });

    it('picking "Siempre" takes the condition away', async () => {
      const wrapper = mountBlock(1, {
        modelValue: {
          ...definition.screens[0].blocks[1],
          visible_when: { key: 'tipo', op: 'equals', value: 'a' },
        },
      });

      comboOf(wrapper, 'flow-show').vm.$emit('update:modelValue', '');

      expect(lastUpdate(wrapper)).not.toHaveProperty('visible_when');
    });
  });

  it('lets the helper of the answer name wrap instead of truncating it', () => {
    const wrapper = mountBlock(1);

    expect(
      wrapper.get('[data-testid="flow-key-help"]').classes()
    ).not.toContain('truncate');
  });

  it('is only the settings: no card header with the type name or move and remove buttons', () => {
    const wrapper = mountBlock(1);

    expect(wrapper.find('[data-testid="flow-block-remove"]').exists()).toBe(
      false
    );
    expect(wrapper.text()).not.toContain('WHATSAPP_FLOWS.BLOCKS.');
  });

  it('groups basic fields, options and advanced settings without hiding errors or configured state', async () => {
    const wrapper = mountBlock(0, {
      errors: [
        {
          code: 'option_title_required',
          path: 'screens.0.blocks.0.options.0.title',
          details: {},
        },
      ],
    });
    expect(
      wrapper.get('[data-testid="flow-basic-settings"]').attributes('open')
    ).toBeDefined();
    expect(
      wrapper.get('[data-testid="flow-option-settings"]').attributes('open')
    ).toBeDefined();
    expect(
      wrapper.get('[data-testid="flow-advanced-settings"]').attributes('open')
    ).toBeUndefined();
    const errors = wrapper.get('[data-testid="flow-block-errors"]');
    expect(errors.element.closest('details')).toBeNull();
    expect(errors.text()).toContain('option_title_required');
    await wrapper.setProps({
      modelValue: {
        ...definition.screens[0].blocks[0],
        visible_when: { key: 'earlier', op: 'equals', value: 'yes' },
        save_to: { target: 'contact.email' },
      },
    });
    const condition = wrapper.get('[data-testid="flow-condition-settings"]');
    const destination = wrapper.get(
      '[data-testid="flow-destination-settings"]'
    );
    expect(condition.attributes('open')).toBeDefined();
    expect(destination.attributes('open')).toBeDefined();
    condition.element.open = false;
    destination.element.open = false;
    expect(condition.get('summary').text()).toContain(
      'WHATSAPP_FLOWS.EDITOR.HAS_CONDITION'
    );
    expect(destination.get('summary').text()).toContain(
      'WHATSAPP_FLOWS.EDITOR.HAS_DESTINATION'
    );
    await wrapper.setProps({
      errors: [
        { code: 'key_duplicate', path: 'screens.0.blocks.0.key', details: {} },
      ],
    });
    expect(
      wrapper.get('[data-testid="flow-advanced-settings"]').attributes('open')
    ).toBeDefined();
    expect(errors.text()).toContain('key_duplicate');
    wrapper.unmount();
  });

  it('edits a text block with its text only and shows the errors of the block', () => {
    const wrapper = mountBlock(0, {
      modelValue: { type: 'heading', text: 'Hola' },
      errors: [
        {
          code: 'text_too_long',
          path: 'screens.0.blocks.0.text',
          details: { limit: 80 },
        },
      ],
    });

    expect(wrapper.find('[data-testid="flow-block-label"]').exists()).toBe(
      false
    );
    expect(wrapper.find('textarea').element.value).toBe('Hola');
    expect(wrapper.text()).toContain('text_too_long');
  });
});
