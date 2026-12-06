import 'dashboard/api/variables';

import { flushPromises, mount } from '@vue/test-utils';
import { startingDefinition } from '../flowDefinition';
import FlowBuilderPage from '../FlowBuilderPage.vue';
import FlowPhoneCanvas from '../FlowPhoneCanvas.vue';
import FlowBlockEditor from '../FlowBlockEditor.vue';
import Draggable from 'vuedraggable';
import DropdownMenu from 'dashboard/components-next/dropdown-menu/DropdownMenu.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import { createStore } from 'vuex';

vi.mock('@vueuse/core', async importOriginal => ({
  ...(await importOriginal()),
  useMediaQuery: () => ({ value: true }),
}));

vi.mock('dashboard/api/variables', () => ({
  default: { catalog: vi.fn(async () => ({ data: { variables: [] } })) },
}));
vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, args) => (args ? `${key} ${JSON.stringify(args)}` : key),
    te: () => false,
  }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/api/whatsappFlows', () => ({
  default: { validate: vi.fn(), create: vi.fn(), update: vi.fn() },
}));

const DialogStub = {
  name: 'Dialog',
  props: ['title'],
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
    '<div v-if="isOpen" :data-title="title"><slot /><slot name="footer" /><button data-testid="stub-confirm" @click="$emit(\'confirm\')" /></div>',
};

const makeApi = () => ({
  validate: vi.fn().mockResolvedValue({
    data: { valid: true, errors: [], flow_json: { version: '7.3' } },
  }),
  create: vi.fn().mockResolvedValue({ data: { id: 9, name: 'Datos' } }),
  update: vi.fn().mockResolvedValue({ data: { id: 9, name: 'Datos 2' } }),
});

const sampleFlow = (extra = {}) => ({
  id: 7,
  name: 'Datos',
  categories: ['LEAD_GENERATION'],
  definition: {
    schema_version: 1,
    screens: [
      {
        title: 'Tus datos',
        button: 'Continuar',
        blocks: [
          { type: 'short_text', key: 'nombre', label: 'Nombre', input: 'text' },
          {
            type: 'short_text',
            key: 'correo',
            label: 'Correo',
            input: 'email',
          },
        ],
      },
      {
        title: 'Tu cita',
        button: 'Enviar',
        blocks: [
          {
            type: 'radio',
            key: 'necesitas',
            label: '¿Qué necesitas?',
            options: [
              { id: 'consulta', title: 'Consulta' },
              { id: 'otro', title: 'Otro' },
            ],
          },
          {
            type: 'long_text',
            key: 'mas',
            label: 'Cuéntanos más',
            visible_when: { key: 'necesitas', op: 'equals', value: 'otro' },
          },
        ],
      },
    ],
  },
  ...extra,
});

const mountPage = async (flow = sampleFlow(), api = makeApi()) => {
  const wrapper = mount(FlowBuilderPage, {
    props: { flow, api },
    global: {
      plugins: [
        createStore({
          modules: {
            attributes: {
              namespaced: true,
              getters: { getAttributes: () => [] },
              actions: { get: vi.fn() },
            },
          },
        }),
      ],
      mocks: { $t: key => key },
      directives: { tooltip: {} },
      stubs: { Dialog: DialogStub },
    },
  });
  await flushPromises();
  return { wrapper, api };
};

const tabs = wrapper => wrapper.findAll('[data-testid="flow-screen-select"]');
const canvasBlocks = wrapper =>
  wrapper.findAll('[data-testid="flow-canvas-block"]');
// Portal content is intentionally outside the page's DOM subtree.
const popover = wrapper =>
  wrapper
    .findAllComponents(MenuPopover)
    .find(menu => menu.findComponent(DropdownMenu).exists())
    .getComponent(DropdownMenu);

const toggleTry = async wrapper => {
  await wrapper.get('[data-testid="flow-preview-try"]').trigger('click');
  await flushPromises();
};

const menuAction = async (wrapper, kind, index, action) => {
  const item = ['up', 'down'].includes(action) ? `move-${action}` : action;
  await wrapper
    .findAll(`[data-testid="flow-${kind}-actions"]`)
    [index].trigger('click');
  await popover(wrapper)
    .get(`[data-testid="flow-${kind}-${item}"]`)
    .trigger('click');
  await flushPromises();
};
const addField = async (wrapper, kind) => {
  await wrapper.get('[data-testid="flow-field-add"]').trigger('click');
  await wrapper.get(`[data-testid="flow-add-${kind}"]`).trigger('click');
  await flushPromises();
};

