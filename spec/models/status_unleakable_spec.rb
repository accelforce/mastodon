# frozen_string_literal: true

require 'rails_helper'
require 'mastodon/cli/cache'

RSpec.describe Status do
  let(:author) { Fabricate(:user).account }
  let(:followee) { Fabricate(:user).account }
  let(:follower) { Fabricate(:user).account }
  let(:remote) { Fabricate(:account, domain: 'remote.example', protocol: :activitypub, inbox_url: 'https://remote.example/inbox') }
  let(:status) { Fabricate(:status, account: author, visibility: :unleakable) }
  let(:manager) { FeedManager.instance }

  it 'retains the persisted visibility values' do
    expect(described_class.visibilities).to eq('public' => 0, 'unlisted' => 1, 'private' => 2, 'unleakable' => 3, 'direct' => 4, 'limited' => 5)
  end

  it 'uses the posting default and carries the visibility into replies' do
    author.user.update!(settings_attributes: { default_privacy: 'unleakable' })
    service = PostStatusService.new

    expect(service.call(author, text: 'default')).to be_unleakable_visibility
    expect(service.call(author, text: 'reply', thread: status, visibility: :public)).to be_unleakable_visibility
    expect(service.call(author, text: 'direct reply', thread: status, visibility: :direct)).to be_direct_visibility
  end

  it 'applies the same audience to individual posts and account listings' do
    author.follow!(followee)
    follower.follow!(author)
    mentioned = Fabricate(:account)
    silently_mentioned = Fabricate(:account)
    Fabricate(:mention, status: status, account: mentioned)
    Fabricate(:mention, status: status, account: silently_mentioned, silent: true)

    [author, followee, mentioned, silently_mentioned].each do |viewer|
      expect(StatusPolicy.new(viewer, status)).to be_show
      expect(AccountStatusesFilter.new(author, viewer, exclude_direct: true).results).to include(status)
    end

    [nil, follower, Fabricate(:account)].each do |viewer|
      expect(StatusPolicy.new(viewer, status)).to_not be_show
      expect(AccountStatusesFilter.new(author, viewer).results).to_not include(status)
    end
  end

  it 'does not return a stale notification payload after the audience changes' do
    author.follow!(followee)
    follower_notification = Fabricate(:notification, account: followee, activity: status, type: :status)
    serializer = REST::NotificationSerializer.new(follower_notification, scope: followee.user, scope_name: :current_user)

    expect(serializer.target_status).to eq(status)
    author.unfollow!(followee)
    expect(serializer.target_status).to be_nil
  end

  context 'with home and list feeds' do
    let(:list) { Fabricate(:list, account: followee) }
    let(:other_list) { Fabricate(:list, account: follower) }
    let(:mentioned) { Fabricate(:status, account: author, visibility: :unleakable) }
    let(:ordinary) { Fabricate(:status, account: author) }

    before do
      author.follow!(followee)
      followee.follow!(author)
      follower.follow!(author)
      Fabricate(:list_account, list: list, account: author)
      Fabricate(:list_account, list: other_list, account: author)
      Fabricate(:mention, status: mentioned, account: followee, silent: true)
    end

    it 'filters initial delivery, merges, and regeneration', :inline_jobs do
      [status, mentioned, ordinary].each { |post| FanOutOnWriteService.new.call(post) }

      expect(HomeFeed.new(author).get(20)).to include(status)
      expect(HomeFeed.new(followee).get(20)).to include(status)
      expect(ListFeed.new(list).get(20)).to include(status)
      expect(HomeFeed.new(follower).get(20)).to_not include(status)
      expect(ListFeed.new(other_list).get(20)).to_not include(status)

      manager.merge_into_home(author, follower)
      manager.merge_into_list(author, other_list)
      manager.populate_home(followee)
      manager.populate_list(list)
      expect(HomeFeed.new(follower).get(20)).to_not include(status)
      expect(ListFeed.new(other_list).get(20)).to_not include(status)
      expect(HomeFeed.new(followee).get(20)).to include(status)
      expect(ListFeed.new(list).get(20)).to include(status)
    end

    it 'revokes access before cleanup and preserves access restored before cleanup runs', :inline_jobs do
      [status, mentioned, ordinary].each { |post| FanOutOnWriteService.new.call(post) }

      UnfollowService.new.call(author, followee, skip_unmerge: true)
      expect(HomeFeed.new(followee).get(2)).to contain_exactly(mentioned, ordinary)
      expect(ListFeed.new(list).get(2)).to contain_exactly(mentioned, ordinary)

      author.follow!(followee)
      UnmergeWorker.new.perform(author.id, followee.id, 'home', { 'only_unleakable' => true })
      expect(HomeFeed.new(followee).get(20)).to include(status)

      UnfollowService.new.call(author, followee)
      expect(redis.zrange(manager.key(:home, followee.id), 0, -1)).to contain_exactly(mentioned.id.to_s, ordinary.id.to_s)
      expect(redis.zrange(manager.key(:list, list.id), 0, -1)).to contain_exactly(mentioned.id.to_s, ordinary.id.to_s)
    end
  end

  it 'regenerates full home and list feeds even if the latest counted post is old' do
    stub_const('FeedManager::MAX_ITEMS', 4)
    followee.follow!(author)
    author.follow!(followee)
    list = Fabricate(:list, account: followee)
    Fabricate(:list_account, list: list, account: author)

    author.account_stat.update!(last_status_at: 3.days.ago)
    recent = status
    [2.days.ago, 1.day.ago].each do |time|
      older = Fabricate(:status, account: followee, id: Mastodon::Snowflake.id_at(time), created_at: time)
      redis.zadd(manager.key(:home, followee.id), older.id, older.id)
      redis.zadd(manager.key(:list, list.id), older.id, older.id)
    end

    manager.populate_home(followee)
    manager.populate_list(list)

    expect(HomeFeed.new(followee).get(2)).to include(recent)
    expect(ListFeed.new(list).get(2)).to include(recent)
  end

  it 'rejects boosting and preserves self-quoting without broadening visibility' do
    author.follow!(followee)
    expect(StatusPolicy.new(author, status)).to_not be_reblog
    expect(StatusPolicy.new(followee, status)).to_not be_quote

    quote = PostStatusService.new.call(author, text: 'self quote', quoted_status: status, visibility: :public)
    expect(quote).to be_unleakable_visibility
    expect(quote.quote).to be_accepted
  end

  it 'keeps restricted posts and boosts out of public counts on create, recount, and delete' do
    original = Fabricate(:status)
    ordinary = Fabricate(:status, account: author)
    last_post = author.reload.last_status_at
    restricted = Fabricate(:status, account: author, visibility: :unleakable)
    restricted_boost = Fabricate(:status, account: author, reblog: original, visibility: :unleakable)
    cli = Mastodon::CLI::Cache.new

    expect(author.reload).to have_attributes(statuses_count: 1, last_status_at: last_post)
    expect(original.reload.reblogs_count).to eq(0)
    cli.send(:recount_account_stats, author)
    cli.send(:recount_status_stats, original)
    expect(author.reload.statuses_count).to eq(1)
    expect(original.reload.reblogs_count).to eq(0)

    [restricted, restricted_boost].each(&:destroy!)
    expect(author.reload.statuses_count).to eq(1)
    expect(original.reload.reblogs_count).to eq(0)
    expect(author.statuses).to contain_exactly(ordinary)
  end

  it 'does not federate revocation of a restricted quote of a public post' do
    original = Fabricate(:status, account: followee)
    remote.follow!(followee)
    quote = Fabricate(:quote, status: status, quoted_status: original, state: :accepted)

    RevokeQuoteService.new.call(quote)

    expect(quote.reload).to be_revoked
    expect(ActivityPub::DeliveryWorker.jobs).to be_empty
  end

  it 'queues no remote delivery for creation, edits, polls, quotes, or deletion' do
    remote.follow!(author)
    remote_status = Fabricate(:status, account: remote)
    poll = Fabricate(:poll, status: status, account: author)
    status.update!(poll: poll)
    Fabricate(:mention, status: status, account: remote)
    quote = Fabricate(:quote, status: status, quoted_status: remote_status)

    ActivityPub::DistributionWorker.new.perform(status.id)
    ActivityPub::StatusUpdateDistributionWorker.new.perform(status.id)
    ActivityPub::DistributePollUpdateWorker.new.perform(status.id)
    ActivityPub::QuoteRequestWorker.new.perform(quote.id)
    RemoveStatusService.new.call(status)

    expect(ActivityPub::DeliveryWorker.jobs).to be_empty
  end
end
