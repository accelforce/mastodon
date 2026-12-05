# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Avatar emoji in a post', :inline_jobs, :js, :streaming do
  include ProfileStories

  let(:email) { 'avatar-author@example.com' }
  let(:password) { 'password' }
  let(:confirmed_at) { Time.zone.now }
  let(:finished_onboarding) { true }
  let(:post_limit) { StatusLengthValidator::MAX_CHARS }

  before { as_a_logged_in_user }

  it 'accepts adjacent shortcodes in the composer and displays only known avatars' do
    Fabricate(:account, username: 'avatar_demo')

    visit root_path
    within('nav') { click_on frontend_translations('tabs_bar.publish') }
    within('form[role="dialog"]') do
      composer = frontend_translations('compose.post.placeholder')
      publish = frontend_translations('compose.publish')
      text = 'A::@avatar_demo::@avatar_demo: :@unknown@missing.example:'

      over_limit = post_limit + 1
      counter = [over_limit, post_limit].map { |count| ActiveSupport::NumberHelper.number_to_delimited(count, locale: :en) }.join('/')

      page.driver.with_playwright_page { |browser| browser.get_by_placeholder(composer).fill(text.rjust(over_limit, 'x')) }
      expect(page).to have_text(counter)
      click_on publish
      expect(page).to have_text(frontend_translations('compose.hints.too-long'))

      fill_in composer, with: text
      click_on publish
    end

    within(first('article[data-id]', text: ':@unknown@missing.example:', minimum: 1)) do
      expect(page).to have_css('img.custom-emoji[alt=":@avatar_demo:"]', count: 2)
      expect(page).to have_text(':@unknown@missing.example:')
    end
  end
end
