import { computed, ref, reactive } from 'vue';
import { mount, enableAutoUnmount } from '@vue/test-utils';
import { useCopilotAskBar } from '../useCopilotAskBar';

enableAutoUnmount(afterEach);
const state = vi.hoisted(() => ({
  refs: {},
  route: null,
  width: null,
  settings: null,
  enabled: null,
  expanded: null,
}));
vi.mock('vue-router', () => ({ useRoute: () => state.route }));
vi.mock('@vueuse/core', () => ({
  useWindowSize: () => ({ width: state.width }),
}));
vi.mock('dashboard/composables/useConfig', () => ({
  useConfig: () => ({ isEnterprise: true }),
}));
vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({
    uiSettings: state.settings,
    isOnExpandedLayout: state.expanded,
  }),
}));
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: key => state.refs[key],
}));

const setup = () => {
  let result;
  mount({
    setup() {
      result = useCopilotAskBar();
      return () => null;
    },
  });
  return result;
};
beforeEach(() => {
  state.route = reactive({ name: 'home', params: {} });
  state.width = ref(1440);
  state.settings = ref({ is_copilot_panel_open: false });
  state.expanded = ref(false);
  state.enabled = reactive({
    captain_integration: true,
    copilot_ask_bar: true,
  });
  state.refs = {
    getCurrentAccountId: ref(1),
    'accounts/isFeatureEnabledonAccount': computed(
      () => (_accountId, flag) => state.enabled[flag]
    ),
    'captainAssistants/getRecords': ref([{ id: 7 }]),
    'captainAssistants/getUIFlags': ref({ fetchingList: false }),
    'inboxes/getInboxes': ref([{ id: 1 }]),
    'inboxes/getUIFlags': ref({ isFetching: false }),
    getInitialChatListLoadingStatus: ref(false),
  };
});
describe('Copilot ask bar eligibility', () => {
  it('shows only for an eligible empty desktop conversation screen', () => {
    const { showAskBar } = setup();
    expect(showAskBar.value).toBe(true);
    state.route.params.conversationId = '1';
    expect(showAskBar.value).toBe(false);
    state.route.params = {};
    state.route.name = 'contacts_dashboard';
    expect(showAskBar.value).toBe(false);
  });
  it.each(['captain_integration', 'copilot_ask_bar'])(
    'requires %s for both the page and the bar',
    flag => {
      state.enabled[flag] = false;
      const { showAskBar, hasCopilotPage } = setup();
      expect(showAskBar.value).toBe(false);
      expect(hasCopilotPage.value).toBe(false);
    }
  );
  it.each(['captainAssistants/getRecords', 'inboxes/getInboxes'])(
    'keeps the existing empty screen without %s',
    key => {
      state.refs[key].value = [];
      expect(setup().showAskBar.value).toBe(false);
    }
  );
  it('keeps the launcher while loading or when the panel is already open', () => {
    const { showAskBar } = setup();
    state.refs.getInitialChatListLoadingStatus.value = true;
    expect(showAskBar.value).toBe(false);
    state.refs.getInitialChatListLoadingStatus.value = false;
    state.settings.value.is_copilot_panel_open = true;
    expect(showAskBar.value).toBe(false);
  });
  it('preserves the current mobile layout', () => {
    state.width.value = 390;
    const { showAskBar, hasCopilotPage } = setup();
    expect(showAskBar.value).toBe(false);
    expect(hasCopilotPage.value).toBe(true);
  });
  it('keeps the launcher when the expanded layout hides the empty conversation pane', () => {
    state.expanded.value = true;
    const { showAskBar, hasCopilotPage } = setup();
    expect(showAskBar.value).toBe(false);
    expect(hasCopilotPage.value).toBe(true);
  });
});
