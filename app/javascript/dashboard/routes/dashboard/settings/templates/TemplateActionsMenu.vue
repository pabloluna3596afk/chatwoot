<script setup>
import Button from 'dashboard/components-next/button/Button.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
</script>

<template>
  <div @click.stop>
    <div class="flex flex-wrap items-center gap-1 md:hidden xl:flex">
      <slot />
    </div>
    <MenuPopover
      class="hidden md:block xl:hidden"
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
        <div class="flex items-center gap-1 p-2">
          <slot />
        </div>
      </template>
    </MenuPopover>
  </div>
</template>
