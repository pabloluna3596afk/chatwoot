import { ref } from 'vue';
import { useStore, useStoreGetters } from 'dashboard/composables/store';
import { useConversationStatusActions } from '../useConversationStatusActions';

vi.mock('dashboard/composables/store');
vi.mock('dashboard/composables');
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('dashboard/composables/useBusinessRulesStatusGuard', () => ({
  useBusinessRulesStatusGuard: () => ({ checkStatusChange: vi.fn() }),
}));
vi.mock('dashboard/composables/useFormatBusinessRuleError', () => ({
  useFormatBusinessRuleError: () => vi.fn(),
}));

describe('status attribute patches', () => {
  it.each([false, true])(
    'sends only edits when openSnoozeAfter=%s',
    async openSnoozeAfter => {
      const dispatch = vi.fn().mockResolvedValue(undefined);
      useStore.mockReturnValue({ dispatch });
      useStoreGetters.mockReturnValue({
        getSelectedChat: ref({
          id: 42,
          custom_attributes: { history: 'stale' },
          meta: { sender: { id: 7, custom_attributes: { history: 'stale' } } },
        }),
      });
      const { handleResolveWithAttributes } = useConversationStatusActions();
      await handleResolveWithAttributes({
        attributes: { priority: 'high' },
        contactAttributes: { day: '2026-12-02' },
        context: { status: 'resolved', openSnoozeAfter },
      });
      expect(dispatch).toHaveBeenNthCalledWith(1, 'contacts/update', {
        id: 7,
        customAttributes: { day: '2026-12-02' },
      });
      expect(dispatch).toHaveBeenNthCalledWith(
        2,
        openSnoozeAfter ? 'updateCustomAttributes' : 'toggleStatus',
        expect.objectContaining({
          conversationId: 42,
          customAttributes: { priority: 'high' },
        })
      );
    }
  );
});
