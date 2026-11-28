import { mount } from '@vue/test-utils';
import { REPLY_EDITOR_MODES } from './constants';
import CopilotMenuBar from './CopilotMenuBar.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import { useMapGetter } from 'dashboard/composables/store';

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: vi.fn(),
}));

describe('CopilotMenuBar', () => {
  it('keeps its selection anchor when a menu click clears the selection', async () => {
    const wrapper = mount(CopilotMenuBar, {
      props: { hasSelection: true, isEditorMenuPopover: true },
    });

    await wrapper.setProps({ hasSelection: false });

    expect(wrapper.classes()).toContain('selection-menu');
    wrapper.unmount();
  });

  it('keeps an unanchored menu unanchored when the selection changes', async () => {
    const wrapper = mount(CopilotMenuBar, {
      props: { hasSelection: false, isEditorMenuPopover: true },
    });

    await wrapper.setProps({ hasSelection: true });

    expect(wrapper.classes()).not.toContain('selection-menu');
    wrapper.unmount();
  });

  beforeEach(() => {
    useMapGetter.mockReturnValue({ value: REPLY_EDITOR_MODES.REPLY });
  });

  it('keeps visibility and disabled state stable across the plan and editor matrix', () => {
    const testCases = [false, true].flatMap(captainTasksEnabled =>
      [false, true].flatMap(latestMessageIncoming =>
        [REPLY_EDITOR_MODES.REPLY, REPLY_EDITOR_MODES.NOTE].flatMap(mode =>
          [false, true].map(hasContent => ({
            captainTasksEnabled,
            latestMessageIncoming,
            mode,
            hasContent,
          }))
        )
      )
    );

    testCases.forEach(
      ({ captainTasksEnabled, latestMessageIncoming, mode, hasContent }) => {
        useMapGetter.mockReturnValue({ value: mode });
        let disabledReason = '';
        if (!captainTasksEnabled) disabledReason = 'plan';
        if (!disabledReason && !latestMessageIncoming) {
          disabledReason = 'incoming';
        }
        const wrapper = mount(CopilotMenuBar, {
          props: {
            conversationId: 12,
            captainTasksEnabled,
            hasContent,
            replySuggestionDisabledReason: disabledReason,
          },
          global: {
            mocks: { $t: key => key },
            stubs: {
              DropdownBody: { template: '<div><slot /></div>' },
            },
          },
        });
        const suggestion = wrapper
          .findAllComponents(Button)
          .find(button =>
            button.props('label')?.includes('REPLY_OPTIONS.SUGGESTION')
          );

        if (mode === REPLY_EDITOR_MODES.NOTE) {
          expect(suggestion).toBeUndefined();
        } else {
          expect(suggestion).toBeDefined();
          expect(suggestion.element.disabled).toBe(!!disabledReason);
          if (disabledReason) {
            expect(wrapper.text()).toContain(
              `SUGGESTION_${disabledReason.toUpperCase()}_REQUIRED`
            );
          }
        }
        wrapper.unmount();
      }
    );
  });

  it('shows the quota reset date when internal actions are exhausted', () => {
    useMapGetter.mockReturnValue({ value: REPLY_EDITOR_MODES.REPLY });
    const wrapper = mount(CopilotMenuBar, {
      props: {
        conversationId: 12,
        captainTasksEnabled: true,
        replySuggestionDisabledReason: 'limit',
        quotaResetDate: 'Nov 1, 2026',
      },
      global: {
        mocks: { $t: key => key },
        stubs: { DropdownBody: { template: '<div><slot /></div>' } },
      },
    });
    const suggestion = wrapper
      .findAllComponents(Button)
      .find(button =>
        button.props('label')?.includes('REPLY_OPTIONS.SUGGESTION')
      );

    expect(suggestion.element.disabled).toBe(true);
    expect(suggestion.attributes('title')).toContain(
      'SUGGESTION_LIMIT_REACHED'
    );
  });

  it.each([
    'AI writing actions are not included in your plan.',
    'Your AI action quota resets on Nov 1.',
    'The AI provider could not complete this request. Please try again.',
  ])('displays the task error message: %s', taskErrorMessage => {
    useMapGetter.mockReturnValue({ value: REPLY_EDITOR_MODES.REPLY });
    const wrapper = mount(CopilotMenuBar, {
      props: { conversationId: 12, taskErrorMessage },
      global: {
        mocks: { $t: key => key },
        stubs: { DropdownBody: { template: '<div><slot /></div>' } },
      },
    });

    expect(wrapper.get('[role="alert"]').text()).toBe(taskErrorMessage);
  });
});
