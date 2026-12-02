import { ref, nextTick } from 'vue';
import { mount, enableAutoUnmount } from '@vue/test-utils';
import CopilotLauncher from './CopilotLauncher.vue';

enableAutoUnmount(afterEach);

const testState = vi.hoisted(() => ({
  uiSettings: null,
  showAskBar: null,
  enabled: null,
  route: null,
}));

vi.mock('vue-router', () => ({ useRoute: () => testState.route }));
vi.mock('dashboard/composables/useCopilotAskBar', () => ({
  useCopilotAskBar: () => ({ showAskBar: testState.showAskBar }),
}));

vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref: createRef } = await import('vue');
  const uiSettings = createRef({
    is_copilot_panel_open: false,
    is_contact_sidebar_open: false,
  });
  testState.uiSettings = uiSettings;

  return {
    useUISettings: () => ({
      uiSettings,
      updateUISettings: settings => Object.assign(uiSettings.value, settings),
    }),
  };
});

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: key =>
    ref(key === 'accounts/isFeatureEnabledonAccount' ? () => true : 1),
}));

vi.mock('dashboard/composables/useCopilotEntryPoints', async () => {
  const { computed: createComputed } = await import('vue');
  return {
    useCopilotEntryPoints: () => ({
      showCopilotLauncher: createComputed(() => testState.enabled.value),
    }),
  };
});

describe('CopilotLauncher', () => {
  beforeEach(() => {
    testState.route = { name: 'home' };
    testState.showAskBar = ref(false);
    testState.enabled = ref(true);
    testState.uiSettings.value = {
      is_copilot_panel_open: false,
      is_contact_sidebar_open: false,
    };
  });

  it('opens the panel and hides until it is closed from the header', async () => {
    const wrapper = mount(CopilotLauncher, {
      global: {
        stubs: {
          Transition: true,
          Button: {
            emits: ['click'],
            template:
              '<button aria-label="Open Copilot" @click="$emit(\'click\')"><slot name="icon" /></button>',
          },
          ButtonGroup: { template: '<div><slot /></div>' },
        },
      },
    });

    await wrapper.get('#copilot-launcher-button').trigger('click');
    await nextTick();

    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(true);
    expect(wrapper.find('button').exists()).toBe(false);
    testState.uiSettings.value.is_copilot_panel_open = false;
    await nextTick();
    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(false);
    expect(wrapper.find('i').classes()).toContain('i-woot-captain');
  });

  it('opens above the contact panel without changing its state', async () => {
    testState.uiSettings.value.is_contact_sidebar_open = true;
    const wrapper = mount(CopilotLauncher, {
      global: {
        stubs: {
          Transition: true,
          Button: {
            emits: ['click'],
            template:
              '<button aria-label="Open Copilot" @click="$emit(\'click\')"><slot name="icon" /></button>',
          },
          ButtonGroup: { template: '<div><slot /></div>' },
        },
      },
    });

    const launcher = wrapper
      .get('#copilot-launcher-button')
      .element.closest('.fixed');
    await wrapper.get('#copilot-launcher-button').trigger('click');

    expect(testState.uiSettings.value).toMatchObject({
      is_copilot_panel_open: true,
      is_contact_sidebar_open: true,
    });
    testState.uiSettings.value.is_copilot_panel_open = false;
    await nextTick();
    expect(testState.uiSettings.value).toMatchObject({
      is_copilot_panel_open: false,
      is_contact_sidebar_open: true,
    });
    expect(launcher.classList).toContain(
      'bottom-[calc(env(safe-area-inset-bottom)+1rem)]'
    );
    expect(launcher.classList).toContain('ltr:right-4');
  });

  it('ignores the obsolete unread count and dismisses the upstream nudge on open', async () => {
    testState.uiSettings.value.copilot_unread_count = 2;
    testState.uiSettings.value.is_copilot_panel_open = true;
    const wrapper = mount(CopilotLauncher, {
      global: {
        stubs: {
          Transition: true,
          Button: {
            emits: ['click'],
            template:
              '<button aria-label="Open Copilot" @click="$emit(\'click\')"><slot name="icon" /></button>',
          },
          ButtonGroup: { template: '<div><slot /></div>' },
        },
      },
    });

    expect(wrapper.find('button').exists()).toBe(false);
    testState.uiSettings.value.is_copilot_panel_open = false;
    await nextTick();

    expect(testState.uiSettings.value.is_copilot_panel_open).toBe(false);
    expect(wrapper.find('[aria-live="polite"]').exists()).toBe(false);
    expect(wrapper.find('[data-test-id="copilot-dot"]').exists()).toBe(true);
    expect(wrapper.get('button').attributes('aria-expanded')).toBe('false');
    expect(wrapper.get('button').attributes('aria-controls')).toBe(
      'copilot-panel'
    );
    await wrapper.get('button').trigger('click');
    expect(testState.uiSettings.value.copilot_dot_dismissed).toBe(true);
    testState.uiSettings.value.is_copilot_panel_open = false;
    await nextTick();
    expect(wrapper.find('[data-test-id="copilot-dot"]').exists()).toBe(false);
    expect(wrapper.find('[aria-live="polite"]').exists()).toBe(false);
  });
  it.each(['gate', 'askBar', 'page'])(
    'keeps the existing %s visibility gate',
    gate => {
      if (gate === 'gate') testState.enabled.value = false;
      if (gate === 'askBar') testState.showAskBar.value = true;
      if (gate === 'page') testState.route.name = 'copilot_index';
      const wrapper = mount(CopilotLauncher);
      expect(wrapper.find('#copilot-launcher-button').exists()).toBe(false);
    }
  );
});
