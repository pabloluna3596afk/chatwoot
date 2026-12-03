import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import axios from 'axios';
import attributes from 'dashboard/store/modules/attributes';
import AttributeForm from '../AttributeForm.vue';
import AddAttribute from '../AddAttribute.vue';
import EditAttribute from '../EditAttribute.vue';
import AttributeAnalyticsInput from '../AttributeAnalyticsInput.vue';
import AttributeUnitInput from '../AttributeUnitInput.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Input from 'dashboard/components-next/input/Input.vue';

vi.mock('axios');
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
global.axios = axios;

// jsdom has no native dialog lifecycle; browser verification covers the real panel.
const panelStub = {
  template: '<div><slot /><slot name="footer" /></div>',
  methods: {
    open() {},
    close() {
      this.$emit('afterLeave');
    },
  },
};
const definitions = [
  {
    id: 11,
    attribute_model: 'contact_attribute',
    attribute_display_type: 'text',
    attribute_display_name: 'Currency',
    ai_eligible: true,
  },
  {
    id: 12,
    attribute_model: 'contact_attribute',
    attribute_display_type: 'text',
    attribute_display_name: 'Private',
    ai_eligible: false,
  },
  {
    id: 13,
    attribute_model: 'conversation_attribute',
    attribute_display_type: 'text',
    attribute_display_name: 'Other model',
    ai_eligible: true,
  },
  {
    id: 14,
    attribute_model: 'contact_attribute',
    attribute_display_type: 'multi_list',
    attribute_display_name: 'Many',
    ai_eligible: true,
  },
];
const selectedAttribute = {
  id: 21,
  attribute_model: 'contact_attribute',
  attribute_display_type: 'currency',
  attribute_key: 'amount',
  attribute_display_name: 'Amount',
  attribute_description: 'Order amount',
  attribute_values: [],
  ai_eligible: true,
  analytics_unit: 'USD',
  analytics_unit_attribute_id: null,
};
const makeStore = () =>
  createStore({
    modules: {
      attributes: {
        ...attributes,
        state: () => ({ records: [...definitions], uiFlags: {} }),
      },
    },
  });

