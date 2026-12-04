# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'NewStatuses', :inline_jobs, :js, :streaming do
  include ProfileStories

  let(:email)               { 'test@example.com' }
  let(:password)            { 'password' }
  let(:confirmed_at)        { Time.zone.now }
  let(:finished_onboarding) { true }
  let(:status_text) { 'This is a new status!' }

  before { as_a_logged_in_user }

  it 'can be posted' do
    visit_homepage

    publish(status_text)

    expect(page).to have_css('article[data-id]', text: "#{status_text} #nitiasa")
  end

  it 'inserts eligible posts into the open community from the create response' do
    PostStatusService.new.call(Fabricate(:account), text: 'Existing community post')
    visit '/public/local'
    expect(page).to have_css('article[data-id]', text: 'Existing community post')

    # Keep the stream connected without publishing the submissions to it.
    allow(DistributionWorker).to receive(:perform_async)

    publish(status_text)
    expect(page).to have_css('article[data-id]', text: "#{status_text} #nitiasa")

    opt_out = 'A post outside this community #notag'
    publish(opt_out)
    expect(page).to have_no_css('form[role="dialog"]')
    expect(Status.exists?(text: opt_out)).to be true
    expect(page).to have_no_css('article[data-id]', text: opt_out)
  end

  def publish(text)
    within('nav') do
      click_on frontend_translations('tabs_bar.publish')
    end

    within('form[role="dialog"]') do
      fill_in frontend_translations('compose.post.placeholder'), with: text
      click_on frontend_translations('compose.publish')
    end
  end

  def visit_homepage
    visit root_path

    expect(page)
      .to have_css('div.app-holder')
  end
end
