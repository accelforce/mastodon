# frozen_string_literal: true

require 'rails_helper'

RSpec.describe CommunityFeed do
  subject(:feed) { described_class.new(viewer).get(20) }

  let(:viewer) { Fabricate(:user).account }
  let(:tag) { Fabricate(:tag, name: 'nitiasa') }
  let!(:local_status) { Fabricate(:status, tags: [tag], language: 'ja') }
  let!(:remote_status) { Fabricate(:status, account: Fabricate(:account, domain: 'remote.example'), tags: [tag], language: 'en') }

  it 'includes explicit tagged replies' do
    reply = Fabricate(:status, thread: local_status, tags: [tag])
    expect(feed).to contain_exactly(local_status, remote_status, reply)
  end

  it 'preserves viewer account blocks' do
    viewer.block!(remote_status.account)
    expect(feed).to contain_exactly(local_status)
  end

  it 'preserves viewer language preferences' do
    viewer.user.update!(chosen_languages: ['ja'])
    expect(feed).to contain_exactly(local_status)
  end

  it 'does not bypass disabled local access using remote posts' do
    Setting.local_live_feed_access = 'disabled'
    expect(feed).to be_empty
  end

  it 'respects disabled remote access' do
    Setting.remote_live_feed_access = 'disabled'
    expect(feed).to contain_exactly(local_status)
  end
end
