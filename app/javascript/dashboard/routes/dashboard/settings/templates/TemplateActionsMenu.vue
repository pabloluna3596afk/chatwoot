<script setup>
import Button from 'dashboard/components-next/button/Button.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
</script>

<template>
  <div class="flex items-center gap-1" @click.stop>
    <div class="flex items-center gap-1 md:hidden xl:flex">
      <slot />
    </div>
    <MenuPopover
      :class="$slots.more ? '' : 'hidden md:block xl:hidden'"
      :label="$t('WHATSAPP_TEMPLATE_MGMT.TABLE.ACTIONS')"
      panel-class="w-auto max-w-[calc(100vw-2rem)]"
    >
      <template #trigger="{ toggle }">
        <Button
          intent="tertiary"
          size="xs"
          icon="i-lucide-ellipsis"
          :aria-label="$t('WHATSAPP_TEMPLATE_MGMT.TABLE.ACTIONS')"
          data-testid="template-actions-menu"
          @click="toggle"
        />
      </template>
      <template #content>
        <div class="grid gap-2 p-2">
          <div class="hidden items-center gap-1 md:flex xl:hidden">
            <slot />
          </div>
          <div v-if="$slots.more">
            <slot name="more" />
          </div>
        </div>
      </template>
    </MenuPopover>
  </div>
</template>
