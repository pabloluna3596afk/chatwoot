import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import axios from 'axios';
import { useAlert } from 'dashboard/composables';
import attributes from 'dashboard/store/modules/attributes';
import AddAttribute from '../AddAttribute.vue';
import EditAttribute from '../EditAttribute.vue';
import AttributeAnalyticsInput from '../AttributeAnalyticsInput.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Input from 'dashboard/components-next/input/Input.vue';

vi.mock('axios');
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
global.axios = axios;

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
    getters: { getUIFlags: () => ({}) },
    modules: {
      attributes: {
        ...attributes,
        state: () => ({ records: [...definitions], uiFlags: {} }),
      },
    },
  });

describe('attribute analytics settings', () => {
  it('creates an opted-in attribute with fixed units through form, store and API', async () => {
    const store = makeStore();
    axios.post.mockResolvedValue({ data: selectedAttribute });
    const wrapper = mount(AddAttribute, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [store] },
    });
    await wrapper.setData({
      displayName: 'Amount',
      description: 'Order amount',
      attributeKey: 'amount',
      attributeType: 2,
    });
    const settings = wrapper.getComponent(AttributeAnalyticsInput);
    expect(settings.get('input[type=checkbox]').element.checked).toBe(false);
    await settings.get('input[type=checkbox]').setValue(true);
    settings.getComponent(Input).vm.$emit('update:modelValue', 'USD');
    await flushPromises();
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.post).toHaveBeenCalledWith(
      expect.stringContaining('custom_attribute_definitions'),
      expect.objectContaining({
        ai_eligible: true,
        analytics_unit: 'USD',
        analytics_unit_attribute_id: null,
      })
    );
    expect(
      store.getters['attributes/getContactAttributes'].find(
        def => def.id === 21
      )
    ).toMatchObject({ aiEligible: true, analyticsUnit: 'USD' });
    wrapper.unmount();
  });

  it('loads metadata and saves a unit reference as an integer, clearing the fixed unit', async () => {
    const store = makeStore();
    const saved = {
      ...selectedAttribute,
      analytics_unit: null,
      analytics_unit_attribute_id: 11,
    };
    axios.patch.mockResolvedValue({ data: saved });
    const wrapper = mount(EditAttribute, {
      props: { selectedAttribute },
      global: { plugins: [store] },
    });
    await flushPromises();
    const settings = wrapper.getComponent(AttributeAnalyticsInput);
    expect(settings.getComponent(Input).props('modelValue')).toBe('USD');
    settings.getComponent(ComboBox).vm.$emit('update:modelValue', 'reference');
    await flushPromises();
    const picker = settings.findAllComponents(ComboBox)[1];
    expect(picker.props('options')).toEqual([{ value: 11, label: 'Currency' }]);
    picker.vm.$emit('update:modelValue', 11);
    await flushPromises();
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

  it('keeps existing attributes opted out and shows API validation errors without closing the form', async () => {
    const onClose = vi.fn();
    axios.patch.mockRejectedValue({
      response: { data: { error: 'Invalid analytics metadata' } },
    });
    const wrapper = mount(EditAttribute, {
      props: {
        selectedAttribute: { ...selectedAttribute, ai_eligible: false },
        onOnClose: onClose,
      },
      global: { plugins: [makeStore()] },
    });
    await flushPromises();
    expect(
      wrapper.getComponent(AttributeAnalyticsInput).get('input[type=checkbox]')
        .element.checked
    ).toBe(false);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(useAlert).toHaveBeenCalledWith('Invalid analytics metadata');
    expect(onClose).not.toHaveBeenCalled();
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
      global: { plugins: [makeStore()] },
    });
    expect(wrapper.find('input[type=checkbox]').exists()).toBe(false);
    wrapper.unmount();
  });

  it('clears opt-in and units when the creation model changes', async () => {
    const wrapper = mount(AttributeAnalyticsInput, {
      props: {
        attributeModel: 'contact_attribute',
        attributeType: 2,
        modelValue: {
          ai_eligible: true,
          analytics_unit: null,
          analytics_unit_attribute_id: 11,
        },
      },
      global: { plugins: [makeStore()] },
    });
    expect(wrapper.findAllComponents(ComboBox)[1].props('modelValue')).toBe(11);
    await wrapper.setProps({ attributeModel: 'conversation_attribute' });
    expect(wrapper.emitted('update:modelValue').at(-1)[0]).toEqual({
      ai_eligible: false,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    });
    wrapper.unmount();
  });
});

