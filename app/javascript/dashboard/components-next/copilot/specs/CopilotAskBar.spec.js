import { ref } from 'vue';
import { mount, enableAutoUnmount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import CopilotAskBar from '../CopilotAskBar.vue';

vi.mock('dashboard/composables', () => ({ useTrack: vi.fn() }));
vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ uiSettings: ref({}), updateUISettings: vi.fn() }),
}));
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: name => ref(name === 'getSelectedChat' ? {} : 'agent'),
}));
enableAutoUnmount(afterEach);
describe('CopilotAskBar', () => {
  it('ignores blank questions and sends a typed question once on submit', async () => {
    const emit = vi.spyOn(emitter, 'emit');
    const wrapper = mount(CopilotAskBar);
    await wrapper.get('input').setValue('   ');
    await wrapper.get('form').trigger('submit');
    expect(emit).not.toHaveBeenCalled();
    await wrapper.get('input').setValue('Find urgent conversations');
    await wrapper.get('form').trigger('submit');
    expect(emit).toHaveBeenCalledExactlyOnceWith(
      'copilot_ask',
      'Find urgent conversations'
    );
    expect(wrapper.get('input').element.value).toBe('');
  });
  it('opens history without sending and provides three starter questions', async () => {
    const emit = vi.spyOn(emitter, 'emit');
    const wrapper = mount(CopilotAskBar);
    await wrapper.get('form button[type="button"]').trigger('click');
    expect(emit).toHaveBeenCalledExactlyOnceWith('copilot_open_page');
    emit.mockClear();
    const prompts = wrapper.findAll('button').slice(2);
    expect(prompts).toHaveLength(3);
    await prompts[0].trigger('click');
    expect(emit).toHaveBeenCalledExactlyOnceWith(
      'copilot_ask',
      expect.any(String)
    );
  });
});
