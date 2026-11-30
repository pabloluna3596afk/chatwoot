import { supportsCaptainAvatar } from '../avatarSupport';

describe('supportsCaptainAvatar', () => {
  afterEach(() => vi.restoreAllMocks());
  it('requires hardware WebGL2 and releases the probe context', () => {
    const loseContext = vi.fn();
    const context = vi
      .spyOn(HTMLCanvasElement.prototype, 'getContext')
      .mockReturnValue({ getExtension: () => ({ loseContext }) });
    expect(supportsCaptainAvatar()).toBe(true);
    expect(context).toHaveBeenCalledWith('webgl2', {
      failIfMajorPerformanceCaveat: true,
    });
    expect(loseContext).toHaveBeenCalledOnce();
  });
  it.each([null, 'throw'])(
    'uses the static fallback when WebGL2 is unavailable (%s)',
    result => {
      vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(
        () => {
          if (result === 'throw') throw new Error('Unsupported');
          return result;
        }
      );
      expect(supportsCaptainAvatar()).toBe(false);
    }
  );
});