describe('attribute type relevance', () => {
  it.each([0, 4, 5, 6, 7, 8])(
    'keeps analysis available without units or formulas for type %s',
    async attributeType => {
      const wrapper = mount(AddAttribute, {
        props: { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()] },
      });
      await wrapper.setData({ attributeType });
      const settings = wrapper.getComponent(AttributeAnalyticsInput);
      await settings.get('input[type=checkbox]').setValue(true);
      expect(settings.findComponent(Input).exists()).toBe(false);
      expect(settings.findComponent(ComboBox).exists()).toBe(false);
      expect(wrapper.vm.supportsFormula).toBe(false);
      expect(settings.text()).toContain(
        'ATTRIBUTES_MGMT.ANALYTICS.GROUPING_HELP'
      );
      wrapper.unmount();
    }
  );

  it.each([1, 2, 3])(
    'offers units and formulas only for numeric contact type %s',
    async attributeType => {
      const wrapper = mount(AddAttribute, {
        props: { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()] },
      });
      await wrapper.setData({ attributeType });
      await wrapper
        .getComponent(AttributeAnalyticsInput)
        .get('input[type=checkbox]')
        .setValue(true);
      expect(
        wrapper
          .getComponent(AttributeAnalyticsInput)
          .findComponent(Input)
          .exists()
      ).toBe(true);
      expect(wrapper.vm.supportsFormula).toBe(true);
      await wrapper.setData({ attributeModel: 0 });
      expect(wrapper.vm.supportsFormula).toBe(false);
      wrapper.unmount();
    }
  );

  it('clears hidden units, reference mode, formulas, regex and lists on type changes', async () => {
    const wrapper = mount(AddAttribute, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()] },
    });
    await wrapper.setData({ attributeType: 2 });
    await wrapper.setData({
      analyticsMetadata: {
        ai_eligible: true,
        analytics_unit: null,
        analytics_unit_attribute_id: 11,
      },
      formulaEnabled: true,
      formulaSourceKey: 'amount',
      formulaOp: 'avg',
      regexEnabled: true,
      regexPattern: '/x/',
      regexCue: 'x',
      values: ['hidden'],
    });
    await wrapper.setData({ attributeType: 0 });
    expect(wrapper.vm.analyticsMetadata).toEqual({
      ai_eligible: true,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    });
    expect(wrapper.vm.formulaEnabled).toBe(false);
    expect(wrapper.vm.formulaSourceKey).toBe('');
    expect(wrapper.vm.regexPattern).toBe(null);
    expect(wrapper.vm.values).toEqual([]);
    await wrapper.setData({ attributeType: 1 });
    expect(
      wrapper
        .getComponent(AttributeAnalyticsInput)
        .getComponent(ComboBox)
        .props('modelValue')
    ).toBe('fixed');
    await wrapper.setData({ attributeType: 9 });
    expect(wrapper.vm.analyticsMetadata.ai_eligible).toBe(false);
    wrapper.unmount();
  });

  it('clears the formula when changing models', async () => {
    const wrapper = mount(AddAttribute, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()] },
    });
    await wrapper.setData({ attributeType: 1 });
    await wrapper.setData({ formulaEnabled: true, formulaSourceKey: 'amount' });
    await wrapper.setData({ attributeModel: 0 });
    expect(wrapper.vm.formulaEnabled).toBe(false);
    expect(wrapper.vm.formulaSourceKey).toBe('');
    wrapper.unmount();
  });

  it.each(['create', 'update'])(
    'requires currency only when opted in on %s',
    async action => {
      const editing = action === 'update';
      const wrapper = mount(editing ? EditAttribute : AddAttribute, {
        props: editing
          ? {
              selectedAttribute: {
                ...selectedAttribute,
                ai_eligible: false,
                analytics_unit: null,
              },
            }
          : { selectedAttributeModelTab: 1 },
        global: { plugins: [makeStore()] },
      });
      await flushPromises();
      await wrapper.setData({
        displayName: 'Amount',
        description: 'Demo',
        attributeKey: 'amount',
        attributeType: 2,
      });
      expect(wrapper.vm.isCurrencyUnitMissing).toBe(false);
      await wrapper
        .getComponent(AttributeAnalyticsInput)
        .get('input[type=checkbox]')
        .setValue(true);
      expect(wrapper.vm.isButtonDisabled).toBe(true);
      expect(
        wrapper
          .getComponent(AttributeAnalyticsInput)
          .get('[role=status]')
          .text()
      ).toContain('ATTRIBUTES_MGMT.ANALYTICS.CURRENCY_REQUIRED');
      const dispatch = vi.spyOn(wrapper.vm.$store, 'dispatch');
      await wrapper.get('form').trigger('submit');
      expect(dispatch).not.toHaveBeenCalled();
      wrapper
        .getComponent(AttributeAnalyticsInput)
        .getComponent(Input)
        .vm.$emit('update:modelValue', 'USD');
      await flushPromises();
      expect(wrapper.vm.isButtonDisabled).toBe(false);
      wrapper.unmount();
    }
  );

  it('does not send hidden regex, list or formula data from a text form', async () => {
    axios.post.mockResolvedValue({ data: selectedAttribute });
    const wrapper = mount(AddAttribute, {
      props: { selectedAttributeModelTab: 1 },
      global: { plugins: [makeStore()] },
    });
    await wrapper.setData({ attributeType: 1 });
    await wrapper.setData({
      formulaEnabled: true,
      formulaSourceKey: 'amount',
      regexEnabled: true,
      regexPattern: '/x/',
      values: ['hidden'],
    });
    await wrapper.setData({
      attributeType: 0,
      displayName: 'Demo',
      description: 'Demo',
      attributeKey: 'demo',
    });
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.post).toHaveBeenLastCalledWith(
      expect.any(String),
      expect.objectContaining({
        formula: null,
        attribute_values: [],
        regex_pattern: null,
        regex_cue: null,
      })
    );
    wrapper.unmount();
  });
});

