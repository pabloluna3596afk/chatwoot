import { computed, shallowRef } from 'vue';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useDarkMode } from 'dashboard/composables/useDarkMode';
import { useAlert } from 'dashboard/composables';
import { useI18n } from 'vue-i18n';
import {
  CHAT_CANVAS_IDS,
  CHAT_CANVAS_THEMES,
  DEFAULT_CHAT_CANVAS,
  resolveChatCanvasId,
} from 'dashboard/helper/chatSkin';

const i18nKeyPrefix = 'PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS';

export function useChatCanvas() {
  const { uiSettings, updateUISettings } = useUISettings();
  const { t } = useI18n();
  const { isDark } = useDarkMode();
  const isSavingCanvas = shallowRef(false);

  const currentCanvasId = computed(() =>
    resolveChatCanvasId(uiSettings.value?.chat_canvas)
  );

  const canvasOptions = computed(() =>
    CHAT_CANVAS_IDS.map(id => {
      const theme = CHAT_CANVAS_THEMES[id];
      const optionKey = id.toUpperCase().replaceAll('-', '_');
      return {
        id,
        label: t(`${i18nKeyPrefix}.OPTIONS.${optionKey}.LABEL`),
        description: t(`${i18nKeyPrefix}.OPTIONS.${optionKey}.DESCRIPTION`),
        preview: isDark.value ? theme.previewDark : theme.preview,
        previewTile: theme.previewTile,
        stretchPreview: !!theme.gradient,
      };
    })
  );

  const updateChatCanvas = async canvasId => {
    const nextId = resolveChatCanvasId(canvasId);
    if (isSavingCanvas.value || nextId === currentCanvasId.value) return;

    isSavingCanvas.value = true;
    try {
      const saved = await updateUISettings(
        { chat_canvas: nextId },
        { waitForServer: true }
      );
      const message = saved
        ? t(
            'PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS.UPDATE_SUCCESS'
          )
        : t('PROFILE_SETTINGS.FORM.INTERFACE_SECTION.CHAT_CANVAS.UPDATE_ERROR');
      useAlert(message);
    } finally {
      isSavingCanvas.value = false;
    }
  };

  return {
    currentCanvasId,
    canvasOptions,
    isSavingCanvas,
    updateChatCanvas,
    defaultCanvasId: DEFAULT_CHAT_CANVAS,
  };
}

export default useChatCanvas;
