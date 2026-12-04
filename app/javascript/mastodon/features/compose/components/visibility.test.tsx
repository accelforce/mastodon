import { IntlProvider } from 'react-intl';

import { Map } from 'immutable';

import { fireEvent, render, screen } from '@testing-library/react';
import { vi } from 'vitest';

import * as composeActions from '@/mastodon/actions/compose_typed';
import english from '@/mastodon/locales/en.json';
import japanese from '@/mastodon/locales/ja.json';
import type * as Store from '@/mastodon/store';

import { ComposeVisibility } from './visibility';

const { dispatch } = vi.hoisted(() => ({ dispatch: vi.fn() }));

vi.mock('@/mastodon/store', async (importOriginal) => ({
  ...(await importOriginal<typeof Store>()),
  useAppDispatch: () => dispatch,
  useAppSelector: (selector: (state: Store.RootState) => unknown) =>
    selector({
      compose: Map({ default_privacy: 'public' }),
      statuses: Map(),
    } as unknown as Store.RootState),
}));

vi.mock('@/mastodon/features/ui/hooks/useBreakpoint', () => ({
  useBreakpoint: () => false,
}));

describe('<ComposeVisibility />', () => {
  it('offers the followees-only audience in the composer in Japanese', async () => {
    render(
      <IntlProvider locale='ja' messages={{ ...english, ...japanese }}>
        <ComposeVisibility />
      </IntlProvider>,
    );

    fireEvent.click(screen.getByRole('button', { name: '公開' }));
    const label = await screen.findByText('限定公開');
    const option = label.closest('button');
    if (!option) throw new Error('Expected a followees-only option');
    expect(option.getAttribute('role')).toBe('menuitemradio');
    expect(option.getAttribute('aria-checked')).toBe('false');

    const changeVisibility = vi.spyOn(
      composeActions,
      'changeComposeVisibility',
    );
    fireEvent.click(option);
    expect(changeVisibility).toHaveBeenCalledWith('unleakable');
    expect(dispatch).toHaveBeenCalledTimes(1);
  });
});
