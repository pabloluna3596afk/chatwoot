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
  ])('disables opt-in for %s type %s', (attributeModel, attributeType) => {
    const wrapper = mount(AttributeAnalyticsInput, {
      props: {
        attributeModel,
        attributeType,
        modelValue: { ai_eligible: false },
      },
      global: { plugins: [makeStore()] },
    });
    expect(wrapper.get('input[type=checkbox]').element.disabled).toBe(true);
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