it.each(['analytics_unit', 'analytics_unit_attribute_id'])(
  'removes hidden legacy %s when editing text',
  async field => {
    const selected = {
      ...selectedAttribute,
      attribute_display_type: 'text',
      [field]: field === 'analytics_unit' ? 'USD' : 11,
    };
    axios.patch.mockResolvedValue({ data: selected });
    const wrapper = mount(EditAttribute, {
      props: { selectedAttribute: selected },
      global: { plugins: [makeStore()] },
    });
    await flushPromises();
    expect(wrapper.vm.analyticsMetadata).toEqual({
      ai_eligible: true,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    });
    expect(
      wrapper
        .getComponent(AttributeAnalyticsInput)
        .findComponent(Input)
        .exists()
    ).toBe(false);
    await wrapper.get('form').trigger('submit');
    await flushPromises();
    expect(axios.patch).toHaveBeenLastCalledWith(
      expect.any(String),
      expect.objectContaining({
        analytics_unit: null,
        analytics_unit_attribute_id: null,
      })
    );
    wrapper.unmount();
  }
);

it('clears an obsolete currency reference when disabling analysis and requires a unit on reactivation', async () => {
  axios.patch.mockResolvedValue({ data: selectedAttribute });
  const wrapper = mount(EditAttribute, {
    props: {
      selectedAttribute: {
        ...selectedAttribute,
        analytics_unit: null,
        analytics_unit_attribute_id: 12,
      },
    },
    global: { plugins: [makeStore()] },
  });
  await flushPromises();
  const settings = wrapper.getComponent(AttributeAnalyticsInput);
  await settings.get('input[type=checkbox]').setValue(false);
  expect(wrapper.vm.analyticsMetadata).toEqual({
    ai_eligible: false,
    analytics_unit: null,
    analytics_unit_attribute_id: null,
  });
  expect(wrapper.vm.isButtonDisabled).toBe(false);
  await wrapper.get('form').trigger('submit');
  await flushPromises();
  expect(axios.patch).toHaveBeenLastCalledWith(
    expect.any(String),
    expect.objectContaining({
      ai_eligible: false,
      analytics_unit: null,
      analytics_unit_attribute_id: null,
    })
  );
  await settings.get('input[type=checkbox]').setValue(true);
  expect(wrapper.vm.isButtonDisabled).toBe(true);
  expect(settings.getComponent(ComboBox).props('modelValue')).toBe('fixed');
  wrapper.unmount();
});