describe('attribute analytics settings', () => {
  it('creates an opted-in currency through the form, store and API', async () => {
    axios.post.mockResolvedValue({ data: selectedAttribute });
    const wrapper = mount(AddAttribute, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    await wrapper.getComponent(Input).setValue('Amount');
    await wrapper.get('textarea').setValue('Order amount');
    wrapper
      .getComponent('[data-testid="attribute-type"]')
      .vm.$emit('update:modelValue', 2);
    await flushPromises();
    expect(wrapper.get('[role=switch]').attributes('aria-checked')).toBe(
      'false'
    );
    await wrapper
      .getComponent(AttributeAnalyticsInput)
      .get('[role=switch]')
      .trigger('click');
    wrapper
      .getComponent(AttributeUnitInput)
      .getComponent(ComboBox)
      .vm.$emit('update:modelValue', 'USD');
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.post).toHaveBeenCalledWith(
      expect.stringContaining('custom_attribute_definitions'),
      expect.objectContaining({
        attribute_key: 'amount',
        ai_eligible: true,
        analytics_unit: 'USD',
        analytics_unit_attribute_id: null,
      })
    );
    wrapper.unmount();
  });

  it('loads a currency and saves a unit reference as an integer, clearing the fixed unit', async () => {
    axios.patch.mockResolvedValue({ data: selectedAttribute });
    const wrapper = mount(EditAttribute, {
      props: { selectedAttribute },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    const units = wrapper.getComponent(AttributeUnitInput);
    expect(units.getComponent(ComboBox).props('modelValue')).toBe('USD');
    await units.get('[role=switch]').trigger('click');
    const picker = units.getComponent(ComboBox);
    expect(picker.props('options')).toEqual([{ value: 11, label: 'Currency' }]);
    picker.vm.$emit('update:modelValue', 11);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.patch).toHaveBeenCalledWith(
      expect.stringContaining('/21'),
      expect.objectContaining({
        ai_eligible: true,
        analytics_unit: null,
        analytics_unit_attribute_id: 11,
      })
    );
    wrapper.unmount();
  });

  it('shows API validation errors without closing or losing form values', async () => {
    axios.patch.mockRejectedValue({
      response: { data: { error: 'Invalid analytics metadata' } },
    });
    const wrapper = mount(AttributeForm, {
      props: { selectedAttribute },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(wrapper.get('[role=alert]').text()).toBe(
      'ATTRIBUTES_MGMT.API_ERRORS.INVALID_ANALYTICS'
    );
    expect(wrapper.getComponent(Input).props('modelValue')).toBe('Amount');
    expect(wrapper.emitted('close')).toBeUndefined();
    wrapper.unmount();
  });

  it.each([
    ['company_attribute', 1],
    ['contact_attribute', 9],
    ['conversation_attribute', 9],
  ])('hides opt-in for %s type %s', (attributeModel, attributeType) => {
    const wrapper = mount(AttributeAnalyticsInput, {
      props: {
        attributeModel,
        attributeType,
        modelValue: { ai_eligible: false },
      },
    });
    expect(wrapper.find('[role=switch]').exists()).toBe(false);
    wrapper.unmount();
  });
});

describe('attribute type relevance', () => {
  it.each([0, 4, 5, 6, 7, 8])(
    'keeps queries available without units or formulas for type %s',
    async attributeType => {
      const wrapper = mount(AttributeForm, {
        props: { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
      });
      wrapper
        .getComponent('[data-testid="attribute-type"]')
        .vm.$emit('update:modelValue', attributeType);
      await flushPromises();
      expect(
        wrapper
          .getComponent(AttributeAnalyticsInput)
          .find('[role=switch]')
          .exists()
      ).toBe(true);
      expect(
        wrapper
          .getComponent(AttributeUnitInput)
          .findComponent(ComboBox)
          .exists()
      ).toBe(false);
      expect(wrapper.vm.supportsFormula).toBe(false);
      wrapper.unmount();
    }
  );

  it.each([1, 2, 3])(
    'offers numeric configuration and contact formulas for type %s',
    async attributeType => {
      const wrapper = mount(AttributeForm, {
        props: { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
      });
      wrapper
        .getComponent('[data-testid="attribute-type"]')
        .vm.$emit('update:modelValue', attributeType);
      await flushPromises();
      expect(wrapper.vm.supportsFormula).toBe(true);
      expect(
        wrapper.getComponent(AttributeUnitInput).text() +
          JSON.stringify(wrapper.getComponent(AttributeUnitInput).props())
      ).not.toContain('UNIT_MODE');
      wrapper.findAllComponents(ComboBox)[0].vm.$emit('update:modelValue', 0);
      await flushPromises();
      expect(wrapper.vm.supportsFormula).toBe(false);
      wrapper.unmount();
    }
  );

  it('clears units, formula, regex and list configuration when the type changes', async () => {
    const wrapper = mount(AttributeForm, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    wrapper
      .getComponent('[data-testid="attribute-type"]')
      .vm.$emit('update:modelValue', 2);
    await flushPromises();
    Object.assign(wrapper.vm.form, {
      formulaEnabled: true,
      formulaSourceKey: 'amount',
      regexEnabled: true,
      regexPattern: '/x/',
      values: ['hidden'],
    });
    wrapper.vm.analyticsMetadata = {
      ai_eligible: true,
      analytics_unit: null,
      analytics_unit_attribute_id: 11,
    };
    wrapper
      .getComponent('[data-testid="attribute-type"]')
      .vm.$emit('update:modelValue', 0);
    await flushPromises();
    expect(wrapper.vm.analyticsMetadata).toEqual({
      ai_eligible: true,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    });
    expect(wrapper.vm.form).toMatchObject({
      formulaEnabled: false,
      formulaSourceKey: '',
      regexEnabled: false,
      regexPattern: '',
      values: [],
    });
    wrapper.unmount();
  });

  it('clears opt-in, references and formula when changing models', async () => {
    const wrapper = mount(AttributeForm, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    wrapper
      .getComponent('[data-testid="attribute-type"]')
      .vm.$emit('update:modelValue', 1);
    await flushPromises();
    Object.assign(wrapper.vm.form, {
      formulaEnabled: true,
      formulaSourceKey: 'amount',
    });
    wrapper.vm.analyticsMetadata = {
      ai_eligible: true,
      analytics_unit: null,
      analytics_unit_attribute_id: 11,
    };
    wrapper.findAllComponents(ComboBox)[0].vm.$emit('update:modelValue', 0);
    await flushPromises();
    expect(wrapper.vm.form.formulaEnabled).toBe(false);
    expect(wrapper.vm.analyticsMetadata).toMatchObject({
      ai_eligible: false,
      analytics_unit_attribute_id: null,
    });
    wrapper.unmount();
  });

  it.each(['create', 'update'])(
    'requires a currency only when opted in on %s',
    async action => {
      const wrapper = mount(AttributeForm, {
        props:
          action === 'update'
            ? {
                selectedAttribute: {
                  ...selectedAttribute,
                  ai_eligible: false,
                  analytics_unit: null,
                },
              }
            : { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
      });
      if (action === 'create') {
        wrapper
          .getComponent('[data-testid="attribute-type"]')
          .vm.$emit('update:modelValue', 2);
        await flushPromises();
      }
      expect(wrapper.vm.currencyMissing).toBe(false);
      await wrapper
        .getComponent(AttributeAnalyticsInput)
        .get('[role=switch]')
        .trigger('click');
      expect(wrapper.vm.currencyMissing).toBe(true);
      expect(
        wrapper.getComponent(AttributeUnitInput).get('[role=status]').text()
      ).toContain('CURRENCY_REQUIRED');
      wrapper
        .getComponent(AttributeUnitInput)
        .getComponent(ComboBox)
        .vm.$emit('update:modelValue', 'USD');
      await flushPromises();
      expect(wrapper.vm.currencyMissing).toBe(false);
      wrapper.unmount();
    }
  );

  it.each(['analytics_unit', 'analytics_unit_attribute_id'])(
    'removes hidden legacy %s when editing text',
    field => {
      const wrapper = mount(AttributeForm, {
        props: {
          selectedAttribute: {
            ...selectedAttribute,
            attribute_display_type: 'text',
            [field]: field === 'analytics_unit' ? 'USD' : 11,
          },
        },
        global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
      });
      expect(wrapper.vm.analyticsMetadata).toEqual({
        ai_eligible: true,
        analytics_unit: null,
        analytics_unit_attribute_id: null,
      });
      wrapper.unmount();
    }
  );

  it('keeps a configured currency when disabling Copilot queries', async () => {
    axios.patch.mockResolvedValue({ data: selectedAttribute });
    const wrapper = mount(AttributeForm, {
      props: { selectedAttribute },
      global: { plugins: [makeStore()], stubs: { SidePanel: panelStub } },
    });
    await wrapper
      .getComponent(AttributeAnalyticsInput)
      .get('[role=switch]')
      .trigger('click');
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.patch).toHaveBeenCalledWith(
      expect.any(String),
      expect.objectContaining({
        ai_eligible: false,
        analytics_unit: 'USD',
        analytics_unit_attribute_id: null,
      })
    );
    wrapper.unmount();
  });
});
