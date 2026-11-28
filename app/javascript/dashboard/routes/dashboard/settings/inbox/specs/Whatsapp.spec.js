import { shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { useAccount } from 'dashboard/composables/useAccount';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import Whatsapp from '../channels/Whatsapp.vue';
import WhatsappEmbeddedSignup from '../channels/WhatsappEmbeddedSignup.vue';
import WhatsappManualSetup from '../channels/WhatsappManualSetup.vue';

vi.mock('vue-router');
vi.mock('dashboard/composables/useAccount');

describe('WhatsApp inbox setup', () => {
  const push = vi.fn();

  const mountSetup = ({
    quickSetupEnabled,
    cloud = true,
    metaDisabled = false,
    query = { provider: 'whatsapp' },
  }) => {
    useRoute.mockReturnValue({ name: 'whatsapp', params: {}, query });
    useAccount.mockReturnValue({
      isOnChatwootCloud: ref(cloud),
      isMetaInboxCreationDisabled: ref(metaDisabled),
      isCloudFeatureEnabled: flag =>
        flag === FEATURE_FLAGS.WHATSAPP_EMBEDDED_SIGNUP_FLOW &&
        quickSetupEnabled,
    });

    return shallowMount(Whatsapp);
  };

  beforeEach(() => {
    vi.stubGlobal('chatwootConfig', { whatsappAppId: 'test-app' });
    useRouter.mockReturnValue({ push });
    push.mockClear();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it('shows Quick setup directly to accounts with the flag', () => {
    const wrapper = mountSetup({ quickSetupEnabled: true });

    expect(wrapper.findComponent(WhatsappEmbeddedSignup).exists()).toBe(true);
  });

  it('keeps Quick setup available on self-hosted installations', () => {
    const wrapper = mountSetup({ quickSetupEnabled: false, cloud: false });

    expect(wrapper.findComponent(WhatsappEmbeddedSignup).exists()).toBe(true);
  });

  it.each([undefined, 'none'])(
    'uses manual setup without a valid app ID (%s)',
    appId => {
      vi.stubGlobal('chatwootConfig', { whatsappAppId: appId });
      const wrapper = mountSetup({ quickSetupEnabled: true });

      expect(wrapper.findComponent(WhatsappManualSetup).exists()).toBe(true);
      expect(wrapper.findComponent(WhatsappEmbeddedSignup).exists()).toBe(
        false
      );
    }
  );

  it('routes restricted installations to manual setup', () => {
    const wrapper = mountSetup({
      quickSetupEnabled: true,
      metaDisabled: true,
      query: {},
    });
    const cloudProvider = wrapper.findComponent({ name: 'ChannelSelector' });

    expect(cloudProvider.props('description')).toBe(
      'INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.WHATSAPP_CLOUD_MANUAL_SETUP_DESC'
    );
    cloudProvider.vm.$emit('click');
    expect(push).toHaveBeenCalledWith({
      name: 'whatsapp',
      params: {},
      query: { provider: 'whatsapp_manual' },
    });
  });

  it('disables signup on existing direct links when Meta inbox creation is restricted', () => {
    const wrapper = mountSetup({ quickSetupEnabled: true, metaDisabled: true });
    const signup = wrapper.findComponent(WhatsappEmbeddedSignup);

    expect(signup.props('isDisabled')).toBe(true);
    expect(signup.props('showRestrictionAlert')).toBe(true);
  });

  it('shows manual setup without offering an access request when the flag is off', () => {
    const wrapper = mountSetup({ quickSetupEnabled: false });

    expect(wrapper.findComponent(WhatsappManualSetup).exists()).toBe(true);
    expect(wrapper.findComponent(WhatsappEmbeddedSignup).exists()).toBe(false);
    expect(
      wrapper.findComponent({ name: 'WhatsappAccessRequestDialog' }).exists()
    ).toBe(false);
  });

  it('describes the available setup and routes accounts without the flag to manual setup', () => {
    const wrapper = mountSetup({ quickSetupEnabled: false, query: {} });
    const cloudProvider = wrapper.findComponent({ name: 'ChannelSelector' });

    expect(cloudProvider.props('description')).toBe(
      'INBOX_MGMT.ADD.WHATSAPP.PROVIDERS.WHATSAPP_CLOUD_MANUAL_SETUP_DESC'
    );
    cloudProvider.vm.$emit('click');
    expect(push).toHaveBeenCalledWith({
      name: 'whatsapp',
      params: {},
      query: { provider: 'whatsapp_manual' },
    });
  });
});
