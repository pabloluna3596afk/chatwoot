import { computed, shallowRef } from 'vue';
import { useUISettings } from 'dashboard/composables/useUISettings';
import { useDarkMode } from 'dashboard/composables/useDarkMode';
import { useAlert } from 'dashboard/composables';
import { useI18n } from 'vue-i18n';
import {
  CHAT_CANVAS_IDS,
  CHAT_CANVAS_COLOR_IDS,
  getChatCanvasAppearance,
  resolveChatCanvasId,
  resolveChatCanvasColorId,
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
  const currentCanvasColorId = computed(() =>
    resolveChatCanvasColorId(uiSettings.value?.chat_canvas_color)
  );

  const canvasOptions = computed(() =>
    CHAT_CANVAS_IDS.map(id => {
      const optionKey = id.toUpperCase().replaceAll('-', '_');
      return {
        id,
        label: t(`${i18nKeyPrefix}.OPTIONS.${optionKey}.LABEL`),
        description: t(`${i18nKeyPrefix}.OPTIONS.${optionKey}.DESCRIPTION`),
        appearance: getChatCanvasAppearance(
          isDark.value,
          id,
          currentCanvasColorId.value
        ),
      };
    })
  );

  const colorOptions = computed(() =>
    CHAT_CANVAS_COLOR_IDS.map(id => {
      const optionKey = id.toUpperCase().replaceAll('-', '_');
      const { color, gradientEnd } = getChatCanvasAppearance(
        isDark.value,
        currentCanvasId.value,
        id
      );
      return {
        id,
        label: t(`${i18nKeyPrefix}.COLORS.${optionKey}`),
        appearance: { color, gradientEnd },
      };
    })
  );

  const saveCanvasSetting = async (key, nextId, currentId) => {
    if (isSavingCanvas.value || nextId === currentId) return;

    isSavingCanvas.value = true;
    try {
      const saved = await updateUISettings(
        { [key]: nextId },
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

  const updateChatCanvas = id =>
    saveCanvasSetting(
      'chat_canvas',
      resolveChatCanvasId(id),
      currentCanvasId.value
    );

  const updateChatCanvasColor = id =>
    saveCanvasSetting(
      'chat_canvas_color',
      resolveChatCanvasColorId(id),
      currentCanvasColorId.value
    );

  return {
    currentCanvasId,
    currentCanvasColorId,
    canvasOptions,
    colorOptions,
    isSavingCanvas,
    updateChatCanvas,
    updateChatCanvasColor,
  };
}

export default useChatCanvas;
