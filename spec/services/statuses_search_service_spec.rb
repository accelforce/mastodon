# frozen_string_literal: true

require 'rails_helper'

RSpec.describe StatusesSearchService do
  let(:viewer) { Fabricate(:account) }
  let(:author) { Fabricate(:account, indexable: false) }

  def search(query, **options)
    subject.call(query, viewer, { limit: 20 }.merge(options))
  end

  it 'searches original local and remote public bodies without opt-in or prior interaction' do
    author.update!(cat: true)
    local = Fabricate(:status, account: author, text: 'な 電車に乗る', spoiler_text: '警告')
    remote_author = Fabricate(:account, domain: 'remote.example', indexable: false)
    remote = Fabricate(:status, account: remote_author, text: '<p>電車で帰る</p>')

    expect(search('電車')).to eq [remote, local]
    expect(search('な')).to eq [local]
    expect(search('にゃ')).to be_empty
    expect(search('警告')).to be_empty
  end

  it 'excludes every non-public visibility, discarded statuses and boosts, even for the author' do
    public_status = Fabricate(:status, account: viewer, text: 'original')
    (Status.visibilities.keys - ['public']).each do |visibility|
      Fabricate(:status, account: viewer, visibility: visibility, text: 'original')
    end
    Fabricate(:status, account: viewer, text: 'original').discard!
    Fabricate(:status, account: viewer, reblog: public_status)

    expect(search('from:me')).to eq [public_status]
  end

  %i(blocking blocked_by muting domain_blocking silenced suspended deleted).each do |restriction|
    context "with a #{restriction} author" do
      let!(:status) { Fabricate(:status, account: author, text: 'restricted') }

      before do
        case restriction
        when :blocking then viewer.block!(author)
        when :blocked_by then author.block!(viewer)
        when :muting then viewer.mute!(author)
        when :domain_blocking
          author.update!(domain: 'blocked.example')
          viewer.block_domain!(author.domain)
        when :silenced then author.update!(silenced_at: Time.current)
        when :suspended then author.update!(suspended_at: Time.current)
        when :deleted then author.update!(requested_deletion_at: Time.current)
        end
      end

      it 'excludes the post' do
        expect(search('restricted')).to be_empty
      end

      if restriction == :silenced
        it 'retains posts when the viewer follows the author or is the author' do
          viewer.follow!(author)

          expect(search('restricted')).to eq [status]
          expect(subject.call('restricted', author, limit: 20)).to eq [status]
        end
      end
    end
  end

  it 'paginates after filtering across batches' do
    visible = Fabricate.times(3, :status, account: author, text: 'page')
    blocked_author = Fabricate(:account)
    viewer.block!(blocked_author)
    first_id = visible.last.id + 1
    now = Time.current
    Status.insert_all!((0..100).map do |index|
      { id: first_id + index, account_id: blocked_author.id, text: 'page', visibility: :public, created_at: now, updated_at: now }
    end)

    expect(search('page', limit: 2)).to eq visible.reverse.take(2)
    expect(search('page', limit: 2, offset: 2)).to eq [visible.first]
  end

  it 'applies author and exclusive ID bounds to posts with the same timestamp' do
    timestamp = Time.utc(2026, 10, 11)
    matching_status = Fabricate(:status, id: 101, account: author, text: 'boundary', created_at: timestamp, override_timestamps: true)
    [100, 103].each do |id|
      Fabricate(:status, id: id, account: author, text: 'boundary', created_at: timestamp, override_timestamps: true)
    end
    Fabricate(:status, id: 102, account: viewer, text: 'boundary', created_at: timestamp, override_timestamps: true)

    expect(search('boundary', account_id: author.id, min_id: 100, max_id: 103)).to eq [matching_status]
  end

  it 'preserves positive terms, quoted phrases, exclusion and emoji shortcodes' do
    phrase = Fabricate(:status, account: author, text: 'red blue')
    reversed = Fabricate(:status, account: author, text: 'blue red')
    other = Fabricate(:status, account: author, text: 'red OR green :blobcat:')

    expect(search('+red blue')).to eq [reversed, phrase]
    expect(search('"red blue"')).to eq [phrase]
    expect(search('red -blue')).to eq [other]
    expect(search('red -"red blue"')).to eq [other, reversed]
    expect(search('OR :blobcat:')).to eq [other]
    expect(search(':blobcat:')).to eq [other]
  end

  it 'combines author, normalized languages, hashtags and negation' do
    japanese = Fabricate(:status, account: viewer, text: 'language', language: 'ja')
    english = Fabricate(:status, account: author, text: 'language', language: 'en')
    unknown = Fabricate(:status, account: author, text: 'language', language: nil)
    english.tags << Fabricate(:tag, name: 'railway')

    expect(search("from:@#{viewer.acct}")).to eq [japanese]
    expect(search("language from:@#{author.acct} language:EN_US #Railway")).to eq [english]
    expect(search('language -language:ja -#railway')).to eq [unknown]
  end

  it 'uses calendar-day boundaries in the viewer time zone and supports Unix milliseconds' do
    viewer.user.update!(time_zone: 'Asia/Tokyo')
    viewer.reload
    start = Time.utc(2026, 10, 10, 15)
    before_day = Fabricate(:status, account: author, text: 'calendar', created_at: start - 1.second)
    start_of_day = Fabricate(:status, account: author, text: 'calendar', created_at: start)
    after_day = Fabricate(:status, account: author, text: 'calendar', created_at: start + 1.day)

    expect(search('calendar during:2026-10-11')).to eq [start_of_day]
    expect(search('calendar before:2026-10-11')).to eq [before_day]
    expect(search('calendar after:2026-10-11')).to eq [after_day]
    expect(search('calendar -during:2026-10-11')).to eq [after_day, before_day]
    expect(search("calendar during:#{start.to_i * 1_000}")).to eq [start_of_day]
    expect(search('calendar during:"2026-10-10T15:00:00Z"')).to eq [start_of_day]
  end

  it 'executes partial ISO dates accepted by the upstream validator' do
    status = Fabricate(:status, account: viewer, created_at: Time.utc(2026, 10, 1, 12))

    expect(search('from:me during:2026-10')).to eq [status]
  end

  it 'uses displayed attachments and preserves property filters' do
    status = Fabricate(:status, account: author, text: 'properties', reply: true, sensitive: true)
    Fabricate(:quote, status: status)
    image = Fabricate(:media_attachment, account: author, status: status, file: nil, remote_url: 'https://remote.example/media', type: :image)
    image.update!(type: :image)

    expect(search('properties has:media has:image has:quote is:reply is:sensitive')).to eq [status]
    expect(search('properties -has:quote')).to be_empty

    status.update!(ordered_media_attachment_ids: [])
    expect(search('properties has:media')).to be_empty
  end

  it 'searches poll, link and embed properties' do
    status = Fabricate(:status, account: author, text: 'properties')
    poll = Fabricate(:poll, account: author, status: status)
    status.update!(poll_id: poll.id)
    card = Fabricate(:preview_card, type: :video, image: nil)
    PreviewCardsStatus.create!(status: status, preview_card: card)

    expect(search('properties has:poll has:link has:embed')).to eq [status]
  end

  it 'restricts library results to the viewer’s public library' do
    own = Fabricate(:status, account: viewer, text: 'library')
    related = Fabricate.times(5, :status, account: author, text: 'library')
    other = Fabricate(:status, account: author, text: 'library')
    Fabricate(:status, account: viewer, text: 'library', visibility: :private)
    Fabricate(:mention, status: related[0], account: viewer)
    Fabricate(:favourite, status: related[1], account: viewer)
    Fabricate(:bookmark, status: related[2], account: viewer)
    Fabricate(:status, account: viewer, reblog: related[3])
    poll = Fabricate(:poll, status: related[4], account: author)
    related[4].update!(poll_id: poll.id)
    Fabricate(:poll_vote, poll: poll, account: viewer)
    Fabricate(:mention, status: other, account: viewer, silent: true)

    expect(search('in:library')).to eq [*related.reverse, own]
    expect(search('library in:all')).to eq [other, *related.reverse, own]
    expect(search('library in:public')).to eq [other, *related.reverse, own]
  end

  it 'recovers from a real database timeout and restores the enclosing transaction setting' do
    Fabricate(:status, account: author, text: 'recovery')
    connection = Status.connection
    original_timeout = connection.select_value('SHOW statement_timeout')
    stub_const('StatusesSearchService::QUERY_TIMEOUT', '100ms')

    allow(SearchQueryParser).to receive(:new).once.and_wrap_original do |original|
      connection.execute('SELECT pg_sleep(1)')
      original.call
    end

    expect(search('recovery')).to be_empty
    expect(connection.select_value('SHOW statement_timeout')).to eq original_timeout

    allow(SearchQueryParser).to receive(:new).and_call_original
    stub_const('StatusesSearchService::QUERY_TIMEOUT', '10s')
    expect(search('recovery').size).to eq 1
    expect(connection.select_value('SHOW statement_timeout')).to eq original_timeout
  end
end
