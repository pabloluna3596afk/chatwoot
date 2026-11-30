describe('globalConfig help center', () => {
  afterEach(() => vi.unstubAllGlobals());

  it.each(['https://help.example.com/guide', null])(
    'exposes the dashboard help center URL (%s)',
    async helpCenterURL => {
      vi.resetModules();
      vi.stubGlobal('globalConfig', { HELP_CENTER_URL: helpCenterURL });
      const { default: globalConfig } = await import('../globalConfig');

      expect(globalConfig.getters.get(globalConfig.state).helpCenterURL).toBe(
        helpCenterURL
      );
    }
  );
});