describe('FlowBuilderPage', () => {
  it('collapses screen children without edits and reorders a child with the keyboard without moving its screen', async () => {
    const { wrapper } = await mountPage();
    const definition = wrapper
      .findComponent(FlowPhoneCanvas)
      .props('definition');
    const before = JSON.stringify(definition);
    await wrapper
      .findAll('[data-testid="flow-screen-expand"]')[0]
      .trigger('click');
    expect(
      wrapper.get('[data-testid="flow-screen-children"]').isVisible()
    ).toBe(false);
    expect(JSON.stringify(definition)).toBe(before);
    await wrapper
      .findAll('[data-testid="flow-screen-expand"]')[0]
      .trigger('click');
    await wrapper
      .findAll('[data-testid="flow-field-select"]')[0]
      .trigger('keydown', { key: 'ArrowDown', altKey: true });
    expect(definition.screens.map(screen => screen.title)).toEqual([
      'Tus datos',
      'Tu cita',
    ]);
    expect(definition.screens[0].blocks.map(block => block.key)).toEqual([
      'correo',
      'nombre',
    ]);
    wrapper.unmount();
  });
  it('duplicates a screen with independent answers and keeps the new screen selected', async () => {
    const { wrapper } = await mountPage();
    await menuAction(wrapper, 'screen', 1, 'duplicate');
    const definition = wrapper
      .findComponent(FlowPhoneCanvas)
      .props('definition');
    expect(definition.screens).toHaveLength(3);
    expect(tabs(wrapper)[2].attributes('aria-pressed')).toBe('true');
    expect(definition.screens[2].blocks[0].key).toBe('necesitas_2');
    expect(definition.screens[2].blocks[1].visible_when.key).toBe(
      'necesitas_2'
    );
    expect(definition.screens[1].blocks[1].visible_when.key).toBe('necesitas');
    wrapper.unmount();
  });

  it('duplicates and moves a selected block between screens without losing its selection', async () => {
    const { wrapper } = await mountPage();
    await menuAction(wrapper, 'field', 0, 'duplicate');
    expect(canvasBlocks(wrapper)[1].attributes('data-selected')).toBe('true');
    await menuAction(wrapper, 'field', 1, 'move');
    await wrapper.get('[data-testid="flow-move-to-1"]').trigger('click');
    const definition = wrapper
      .findComponent(FlowPhoneCanvas)
      .props('definition');
    expect(definition.screens[0].blocks).toHaveLength(2);
    expect(definition.screens[1].blocks.at(-1).key).toBe('nombre_2');
    expect(canvasBlocks(wrapper).at(-1).attributes('data-selected')).toBe(
      'true'
    );
    wrapper.unmount();
  });

  it('discards stale JSON immediately and reports validation request failures', async () => {
    const { wrapper, api } = await mountPage();
    api.validate.mockRejectedValueOnce(new Error('offline'));
    await canvasBlocks(wrapper)[0].trigger('click');
    await wrapper
      .get('[data-testid="flow-block-label"] input')
      .setValue('Updated');
    await wrapper.get('[data-testid="flow-actions"]').trigger('click');
    expect(
      popover(wrapper)
        .get('[data-testid="flow-json-toggle"]')
        .attributes('disabled')
    ).toBeDefined();
    await new Promise(resolve => {
      setTimeout(resolve, 550);
    });
    await flushPromises();
    expect(
      wrapper.get('[data-testid="flow-validation-state"]').text()
    ).toContain('WHATSAPP_FLOWS.EDITOR.VALIDATION.failed');
    wrapper.unmount();
  });

  it('renders Guardar as the primary blue action', async () => {
    const { wrapper } = await mountPage();

    expect(wrapper.get('[data-testid="flow-editor-save"]').classes()).toContain(
      'bg-n-brand'
    );
  });

  it('shows local testing beside Save and keeps JSON in advanced tools', async () => {
    const { wrapper } = await mountPage();
    expect(wrapper.get('[data-testid="flow-preview-try"]').exists()).toBe(true);
    await wrapper.get('[data-testid="flow-actions"]').trigger('click');
    expect(
      popover(wrapper).get('[data-testid="flow-json-toggle"]').exists()
    ).toBe(true);
    expect(
      popover(wrapper).find('[data-testid="flow-preview-try"]').exists()
    ).toBe(false);
  });

  it('opens Try in its own dialog without remounting the canvas or losing selection and dirty state', async () => {
    const { wrapper, api } = await mountPage();
    await canvasBlocks(wrapper)[0].trigger('click');
    await wrapper
      .get('[data-testid="flow-editor-name"] input')
      .setValue('Edited name');
    const canvasUid = wrapper.findComponent(FlowPhoneCanvas).vm.$.uid;
    const editorUid = wrapper.findComponent(FlowBlockEditor).vm.$.uid;
    const original = JSON.stringify(
      wrapper.findComponent(FlowPhoneCanvas).props('definition')
    );
    const calls = api.validate.mock.calls.length;
    await toggleTry(wrapper);
    expect(
      wrapper
        .find('[data-testid="flow-try-dialog"] [data-testid="flow-simulator"]')
        .exists()
    ).toBe(true);
    expect(wrapper.findComponent(FlowPhoneCanvas).vm.$.uid).toBe(canvasUid);
    await wrapper.get('#flow-preview-nombre').setValue('Local only');
    await wrapper.get('[data-testid="flow-try-reset"]').trigger('click');
    expect(wrapper.get('#flow-preview-nombre').element.value).toBe('');
    await wrapper.get('#flow-preview-nombre').setValue('Local only');
    await wrapper.get('[data-testid="flow-try-close"]').trigger('click');
    expect(wrapper.find('[data-testid="flow-simulator"]').exists()).toBe(false);
    expect(wrapper.findComponent(FlowPhoneCanvas).vm.$.uid).toBe(canvasUid);
    expect(wrapper.findComponent(FlowBlockEditor).vm.$.uid).toBe(editorUid);
    expect(canvasBlocks(wrapper)[0].attributes('data-selected')).toBe('true');
    expect(wrapper.get('[data-testid="flow-save-state"]').text()).toBe(
      'WHATSAPP_FLOWS.EDITOR.UNSAVED'
    );
    expect(
      JSON.stringify(wrapper.findComponent(FlowPhoneCanvas).props('definition'))
    ).toBe(original);
    await toggleTry(wrapper);
    expect(wrapper.get('#flow-preview-nombre').element.value).toBe('');
    await wrapper.get('#flow-preview-nombre').setValue('Local only');
    await wrapper.get('form').trigger('submit');
    await wrapper.get('form').trigger('submit');
    expect(wrapper.find('[data-testid="flow-simulator"]').exists()).toBe(false);
    expect(wrapper.findComponent(FlowPhoneCanvas).vm.$.uid).toBe(canvasUid);
    expect(wrapper.get('[data-testid="flow-save-state"]').text()).toBe(
      'WHATSAPP_FLOWS.EDITOR.UNSAVED'
    );
    expect(api.validate).toHaveBeenCalledTimes(calls);
    expect(api.create).not.toHaveBeenCalled();
    expect(api.update).not.toHaveBeenCalled();
    wrapper.unmount();
  });

  it('shows Saved only for a saved snapshot and Unsaved changes until a successful save', async () => {
    const { wrapper, api } = await mountPage();
    const subtitle = () =>
      wrapper.get('[data-testid="flow-save-state"]').text();
    expect(subtitle()).toBe('WHATSAPP_FLOWS.EDITOR.SAVE_STATE');
    await wrapper
      .get('[data-testid="flow-editor-name"] input')
      .setValue('New name');
    expect(subtitle()).toBe('WHATSAPP_FLOWS.EDITOR.UNSAVED');
    expect(wrapper.get('[data-testid="flow-editor-save"]').exists()).toBe(true);
    api.update.mockRejectedValueOnce(new Error('Failed'));
    await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
    await flushPromises();
    expect(subtitle()).toBe('WHATSAPP_FLOWS.EDITOR.UNSAVED');
    await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
    await flushPromises();
    expect(subtitle()).toBe('WHATSAPP_FLOWS.EDITOR.SAVE_STATE');
    wrapper.unmount();
    const fresh = await mountPage(sampleFlow({ id: null }));
    expect(fresh.wrapper.get('[data-testid="flow-save-state"]').text()).toBe(
      'WHATSAPP_FLOWS.EDITOR.UNSAVED'
    );
  });

  it('keeps changes made while saving dirty and sends an immutable payload', async () => {
    const api = makeApi();
    let complete;
    api.update.mockImplementation(
      () =>
        new Promise(resolve => {
          complete = resolve;
        })
    );
    const { wrapper } = await mountPage(sampleFlow(), api);
    await wrapper
      .get('[data-testid="flow-editor-name"] input')
      .setValue('Submitted');
    await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
    await wrapper
      .get('[data-testid="flow-editor-name"] input')
      .setValue('Edited while saving');
    complete({ data: { id: 7 } });
    await flushPromises();
    expect(api.update.mock.calls[0][1].name).toBe('Submitted');
    expect(wrapper.get('[data-testid="flow-save-state"]').text()).toBe(
      'WHATSAPP_FLOWS.EDITOR.UNSAVED'
    );
    const event = new Event('beforeunload', { cancelable: true });
    window.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(true);
    const leave = wrapper.vm.requestLeave();
    await flushPromises();
    await wrapper
      .get('[data-testid="flow-leave-dialog"] [data-testid="stub-confirm"]')
      .trigger('click');
    await expect(leave).resolves.toBe(true);
    wrapper.unmount();
  });

  it('shows saved unpublished changes immediately after saving an edit', async () => {
    const api = makeApi();
    api.publicationStatus = vi.fn().mockResolvedValue({
      data: { unpublished_changes: false, wabas: [], publications: [] },
    });
    api.update.mockResolvedValue({
      data: { id: 7, unpublished_changes: true },
    });
    const { wrapper } = await mountPage(sampleFlow(), api);
    await wrapper
      .get('[data-testid="flow-editor-name"] input')
      .setValue('Updated form');
    api.publicationStatus.mockReturnValue(new Promise(() => {}));
    await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
    await flushPromises();
    await wrapper.get('[data-testid="flow-editor-status"]').trigger('click');
    expect(
      popover(wrapper).find('[data-testid="flow-unpublished-banner"]').exists()
    ).toBe(true);
  });

  it('explains unpublished changes without duplicating the publish action', async () => {
    const api = makeApi();
    api.publicationStatus = vi.fn().mockResolvedValue({
      data: {
        unpublished_changes: true,
        wabas: [{ waba_id: '111', channel_id: 7, phone_number: '+593990001' }],
        publications: [],
      },
    });
    const { wrapper } = await mountPage(
      sampleFlow({ unpublished_changes: true }),
      api
    );
    await wrapper.get('[data-testid="flow-editor-status"]').trigger('click');
    expect(
      popover(wrapper).get('[data-testid="flow-unpublished-banner"]').text()
    ).toContain('UNPUBLISHED_CHANGES_BANNER');
    expect(
      wrapper.find('[data-testid="flow-unpublished-publish"]').exists()
    ).toBe(false);
    expect(wrapper.findAll('[data-testid="flow-publish-open"]')).toHaveLength(
      1
    );
  });

  it('never presents the starting chooser inside an editor', async () => {
    const { wrapper } = await mountPage(sampleFlow({ id: null }));
    expect(wrapper.find('[data-testid="flow-starting"]').exists()).toBe(false);
    expect(canvasBlocks(wrapper)).toHaveLength(2);
  });

  describe('the structure panel', () => {
    it('lists screens and fields at the left and keeps the phone free of editing controls', async () => {
      const { wrapper } = await mountPage();
      expect(tabs(wrapper)).toHaveLength(2);
      expect(tabs(wrapper)[0].text()).toContain('Tus datos');
      expect(wrapper.findAll('[data-testid="flow-field-select"]')).toHaveLength(
        2
      );
      expect(wrapper.find('[data-testid="flow-screen-tabs"]').exists()).toBe(
        false
      );
      const canvas = wrapper.findComponent(FlowPhoneCanvas);
      expect(canvas.find('[data-testid="flow-block-handle"]').exists()).toBe(
        false
      );
      expect(canvas.findAll('button')).toHaveLength(0);
      expect(canvas.findAll('h2')).toHaveLength(1);
    });
    it('selects a screen from the list and adds a new screen there', async () => {
      const { wrapper } = await mountPage();
      await tabs(wrapper)[1].trigger('click');
      expect(tabs(wrapper)[1].attributes('aria-pressed')).toBe('true');
      expect(canvasBlocks(wrapper)[0].text()).toContain('¿Qué necesitas?');
      await wrapper.get('[data-testid="flow-screen-add"]').trigger('click');
      expect(tabs(wrapper)).toHaveLength(2);
      await wrapper
        .get('[data-testid="flow-new-screen-title"] input')
        .setValue('New screen');
      await wrapper
        .get(
          '[data-testid="flow-screen-add-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');
      expect(tabs(wrapper)).toHaveLength(3);
      expect(tabs(wrapper)[2].text()).toContain('New screen');
      expect(tabs(wrapper)[2].attributes('aria-pressed')).toBe('true');
    });
    it('confirms screen removal, preserves the active screen by identity and keeps at least one', async () => {
      const flow = sampleFlow();
      flow.definition.screens.push({
        title: 'Third',
        button: 'Finish',
        blocks: [],
      });
      const { wrapper } = await mountPage(flow);
      await tabs(wrapper)[1].trigger('click');
      await canvasBlocks(wrapper)[0].trigger('click');
      const editorUid = wrapper.findComponent(FlowBlockEditor).vm.$.uid;
      await menuAction(wrapper, 'screen', 0, 'remove');
      expect(tabs(wrapper)).toHaveLength(3);
      await wrapper
        .get(
          '[data-testid="flow-remove-screen-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');
      expect(tabs(wrapper)).toHaveLength(2);
      expect(tabs(wrapper)[0].text()).toContain('Tu cita');
      expect(tabs(wrapper)[0].attributes('aria-pressed')).toBe('true');
      expect(wrapper.findComponent(FlowBlockEditor).vm.$.uid).toBe(editorUid);
      await menuAction(wrapper, 'screen', 1, 'remove');
      await wrapper
        .get(
          '[data-testid="flow-remove-screen-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');
      await wrapper.get('[data-testid="flow-screen-actions"]').trigger('click');
      expect(
        popover(wrapper)
          .get('[data-testid="flow-screen-remove"]')
          .attributes('disabled')
      ).toBeDefined();
      wrapper.unmount();
    });
    it('reorders isolated screen and field lists and supports keyboard movement', async () => {
      const { wrapper } = await mountPage();
      const screens = wrapper.findComponent(
        '[data-testid="flow-screen-draggable"]'
      );
      const fields = wrapper.findComponent(
        '[data-testid="flow-field-draggable"]'
      );
      expect(screens.vm.$attrs.group).toEqual({
        name: 'whatsapp-flow-screens',
        pull: false,
        put: false,
      });
      expect(fields.vm.$attrs.group).toEqual({
        name: 'whatsapp-flow-fields',
        pull: false,
        put: false,
      });
      const [first, second] = screens.props('modelValue');
      screens.vm.$emit('update:modelValue', [second, first]);
      await flushPromises();
      expect(tabs(wrapper)[1].attributes('aria-pressed')).toBe('true');
      await tabs(wrapper)[1].trigger('keydown', {
        key: 'ArrowUp',
        altKey: true,
      });
      expect(tabs(wrapper)[0].text()).toContain('Tus datos');
      expect(
        wrapper.get('[data-testid="flow-structure"] [role="status"]').text()
      ).toContain('ITEM_MOVED');
      await menuAction(wrapper, 'screen', 0, 'down');
      expect(tabs(wrapper)[1].attributes('aria-pressed')).toBe('true');
      await menuAction(wrapper, 'screen', 0, 'rename');
      expect(
        wrapper.get('[data-testid="flow-screen-title"] input').element.value
      ).toBe('Tu cita');
      wrapper.unmount();
    });
    it.each([
      [
        'localized',
        'WHATSAPP_FLOWS.EDITOR.BUTTON_NEXT',
        'WHATSAPP_FLOWS.EDITOR.BUTTON_LAST',
      ],
      ['official template', 'Continuar', 'Enviar'],
    ])(
      'updates %s default buttons after screen changes and preserves custom or empty text',
      async (_source, next, last) => {
        const flow = sampleFlow();
        flow.definition.screens[0].button = next;
        flow.definition.screens[1].button = last;
        flow.definition.screens.splice(
          1,
          0,
          { title: 'Custom', button: 'Book now', blocks: [] },
          { title: 'Empty', button: '', blocks: [] }
        );
        const { wrapper } = await mountPage(flow);
        const draggable = wrapper.findComponent(Draggable);
        const [first, custom, empty, final] = draggable.props('modelValue');
        const buttons = () =>
          wrapper
            .findComponent(FlowPhoneCanvas)
            .props('definition')
            .screens.map(item => item.button);
        const expectedNext = 'WHATSAPP_FLOWS.EDITOR.BUTTON_NEXT';
        const expectedLast = 'WHATSAPP_FLOWS.EDITOR.BUTTON_LAST';

        draggable.vm.$emit('update:modelValue', [final, custom, empty, first]);
        await flushPromises();
        expect(buttons()).toEqual([expectedNext, 'Book now', '', expectedLast]);

        // Moving the selected final screen by keyboard uses the same normalization.
        await tabs(wrapper)[3].trigger('keydown', {
          key: 'ArrowUp',
          altKey: true,
        });
        expect(buttons()).toEqual([expectedNext, 'Book now', expectedNext, '']);
        await tabs(wrapper)[2].trigger('keydown', {
          key: 'ArrowDown',
          altKey: true,
        });
        expect(buttons()).toEqual([expectedNext, 'Book now', '', expectedLast]);

        await wrapper.get('[data-testid="flow-screen-add"]').trigger('click');
        await wrapper
          .get('[data-testid="flow-new-screen-title"] input')
          .setValue('Next screen');
        await wrapper
          .get(
            '[data-testid="flow-screen-add-dialog"] [data-testid="stub-confirm"]'
          )
          .trigger('click');
        expect(buttons()).toEqual([
          expectedNext,
          'Book now',
          '',
          expectedNext,
          expectedLast,
        ]);
        await [
          [expectedNext, 'Book now', '', expectedLast],
          [expectedNext, 'Book now', ''],
          [expectedNext, 'Book now'],
          [expectedLast],
        ].reduce(async (completed, expected) => {
          await completed;
          await menuAction(
            wrapper,
            'screen',
            tabs(wrapper).length - 1,
            'remove'
          );
          await wrapper
            .get(
              '[data-testid="flow-remove-screen-dialog"] [data-testid="stub-confirm"]'
            )
            .trigger('click');
          expect(buttons()).toEqual(expected);
        }, Promise.resolve());
        wrapper.unmount();
      }
    );
  });

  describe('blocks are edited by clicking them on the phone', () => {
    it('shows only the settings of the selected block, not a card per block', async () => {
      const { wrapper } = await mountPage();

      expect(wrapper.find('[data-testid="flow-block"]').exists()).toBe(false);
      expect(wrapper.find('[data-testid="flow-screen-title"]').exists()).toBe(
        true
      );

      await canvasBlocks(wrapper)[1].trigger('click');

      expect(wrapper.findAll('[data-testid="flow-block"]')).toHaveLength(1);
      expect(wrapper.find('[data-testid="flow-form-props"]').exists()).toBe(
        false
      );
      expect(canvasBlocks(wrapper)[1].attributes('data-selected')).toBe('true');
      expect(canvasBlocks(wrapper)[0].attributes('data-selected')).toBe(
        'false'
      );
    });

    it('edits the block from the right column and the phone follows', async () => {
      const { wrapper } = await mountPage();
      await canvasBlocks(wrapper)[0].trigger('click');

      await wrapper
        .get('[data-testid="flow-block-label"] input')
        .setValue('Nombre completo');

      expect(canvasBlocks(wrapper)[0].text()).toContain('Nombre completo');
      await tabs(wrapper)[0].trigger('click');
      expect(wrapper.findComponent(FlowBlockEditor).exists()).toBe(false);
      expect(tabs(wrapper)[0].attributes('aria-pressed')).toBe('true');
      expect(
        wrapper.get('[data-testid="flow-screen-title"] input').element.value
      ).toBe('Tus datos');
    });

    it('adds a block from the left column to the current screen and selects it', async () => {
      const { wrapper } = await mountPage();
      await tabs(wrapper)[1].trigger('click');

      await addField(wrapper, 'short_text');

      expect(canvasBlocks(wrapper)).toHaveLength(3);
      expect(canvasBlocks(wrapper)[2].attributes('data-selected')).toBe('true');
      expect(wrapper.find('[data-testid="flow-block-props"]').exists()).toBe(
        true
      );
    });

    it('shows the searchable grouped catalog with exactly the 13 supported types', async () => {
      const { wrapper } = await mountPage();
      expect(wrapper.findAll('[data-testid^="flow-add-"]')).toHaveLength(0);
      await wrapper.get('[data-testid="flow-field-add"]').trigger('click');
      expect(wrapper.findAll('[data-testid^="flow-add-"]')).toHaveLength(13);
      const groups = wrapper
        .get('[data-testid="flow-palette"]')
        .findAll('h3')
        .map(group => group.text());
      expect(groups).toEqual([
        'WHATSAPP_FLOWS.EDITOR.GROUPS.text',
        'WHATSAPP_FLOWS.EDITOR.GROUPS.answer',
        'WHATSAPP_FLOWS.EDITOR.GROUPS.file',
      ]);
      await wrapper
        .get('[data-testid="flow-catalog-search"] input')
        .setValue('photo');
      expect(wrapper.findAll('[data-testid^="flow-add-"]')).toHaveLength(1);
      expect(wrapper.find('[data-testid="flow-add-photo"]').exists()).toBe(
        true
      );
      await wrapper.get('[data-testid="flow-catalog-close"]').trigger('click');
      expect(wrapper.findAll('[data-testid^="flow-add-"]')).toHaveLength(0);
    });

    it('removes the selected block from the phone', async () => {
      const { wrapper } = await mountPage();
      await canvasBlocks(wrapper)[0].trigger('click');

      await menuAction(wrapper, 'field', 0, 'remove');
      await wrapper
        .get(
          '[data-testid="flow-block-remove-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');

      expect(canvasBlocks(wrapper)).toHaveLength(1);
      expect(wrapper.find('[data-testid="flow-block-props"]').exists()).toBe(
        false
      );
    });

    it('adds fresh catalog fields with independent options and unique answer keys', async () => {
      const { wrapper } = await mountPage();
      await addField(wrapper, 'radio');
      await addField(wrapper, 'radio');
      const added = wrapper
        .findComponent(FlowPhoneCanvas)
        .props('definition')
        .screens[0].blocks.slice(-2);
      expect(added.map(item => item.key)).toEqual(['radio', 'radio_2']);
      expect(added[0].options).not.toBe(added[1].options);
      expect(added[0].options[0]).not.toBe(added[1].options[0]);
      expect(added[0].options.map(option => option.id)).toEqual([
        'opcion_1',
        'opcion_2',
      ]);
      expect(canvasBlocks(wrapper).at(-1).attributes('data-selected')).toBe(
        'true'
      );
      expect(wrapper.get('[data-testid="flow-save-state"]').text()).toBe(
        'WHATSAPP_FLOWS.EDITOR.UNSAVED'
      );
      wrapper.unmount();
    });
    it('preserves the selected inspector when another field is removed and supports cancelling deletion', async () => {
      const { wrapper } = await mountPage();
      await wrapper
        .findAll('[data-testid="flow-field-select"]')[1]
        .trigger('click');
      const uid = wrapper.findComponent(FlowBlockEditor).vm.$.uid;
      await menuAction(wrapper, 'field', 0, 'remove');
      wrapper
        .findComponent('[data-testid="flow-block-remove-dialog"]')
        .vm.$emit('close');
      await flushPromises();
      expect(canvasBlocks(wrapper)).toHaveLength(2);
      await menuAction(wrapper, 'field', 0, 'remove');
      await wrapper
        .get(
          '[data-testid="flow-block-remove-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');
      expect(canvasBlocks(wrapper)).toHaveLength(1);
      expect(canvasBlocks(wrapper)[0].text()).toContain('Correo');
      expect(canvasBlocks(wrapper)[0].attributes('data-selected')).toBe('true');
      expect(wrapper.findComponent(FlowBlockEditor).vm.$.uid).toBe(uid);
      wrapper.unmount();
    });

    it('keeps the selected inspector and its uncommitted key when blocks are dragged', async () => {
      const { wrapper } = await mountPage();
      await canvasBlocks(wrapper)[1].trigger('click');
      const editor = wrapper.findComponent(FlowBlockEditor);
      const label = wrapper.get(
        '[data-testid="flow-block-label"] input'
      ).element;
      await wrapper
        .get('[data-testid="flow-block-key"] input')
        .setValue('email_address');
      const canvas = wrapper.findComponent(FlowPhoneCanvas);
      const [first, second] = canvas.props('definition').screens[0].blocks;
      wrapper
        .findComponent('[data-testid="flow-field-draggable"]')
        .vm.$emit('update:modelValue', [second, first]);
      await flushPromises();
      expect(canvasBlocks(wrapper)[0].attributes('data-selected')).toBe('true');
      const activeEditor = wrapper.findComponent(FlowBlockEditor);
      expect(activeEditor.vm.$.uid).toBe(editor.vm.$.uid);
      expect(
        wrapper.get('[data-testid="flow-block-label"] input').element
      ).toBe(label);
      expect(
        wrapper.get('[data-testid="flow-block-key"] input').element.value
      ).toBe('email_address');
      await wrapper.get('[data-testid="flow-block-key"] input').trigger('blur');
      await wrapper
        .get('[data-testid="flow-block-label"] input')
        .setValue('Your email');
      expect(
        wrapper.get('[data-testid="flow-block-label"] input').element
      ).toBe(label);
      expect(
        canvas.props('definition').screens[0].blocks.map(item => item.key)
      ).toEqual(['email_address', 'nombre']);
      wrapper.unmount();
    });

    it('preserves condition references after dragging and displays their ordering error', async () => {
      const { wrapper, api } = await mountPage();
      await tabs(wrapper)[1].trigger('click');
      await canvasBlocks(wrapper)[1].trigger('click');
      const canvas = wrapper.findComponent(FlowPhoneCanvas);
      const [question, dependent] =
        canvas.props('definition').screens[1].blocks;
      api.validate.mockResolvedValue({
        data: {
          errors: [
            {
              code: 'condition_not_earlier',
              path: 'screens.1.blocks.0.visible_when',
              details: {},
            },
          ],
          flow_json: null,
        },
      });
      wrapper
        .findComponent('[data-testid="flow-field-draggable"]')
        .vm.$emit('update:modelValue', [dependent, question]);
      await flushPromises();
      expect(
        canvas.props('definition').screens[1].blocks[0].visible_when
      ).toEqual({ key: 'necesitas', op: 'equals', value: 'otro' });
      expect(question.options.map(option => option.id)).toEqual([
        'consulta',
        'otro',
      ]);
      await vi.waitFor(
        () =>
          expect(
            wrapper.get('[data-testid="flow-block-errors"]').text()
          ).toContain('condition_not_earlier'),
        { timeout: 2000 }
      );
      expect(
        wrapper
          .get('[data-testid="flow-condition-settings"]')
          .attributes('open')
      ).toBeDefined();
      wrapper.unmount();
    });

    it('moves the selected block down', async () => {
      const { wrapper } = await mountPage();
      await canvasBlocks(wrapper)[0].trigger('click');

      await menuAction(wrapper, 'field', 0, 'down');

      expect(canvasBlocks(wrapper)[1].text()).toContain('Nombre');
      expect(canvasBlocks(wrapper)[1].attributes('data-selected')).toBe('true');
    });

    it('leaves the block unselected when changing screens', async () => {
      const { wrapper } = await mountPage();
      await canvasBlocks(wrapper)[0].trigger('click');

      await tabs(wrapper)[1].trigger('click');

      expect(wrapper.find('[data-testid="flow-block-props"]').exists()).toBe(
        false
      );
    });
  });

  describe('the condition of a field', () => {
    it('shows on the phone as a chip and in "Mostrar este campo" when the block is selected', async () => {
      const { wrapper } = await mountPage();
      await tabs(wrapper)[1].trigger('click');
      expect(
        wrapper
          .findComponent(FlowPhoneCanvas)
          .find('[data-testid="flow-canvas-cond"]')
          .exists()
      ).toBe(false);
      expect(
        wrapper
          .findAll('[data-testid="flow-field-select"]')[1]
          .find('[aria-label="WHATSAPP_FLOWS.EDITOR.HAS_CONDITION"]')
          .exists()
      ).toBe(true);

      await canvasBlocks(wrapper)[1].trigger('click');

      expect(
        wrapper.findComponent('[data-testid="flow-show"]').props('modelValue')
      ).toBe('necesitas');
    });
  });

  describe('header', () => {
    it('keeps Save visible, groups secondary actions and uses a compact category multiselect', async () => {
      const { wrapper } = await mountPage();

      expect(wrapper.find('[data-testid="flow-json-toggle"]').exists()).toBe(
        false
      );
      expect(
        wrapper.get('[data-testid="flow-editor-name"] input').element.value
      ).toBe('Datos');
      expect(wrapper.find('[data-testid="flow-editor-status"]').exists()).toBe(
        true
      );
      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      expect(
        popover(wrapper).get('[data-testid="flow-json-toggle"]').text()
      ).toBe('WHATSAPP_FLOWS.EDITOR.SHOW_JSON');
      expect(wrapper.find('[data-testid="flow-json"]').exists()).toBe(false);
      expect(wrapper.find('[data-testid="flow-editor-save"]').exists()).toBe(
        true
      );
      expect(wrapper.find('input[type="checkbox"]').exists()).toBe(false);
      expect(wrapper.findAll('select')).toHaveLength(0);
      expect(
        wrapper
          .findComponent('[data-testid="flow-category-select"]')
          .props('modelValue')
      ).toEqual(['LEAD_GENERATION']);
      expect(wrapper.find('[data-testid="flow-details-open"]').exists()).toBe(
        false
      );
    });

    it('edits the name beside the category in the header', async () => {
      const { wrapper } = await mountPage();

      const ids = [
        'flow-editor-back',
        'flow-editor-name',
        'flow-category-select',
        'flow-editor-status',
        'flow-actions',
        'flow-preview-try',
        'flow-editor-save',
      ];
      const html = wrapper.html();
      const positions = ids.map(id => html.indexOf(`data-testid="${id}"`));
      expect(positions.every(position => position > -1)).toBe(true);
      expect(positions).toEqual([...positions].sort((x, y) => x - y));
    });

    it('opens the JSON Meta will get in a modal, not inside the page', async () => {
      const { wrapper } = await mountPage();
      expect(wrapper.find('[data-testid="flow-json"]').exists()).toBe(false);

      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      await popover(wrapper)
        .get('[data-testid="flow-json-toggle"]')
        .trigger('click');

      expect(wrapper.find('[data-testid="flow-json-toggle"]').exists()).toBe(
        false
      );
      const modal = wrapper.get('[data-testid="flow-json-dialog"]');
      expect(modal.get('[data-testid="flow-json"]').text()).toContain('7.3');
      expect(modal.get('[data-testid="flow-json"]').classes()).toContain(
        'font-mono'
      );
    });

    it('copies the JSON and says "Copiado"', async () => {
      const writeText = vi.fn().mockResolvedValue();
      Object.defineProperty(navigator, 'clipboard', {
        value: { writeText },
        configurable: true,
      });
      const { wrapper } = await mountPage();
      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      await popover(wrapper)
        .get('[data-testid="flow-json-toggle"]')
        .trigger('click');
      const copy = wrapper.get('[data-testid="flow-json-copy"]');
      expect(copy.text()).toBe('WHATSAPP_FLOWS.EDITOR.JSON_COPY');

      await copy.trigger('click');
      await flushPromises();

      expect(writeText).toHaveBeenCalledWith(
        JSON.stringify({ version: '7.3' }, null, 2)
      );
      expect(wrapper.get('[data-testid="flow-json-copy"]').text()).toBe(
        'WHATSAPP_FLOWS.EDITOR.JSON_COPIED'
      );
    });

    it('closes the JSON modal', async () => {
      const { wrapper } = await mountPage();
      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      await popover(wrapper)
        .get('[data-testid="flow-json-toggle"]')
        .trigger('click');

      await wrapper.get('[data-testid="flow-json-close"]').trigger('click');

      expect(wrapper.find('[data-testid="flow-json"]').exists()).toBe(false);
    });

    it('says how many mistakes there are and shows them where they belong', async () => {
      const api = makeApi();
      api.validate.mockResolvedValue({
        data: {
          valid: false,
          errors: [
            {
              code: 'screen_title_required',
              path: 'screens.0.title',
              details: {},
            },
            {
              code: 'label_required',
              path: 'screens.0.blocks.1.label',
              details: {},
            },
          ],
          flow_json: null,
        },
      });
      const { wrapper } = await mountPage(sampleFlow(), api);

      expect(wrapper.find('[data-testid="flow-screen-errors"]').exists()).toBe(
        false
      );
      await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
      await flushPromises();
      expect(wrapper.get('[data-testid="flow-editor-state"]').text()).toContain(
        'ERRORS_COUNT'
      );
      expect(
        wrapper.get('[data-testid="flow-screen-errors"]').text()
      ).toContain('screen_title_required');
      await canvasBlocks(wrapper)[1].trigger('click');
      expect(wrapper.get('[data-testid="flow-block-props"]').text()).toContain(
        'label_required'
      );
    });
  });

  const newFlow = () => ({
    id: null,
    name: '',
    categories: [],
    definition: {
      schema_version: 1,
      screens: [{ title: 'Pantalla 1', button: '', blocks: [] }],
    },
  });
  const nameInput = wrapper =>
    wrapper.get('[data-testid="flow-editor-name"] input');
  const categorySelect = wrapper =>
    wrapper.findComponent('[data-testid="flow-category-select"]');
  const save = async wrapper => {
    await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
    await flushPromises();
  };
  const chooser = wrapper => wrapper.find('[data-testid="flow-starting"]');

  describe('the creation template never reappears', () => {
    it('shows the empty footer honestly while withholding untouched validation summaries', async () => {
      const api = makeApi();
      api.validate.mockResolvedValue({
        data: {
          valid: false,
          flow_json: null,
          errors: [
            { code: 'button_required', path: 'screens.0.button', details: {} },
            { code: 'blocks_required', path: 'screens.0.blocks', details: {} },
          ],
        },
      });
      const { wrapper } = await mountPage(
        {
          ...newFlow(),
          name: 'Empty',
          definition: startingDefinition('blank'),
        },
        api
      );
      expect(wrapper.text()).not.toContain('ERRORS_COUNT');
      expect(
        wrapper.get('[data-testid="flow-canvas-footer"]').text()
      ).toContain('button_required');
      expect(wrapper.text()).not.toContain('blocks_required');
      await wrapper
        .get('[data-testid="flow-screen-button"] input')
        .setValue(' ');
      expect(wrapper.text()).toContain('button_required');
      expect(wrapper.text()).not.toContain('blocks_required');
      await save(wrapper);
      expect(wrapper.text()).toContain('blocks_required');
    });
    it('keeps a truly empty screen without a chooser', async () => {
      const { wrapper } = await mountPage({
        ...newFlow(),
        definition: startingDefinition('blank'),
      });
      expect(chooser(wrapper).exists()).toBe(false);
      expect(tabs(wrapper)).toHaveLength(1);
      expect(canvasBlocks(wrapper)).toHaveLength(0);
      await addField(wrapper, 'heading');
      await menuAction(wrapper, 'field', 0, 'remove');
      await wrapper
        .get(
          '[data-testid="flow-block-remove-dialog"] [data-testid="stub-confirm"]'
        )
        .trigger('click');
      expect(canvasBlocks(wrapper)).toHaveLength(0);
      expect(chooser(wrapper).exists()).toBe(false);
    });
    it('loads the selected template directly', async () => {
      const { wrapper } = await mountPage({
        ...newFlow(),
        definition: startingDefinition('survey'),
      });
      expect(chooser(wrapper).exists()).toBe(false);
      expect(tabs(wrapper).length).toBeGreaterThan(1);
      expect(canvasBlocks(wrapper).length).toBeGreaterThan(0);
    });
  });

  describe('saving', () => {
    it('requires a name on save without requiring a category or another template choice', async () => {
      const { wrapper, api } = await mountPage(newFlow());
      expect(wrapper.find('[data-testid="flow-starting-error"]').exists()).toBe(
        false
      );

      await save(wrapper);

      expect(api.create).not.toHaveBeenCalled();
      const text = wrapper.get('[data-testid="flow-builder"]').text();
      expect(text).toContain('WHATSAPP_FLOWS.EDITOR.NAME_REQUIRED');
      expect(text).not.toContain('WHATSAPP_FLOWS.EDITOR.CATEGORY_REQUIRED');
      expect(wrapper.find('[data-testid="flow-starting-error"]').exists()).toBe(
        false
      );
      expect(
        wrapper.get('[data-testid="flow-editor-save"]').attributes('disabled')
      ).toBeUndefined();
    });

    it('clears each mark once that field is filled', async () => {
      const { wrapper } = await mountPage(newFlow());
      await save(wrapper);

      await nameInput(wrapper).setValue('Datos');
      categorySelect(wrapper).vm.$emit('update:modelValue', ['SURVEY']);
      await wrapper.vm.$nextTick();

      const text = wrapper.get('[data-testid="flow-builder"]').text();
      expect(text).not.toContain('NAME_REQUIRED');
      expect(text).not.toContain('CATEGORY_REQUIRED');
      expect(text).not.toContain('START_REQUIRED');
    });

    it('saves a new flow with its name, [category] and definition, then updates it', async () => {
      const { wrapper, api } = await mountPage({
        ...newFlow(),
        definition: startingDefinition('survey'),
      });
      await nameInput(wrapper).setValue('Datos');
      categorySelect(wrapper).vm.$emit('update:modelValue', [
        'LEAD_GENERATION',
      ]);
      await wrapper.vm.$nextTick();

      await save(wrapper);

      const [payload] = api.create.mock.calls[0];
      expect(payload).toMatchObject({
        name: 'Datos',
        categories: ['LEAD_GENERATION'],
      });
      expect(payload.definition.screens.length).toBeGreaterThan(1);
      expect(wrapper.emitted('saved')[0][0]).toMatchObject({ id: 9 });

      await nameInput(wrapper).setValue('Datos 2');
      await save(wrapper);

      expect(api.update).toHaveBeenCalledWith(
        9,
        expect.objectContaining({ name: 'Datos 2' })
      );
    });

    it('saves a saved flow without changes (the button is never disabled for that)', async () => {
      const { wrapper, api } = await mountPage();

      await save(wrapper);

      expect(api.update).toHaveBeenCalledWith(7, expect.any(Object));
    });

    it('defaults an empty category array to OTHER on save', async () => {
      const { wrapper, api } = await mountPage(sampleFlow({ categories: [] }));

      await save(wrapper);

      expect(api.update).toHaveBeenCalledWith(
        7,
        expect.objectContaining({ categories: ['OTHER'] })
      );
    });

    it('edits multiple categories and exports the chosen array unchanged', async () => {
      const { wrapper, api } = await mountPage(
        sampleFlow({ categories: ['LEAD_GENERATION', 'SURVEY', 'OTHER'] })
      );
      expect(categorySelect(wrapper).props('modelValue')).toEqual([
        'LEAD_GENERATION',
        'SURVEY',
        'OTHER',
      ]);

      categorySelect(wrapper).vm.$emit('update:modelValue', [
        'SURVEY',
        'OTHER',
      ]);
      await wrapper.vm.$nextTick();
      await save(wrapper);

      expect(api.update.mock.calls[0][1].categories).toEqual([
        'SURVEY',
        'OTHER',
      ]);
    });

    it('goes back', async () => {
      const { wrapper } = await mountPage();

      await wrapper.get('[data-testid="flow-editor-back"]').trigger('click');

      expect(wrapper.emitted('back')).toHaveLength(1);
    });
  });

  describe('publishing to Meta and testing', () => {
    const waba = { waba_id: '111', channel_id: 7, phone_number: '+593990001' };
    const metaApi = (publications = []) => ({
      ...makeApi(),
      publicationStatus: vi.fn().mockResolvedValue({
        data: { flow_id: 9, wabas: [waba], publications },
      }),
      publish: vi.fn().mockResolvedValue({ data: {} }),
      retryPublication: vi.fn().mockResolvedValue({ data: {} }),
      test: vi.fn().mockResolvedValue({ data: { success: true } }),
    });
    const saved = () => sampleFlow({ id: 9 });

    it('shows no Publicar, Probar or status for an account without a Cloud channel', async () => {
      const api = metaApi();
      api.publicationStatus.mockResolvedValue({
        data: { flow_id: 9, wabas: [], publications: [] },
      });
      const { wrapper } = await mountPage(saved(), api);

      expect(wrapper.find('[data-testid="flow-publish-open"]').exists()).toBe(
        false
      );
      expect(wrapper.find('[data-testid="flow-test-open"]').exists()).toBe(
        false
      );
      expect(wrapper.find('[data-testid="flow-meta-status"]').exists()).toBe(
        false
      );
    });

    it('shows the Meta status per WABA in the editor', async () => {
      const { wrapper } = await mountPage(
        saved(),
        metaApi([{ waba_id: '111', status: 'published', meta_flow_id: 'm1' }])
      );

      await wrapper.get('[data-testid="flow-editor-status"]').trigger('click');
      const badge = popover(wrapper).get('[data-testid="flow-meta-badge"]');
      expect(badge.attributes('data-state')).toBe('published');
    });

    it('surfaces a failed publication in the compact status chip', async () => {
      const { wrapper } = await mountPage(
        saved(),
        metaApi([
          {
            waba_id: '111',
            status: 'draft',
            validation_errors: [{ message: 'Fix a field' }],
          },
        ])
      );
      expect(wrapper.findAllComponents({ name: 'InfoChip' })[0].text()).toBe(
        'WHATSAPP_FLOWS.META.STATE.error'
      );
      expect(wrapper.find('[data-testid="flow-meta-errors"]').exists()).toBe(
        false
      );
      await wrapper.get('[data-testid="flow-editor-status"]').trigger('click');
      expect(
        popover(wrapper).get('[data-testid="flow-meta-errors"]').text()
      ).toContain('Fix a field');
    });

    it('does not offer Publicar or Probar until the flow is saved and has no mistakes', async () => {
      const { wrapper, api } = await mountPage(
        sampleFlow({ id: null }),
        metaApi()
      );
      // a new flow has no WABAs to show until it is saved
      expect(api.publicationStatus).not.toHaveBeenCalled();

      await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
      await flushPromises();
      const publish = () => wrapper.get('[data-testid="flow-publish-open"]');
      expect(publish().attributes('disabled')).toBeUndefined();

      await wrapper
        .get('[data-testid="flow-editor-name"] input')
        .setValue('Otro');
      expect(publish().attributes('disabled')).toBeDefined();
      // the tooltip says why: save first
      expect(publish().attributes('title')).toBe(
        'WHATSAPP_FLOWS.META.SAVE_FIRST'
      );
      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      expect(
        popover(wrapper)
          .get('[data-testid="flow-test-open"]')
          .attributes('disabled')
      ).toBeDefined();

      // saving brings it back
      await wrapper.get('[data-testid="flow-editor-save"]').trigger('click');
      await flushPromises();
      expect(publish().attributes('disabled')).toBeUndefined();
      expect(publish().attributes('title')).toBeFalsy();
    });

    it('blocks Publicar with a tooltip while the flow has mistakes of its own', async () => {
      const api = metaApi();
      api.validate.mockResolvedValue({
        data: {
          valid: false,
          errors: [{ code: 'form_empty' }],
          flow_json: null,
        },
      });
      const { wrapper } = await mountPage(saved(), api);

      const publish = wrapper.get('[data-testid="flow-publish-open"]');
      expect(publish.attributes('disabled')).toBeDefined();
      expect(publish.attributes('title')).toBe('WHATSAPP_FLOWS.META.FIX_FIRST');
    });

    it('asks, then publishes and shows the result without leaving the page', async () => {
      const { wrapper, api } = await mountPage(saved(), metaApi());

      await wrapper.get('[data-testid="flow-publish-open"]').trigger('click');
      await flushPromises();
      expect(api.publish).not.toHaveBeenCalled();
      await wrapper
        .get('[data-testid="flow-publish-confirm-button"]')
        .trigger('click');
      await flushPromises();

      expect(api.publish).toHaveBeenCalledWith(9);
      expect(
        wrapper.find('[data-testid="flow-publish-progress"]').exists()
      ).toBe(true);
    });

    it('retries a WABA that failed', async () => {
      const { wrapper, api } = await mountPage(
        saved(),
        metaApi([
          {
            waba_id: '111',
            status: 'draft',
            validation_errors: [{ error: 'X', message: 'bad value' }],
          },
        ])
      );

      await wrapper.get('[data-testid="flow-editor-status"]').trigger('click');
      expect(
        popover(wrapper).get('[data-testid="flow-meta-errors"]').text()
      ).toContain('bad value');
      await popover(wrapper)
        .get('[data-testid="flow-meta-retry"]')
        .trigger('click');
      await flushPromises();

      expect(api.retryPublication).toHaveBeenCalledWith(9, '111');
    });

    it('sends a test through the chosen channel to the number', async () => {
      const { wrapper, api } = await mountPage(saved(), metaApi());

      await wrapper.get('[data-testid="flow-actions"]').trigger('click');
      await popover(wrapper)
        .get('[data-testid="flow-test-open"]')
        .trigger('click');
      await flushPromises();
      await wrapper
        .get('[data-testid="flow-test-number"] input')
        .setValue('593991234567');
      await wrapper.get('[data-testid="flow-test-send"]').trigger('click');
      await flushPromises();

      expect(api.test).toHaveBeenCalledWith(9, {
        channelId: 7,
        phoneNumber: '593991234567',
      });
      expect(wrapper.find('[data-testid="flow-test-success"]').exists()).toBe(
        true
      );
    });
  });
});
