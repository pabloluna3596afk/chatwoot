import catalog from 'dashboard/components-next/variable-picker/specs/catalog.json';
import 'dashboard/api/variables';

import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import { createI18n } from 'vue-i18n';
import FlowPhoneSimulator from '../FlowPhoneSimulator.vue';
import FlowPhoneCanvas from '../FlowPhoneCanvas.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Checkbox from 'dashboard/components-next/checkbox/Checkbox.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import RadioCard from 'dashboard/components-next/radioCard/RadioCard.vue';
import esFlow from 'dashboard/i18n/locale/es/whatsappFlows.json';
import esConversation from 'dashboard/i18n/locale/es/conversation.json';

vi.mock('dashboard/api/variables', () => ({
  default: { catalog: vi.fn(async () => ({ data: catalog })) },
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

describe('FlowPhoneSimulator', () => {
  let wrapper;
  let definition;
  let global;
  let requests;
  beforeEach(() => {
    definition = {
      screens: [
        {
          title: 'Tus datos',
          button: 'Continuar',
          blocks: [
            {
              type: 'short_text',
              key: 'name',
              label: 'Nombre',
              required: true,
              save_to: { target: 'contact.name' },
            },
            {
              type: 'dropdown',
              key: 'topic',
              label: 'Motivo',
              options: [
                { id: 'general', title: 'General' },
                { id: 'other', title: 'Otro' },
              ],
            },
            {
              type: 'short_text',
              key: 'detail',
              label: 'Detalle',
              required: true,
              visible_when: { key: 'topic', op: 'equals', value: 'other' },
            },
          ],
        },
        {
          title: 'Confirmación',
          button: 'Enviar',
          blocks: [
            { type: 'optin', key: 'consent', label: 'Acepto', required: true },
            { type: 'long_text', key: 'optional', label: 'Opcional' },
          ],
        },
      ],
    };
    global = {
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
            '<div v-if="isOpen"><slot /><button data-testid="file-confirm" @click="$emit(\'confirm\')" /></div>',
        },
      },
      plugins: [
        createStore({ getters: { getSelectedChatAttachments: () => [] } }),
        createI18n({
          legacy: false,
          locale: 'es',
          messages: { es: { ...esFlow, ...esConversation } },
          missingWarn: false,
          fallbackWarn: false,
        }),
      ],
      directives: {
        dompurifyHtml: (el, binding) => {
          el.textContent = binding.value;
        },
      },
    };
    requests = vi
      .spyOn(window, 'fetch')
      .mockRejectedValue(new Error('No network in preview'));
    wrapper = mount(FlowPhoneSimulator, {
      attachTo: document.body,
      props: { definition },
      global,
    });
  });
  afterEach(() => {
    wrapper.unmount();
    requests.mockRestore();
  });

  it('validates required fields only on submit and focuses the first error', async () => {
    expect(
      wrapper.get('[data-testid="flow-preview-next"]').classes()
    ).toContain('bg-n-brand');
    expect(wrapper.text()).not.toContain('Completa este campo');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.text()).toContain('Completa este campo para continuar');
    expect(wrapper.get('#flow-preview-name').attributes('aria-invalid')).toBe(
      'true'
    );
    expect(document.activeElement).toBe(
      wrapper.get('#flow-preview-name').element
    );
    expect(wrapper.get('[data-testid="flow-phone-frame"]').text()).toContain(
      '1 / 2'
    );
  });

  it('reacts to visibility changes and discards hidden answers permanently', async () => {
    await wrapper.get('#flow-preview-name').setValue('Ana');
    wrapper.findComponent(ComboBox).vm.$emit('update:modelValue', 'other');
    await flushPromises();
    await wrapper.get('#flow-preview-detail').setValue('Viejo');
    wrapper.findComponent(ComboBox).vm.$emit('update:modelValue', 'general');
    await flushPromises();
    expect(wrapper.find('#flow-preview-detail').exists()).toBe(false);
    wrapper.findComponent(ComboBox).vm.$emit('update:modelValue', 'other');
    await flushPromises();
    expect(wrapper.get('#flow-preview-detail').element.value).toBe('');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.text()).toContain('Completa este campo');
  });

  it('requires real button text before the preview can advance', async () => {
    await wrapper.setProps({
      definition: {
        screens: [{ title: 'Empty', button: '', blocks: [] }],
      },
    });
    const next = wrapper.get('[data-testid="flow-preview-next"]');
    expect(next.attributes('disabled')).toBeDefined();
    await wrapper.get('form').trigger('submit');
    expect(wrapper.emitted('complete')).toBeUndefined();
  });

  it('navigates screens and completes locally without a result chat or requests', async () => {
    const before = JSON.stringify(definition);
    await wrapper.get('#flow-preview-name').setValue('Ana');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.get('[data-testid="flow-phone-frame"]').text()).toContain(
      '2 / 2'
    );
    expect(wrapper.emitted('complete')).toBeUndefined();
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await wrapper.get('form').trigger('submit');
    expect(wrapper.emitted('complete')).toHaveLength(1);
    expect(wrapper.find('[data-testid="flow-preview-result"]').exists()).toBe(
      false
    );
    expect(wrapper.find('[data-bubble-name]').exists()).toBe(false);
    expect(JSON.stringify(definition)).toBe(before);
    expect(requests).not.toHaveBeenCalled();
  });

  it('keeps the responsive phone frame for simulation while editing uses a screen canvas', () => {
    const canvas = mount(FlowPhoneCanvas, {
      props: { definition, screenIndex: 0 },
      global,
    });
    expect(canvas.find('[data-testid="flow-phone-frame"]').exists()).toBe(
      false
    );
    const trying = wrapper.get('[data-testid="flow-phone-frame"]');
    expect(trying.classes()).toContain('w-[var(--phone-preview-width)]');
    expect(trying.classes()).toContain('max-w-full');
    expect(trying.classes()).toContain(
      'h-[clamp(24rem,calc(100dvh-15rem),38rem)]'
    );
    expect(
      wrapper.get('[data-testid="flow-phone-scroll"]').classes()
    ).toContain('overflow-y-auto');
    canvas.unmount();
  });

  it('resets responses and navigation before completing', async () => {
    await wrapper.get('#flow-preview-name').setValue('Ana');
    await wrapper.get('form').trigger('submit');
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await wrapper.get('[data-testid="flow-preview-reset"]').trigger('click');
    expect(wrapper.get('#flow-preview-name').element.value).toBe('');
    expect(wrapper.get('[data-testid="flow-phone-frame"]').text()).toContain(
      '1 / 2'
    );
    expect(wrapper.emitted('complete')).toBeUndefined();
  });

  it('uses app controls for number/date/text, choices and simulated files', async () => {
    const types = [
      'short_text',
      'date',
      'long_text',
      'radio',
      'checkbox',
      'photo',
      'document',
    ];
    await wrapper.setProps({
      definition: {
        screens: [
          {
            title: 'Tipos',
            button: 'Enviar',
            blocks: types.map(type => ({
              type,
              key: type,
              label: type,
              input: 'number',
              options: [{ id: 'a', title: 'A' }],
              max_files: 2,
            })),
          },
        ],
      },
    });
    expect(wrapper.findAllComponents(Input)).toHaveLength(2);
    expect(wrapper.find('input[type="date"]').exists()).toBe(true);
    expect(wrapper.find('input[type="radio"]').exists()).toBe(true);
    expect(wrapper.findComponent(Checkbox).exists()).toBe(true);
    expect(wrapper.find('input[type="file"]').exists()).toBe(false);
    wrapper.findComponent(RadioCard).vm.$emit('select', 'flow-preview-radio-a');
    await flushPromises();
    expect(wrapper.get('input[type="radio"]').element.checked).toBe(true);
    await wrapper.get('[data-field="photo"] button').trigger('click');
    expect(wrapper.get('[data-field="photo"]').text()).not.toContain(
      'Archivo de prueba'
    );
    await wrapper.get('[data-testid="file-confirm"]').trigger('click');
    expect(wrapper.get('[data-field="photo"]').text()).toContain(
      'Archivo de prueba'
    );
  });

  it('waits for valid final answers before emitting completion', async () => {
    await wrapper.get('#flow-preview-name').setValue('Ana');
    await wrapper.get('form').trigger('submit');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.emitted('complete')).toBeUndefined();
    await wrapper.get('input[type="checkbox"]').setValue(true);
    await wrapper.get('form').trigger('submit');
    expect(wrapper.emitted('complete')).toHaveLength(1);
  });
});
