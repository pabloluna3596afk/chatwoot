import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import SidebarProfileMenu from '../SidebarProfileMenu.vue';

describe('SidebarProfileMenu help center', () => {
  let wrapper;
  const helpCenterURL = 'https://help.example.com/hc/help-center/es_EC';

  afterEach(() => wrapper?.unmount());

  it.each([
    { branded: false, collapsed: false },
    { branded: true, collapsed: false },
    { branded: false, collapsed: true },
    { branded: true, collapsed: true },
  ])(
    'opens the help center in a new tab (%o)',
    async ({ branded, collapsed }) => {
      const store = createStore({
        getters: {
          getCurrentUser: () => ({
            available_name: 'Agent',
            email: 'agent@test.com',
          }),
          getCurrentUserAvailability: () => 'online',
          getCurrentAccountId: () => 1,
          'accounts/isFeatureEnabledonAccount': () => () => false,
          'globalConfig/get': () => ({ helpCenterURL }),
          'globalConfig/isACustomBrandedInstance': () => branded,
        },
      });
      wrapper = mount(SidebarProfileMenu, {
        props: { isCollapsed: collapsed },
        global: {
          plugins: [store],
          stubs: {
            SidebarProfileMenuStatus: true,
            Avatar: true,
            RouterLink: true,
          },
        },
      });

      await wrapper.get('button').trigger('click');
      const link = wrapper.get(`a[href="${helpCenterURL}"]`);
      expect(link.text()).toBe('SIDEBAR_ITEMS.HELP_CENTER');
      expect(link.attributes('target')).toBe('_blank');
      expect(wrapper.text().includes('SIDEBAR_ITEMS.DOCS')).toBe(!branded);
      expect(wrapper.text().includes('SIDEBAR_ITEMS.CHANGELOG')).toBe(!branded);
    }
  );

  it.each([undefined, null, ''])('hides help without a URL (%s)', async url => {
    const store = createStore({
      getters: {
        getCurrentUser: () => ({
          available_name: 'Agent',
          email: 'agent@test.com',
        }),
        getCurrentUserAvailability: () => 'online',
        getCurrentAccountId: () => 1,
        'accounts/isFeatureEnabledonAccount': () => () => false,
        'globalConfig/get': () => ({ helpCenterURL: url }),
        'globalConfig/isACustomBrandedInstance': () => true,
      },
    });
    wrapper = mount(SidebarProfileMenu, {
      global: {
        plugins: [store],
        stubs: {
          SidebarProfileMenuStatus: true,
          Avatar: true,
          RouterLink: true,
        },
      },
    });

    await wrapper.get('button').trigger('click');
    expect(wrapper.text()).not.toContain('SIDEBAR_ITEMS.HELP_CENTER');
  });
});
