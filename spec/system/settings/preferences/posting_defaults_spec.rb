# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Settings preferences posting defaults page' do
  let(:user) { Fabricate :user }

  before { sign_in user }

  it 'Views and updates user prefs' do
    visit settings_preferences_posting_defaults_path

    expect(page)
      .to have_private_cache_control

    check mark_sensitive_field

    expect { save_changes }
      .to change { user.reload.settings.default_sensitive }.to(true)
    expect(page)
      .to have_title(I18n.t('preferences.posting_defaults'))
  end

  it 'saves and displays the followees-only posting default', :aggregate_failures do
    visit settings_preferences_posting_defaults_path

    select I18n.t('statuses.visibilities.unleakable'), from: form_label('defaults.setting_default_privacy')
    save_changes

    expect(user.reload.setting_default_privacy).to eq('unleakable')
    expect(page).to have_field(form_label('defaults.setting_default_privacy'), with: 'unleakable')
    expect(page).to have_select(form_label('defaults.setting_default_quote_policy'), disabled: true)
  end

  def save_changes
    click_on submit_button
  end

  def mark_sensitive_field
    form_label('defaults.setting_default_sensitive')
  end
end
