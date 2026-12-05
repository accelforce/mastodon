import type { ApiCustomEmojiJSON } from '@/mastodon/api_types/custom_emoji';
import { loadCustomEmoji } from '@/mastodon/features/emoji';
import {
  clearCache,
  searchCustomEmojisByShortcodes,
} from '@/mastodon/features/emoji/database';

import { importCustomEmoji } from './emoji';

vi.mock('@/mastodon/features/emoji', () => ({ loadCustomEmoji: vi.fn() }));
vi.mock('@/mastodon/features/emoji/database', () => ({
  clearCache: vi.fn(),
  searchCustomEmojisByShortcodes: vi.fn(),
}));

const emoji = (shortcode: string): ApiCustomEmojiJSON => ({
  shortcode,
  url: '/emoji.png',
  static_url: '/emoji.png',
  visible_in_picker: !shortcode.startsWith('@'),
});

describe('importCustomEmoji', () => {
  beforeEach(() => vi.clearAllMocks());

  test('skips avatar-only posts', async () => {
    await importCustomEmoji([emoji('@alice')]);

    expect(searchCustomEmojisByShortcodes).not.toHaveBeenCalled();
    expect(loadCustomEmoji).not.toHaveBeenCalled();
  });

  test('only reloads when a regular emoji is missing', async () => {
    vi.mocked(searchCustomEmojisByShortcodes).mockResolvedValue([
      { ...emoji('wave'), tokens: ['wave'] },
    ]);

    await importCustomEmoji([emoji('wave'), emoji('@alice')]);

    expect(searchCustomEmojisByShortcodes).toHaveBeenLastCalledWith(['wave']);
    expect(loadCustomEmoji).not.toHaveBeenCalled();

    await importCustomEmoji([emoji('wave'), emoji('@alice'), emoji('smile')]);

    expect(searchCustomEmojisByShortcodes).toHaveBeenLastCalledWith([
      'wave',
      'smile',
    ]);
    expect(clearCache).toHaveBeenCalledWith('custom');
    expect(loadCustomEmoji).toHaveBeenCalledOnce();
  });
});
