# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ActivityPub::NoteSerializer do
  subject { serialized_record_json(parent, described_class, adapter: ActivityPub::Adapter) }

  let!(:account) { Fabricate(:account) }
  let!(:other) { Fabricate(:account) }
  let!(:parent) { Fabricate(:status, account: account, visibility: :public, language: 'zh-TW') }
  let!(:reply_by_account_first) { Fabricate(:status, account: account, thread: parent, visibility: :public) }
  let!(:reply_by_account_next) { Fabricate(:status, account: account, thread: parent, visibility: :public) }
  let!(:reply_by_other_first) { Fabricate(:status, account: other, thread: parent, visibility: :public) }
  let!(:reply_by_account_third) { Fabricate(:status, account: account, thread: parent, visibility: :public) }
  let!(:reply_by_account_visibility_direct) { Fabricate(:status, account: account, thread: parent, visibility: :direct) }

  context 'with a Cat author' do
    let!(:account) { Fabricate(:account, cat: true) }
    let!(:parent) { Fabricate(:status, account: account, text: 'な 나', language: 'ja') }

    it 'federates the original text in both content fields' do
      expect(subject).to include('content' => '<p>な 나</p>', 'contentMap' => { 'ja' => '<p>な 나</p>' })
    end
  end

  it 'has the expected shape and replies collection' do
    expect(subject).to include({
      '@context' => include('https://www.w3.org/ns/activitystreams'),
      'type' => 'Note',
      'attributedTo' => ActivityPub::TagManager.instance.uri_for(account),
      'contentMap' => include({
        'zh-TW' => a_kind_of(String),
      }),
      'replies' => replies_collection_values,
      'context' => ActivityPub::TagManager.instance.uri_for(parent.conversation),
    })
  end

  def replies_collection_values
    include(
      'type' => eql('Collection'),
      'first' => include(
        'type' => eql('CollectionPage'),
        'items' => reply_items
      )
    )
  end

  def reply_items
    include(reply_by_account_first.uri, reply_by_account_next.uri, reply_by_account_third.uri) # Public self replies
      .and(not_include(reply_by_other_first.uri)) # Replies from others
      .and(not_include(reply_by_account_visibility_direct.uri)) # Replies with direct visibility
  end

  context 'with tagged featured collections' do
    let(:collection) { Fabricate(:collection) }

    before do
      parent.tagged_objects.create!(object: collection, ap_type: 'FeaturedCollection', uri: ActivityPub::TagManager.instance.uri_for(collection))
    end

    it 'has the expected shape' do
      expect(subject).to include({
        'type' => 'Note',
        'tag' => include(
          a_hash_including({
            'type' => 'FeaturedCollection',
            'id' => ActivityPub::TagManager.instance.uri_for(collection),
          })
        ),
      })
    end
  end

  context 'with a quote' do
    let(:quoted_status) { Fabricate(:status) }
    let!(:quote) { Fabricate(:quote, status: parent, quoted_status: quoted_status, state: :accepted) }

    it 'has the expected shape' do
      expect(subject).to include({
        'type' => 'Note',
        'quote' => ActivityPub::TagManager.instance.uri_for(quote.quoted_status),
        'quoteUri' => ActivityPub::TagManager.instance.uri_for(quote.quoted_status),
        '_misskey_quote' => ActivityPub::TagManager.instance.uri_for(quote.quoted_status),
        'quoteAuthorization' => ActivityPub::TagManager.instance.approval_uri_for(quote),
      })
    end
  end

  context 'with an avatar as the only Emoji tag' do
    let!(:parent) { Fabricate(:status, account: account, text: ":@#{other.acct}:", language: 'en') }

    it 'declares the Emoji extension and uses the standard Image form' do
      expect(subject).to include(
        'content' => "<p>:@#{other.acct}:</p>",
        'contentMap' => { 'en' => "<p>:@#{other.acct}:</p>" },
        'tag' => contain_exactly(
          include('type' => 'Emoji', 'name' => ":@#{other.acct}:",
                  'icon' => include('type' => 'Image', 'url' => end_with(other.avatar_original_url)))
        )
      )
      expect(subject['@context']).to include(include('Emoji' => 'toot:Emoji'))
    end
  end

  context 'with avatar, quote, collection, and ordinary tags in a Question' do
    let(:poll) { Fabricate.build(:poll, account: account, options: [":@#{other.acct}:", 'Other']) }
    let!(:parent) { Fabricate(:status, account: account, text: 'Hello :wave:', language: 'en', preloadable_poll: poll) }
    let(:collection) { Fabricate(:collection) }
    let(:quote) { Fabricate(:quote, status: parent, state: :accepted) }

    before do
      Fabricate(:custom_emoji, shortcode: 'wave')
      Fabricate(:mention, status: parent, account: other)
      parent.tags << Fabricate(:tag, name: 'mastodon')
      parent.tagged_objects.create!(object: collection, ap_type: 'FeaturedCollection', uri: ActivityPub::TagManager.instance.uri_for(collection))
      quote
    end

    it 'retains all existing tag types and quote metadata' do
      quote_uri = ActivityPub::TagManager.instance.uri_for(quote.quoted_status)

      expect(subject).to include(
        'type' => 'Question',
        'oneOf' => include(include('name' => ":@#{other.acct}:")),
        'quote' => quote_uri,
        '_misskey_quote' => quote_uri,
        'quoteUri' => quote_uri,
        'quoteAuthorization' => ActivityPub::TagManager.instance.approval_uri_for(quote),
        'interactionPolicy' => include('canQuote'),
        'tag' => contain_exactly(
          include('type' => 'Mention'),
          include('type' => 'Hashtag'),
          include('type' => 'FeaturedCollection'),
          include('type' => 'Emoji', 'name' => ':wave:'),
          include('type' => 'Emoji', 'name' => ":@#{other.acct}:")
        )
      )
    end
  end

  context 'with a deleted quote' do
    let(:quoted_status) { Fabricate(:status) }

    before do
      Fabricate(:quote, status: parent, quoted_status: nil, state: :accepted)
    end

    it 'has the expected shape' do
      expect(subject).to include({
        'type' => 'Note',
        'quote' => { 'type' => 'Tombstone' },
      })
    end
  end

  context 'with a quote policy' do
    let(:parent) { Fabricate(:status, quote_approval_policy: InteractionPolicy::POLICY_FLAGS[:followers] << 16) }

    it 'has the expected shape' do
      expect(subject).to include({
        'type' => 'Note',
        'interactionPolicy' => a_hash_including(
          'canQuote' => a_hash_including(
            'automaticApproval' => [ActivityPub::TagManager.instance.followers_uri_for(parent.account)]
          )
        ),
      })
    end
  end

  context 'with a preview card' do
    let(:preview_card) { Fabricate(:preview_card) }

    before do
      PreviewCardsStatus.create(status: parent, preview_card: preview_card)
    end

    it 'has the expected shape (using FEP-8967)' do
      expect(subject).to include({
        'type' => 'Note',
        'attachment' => contain_exactly(
          a_hash_including(
            'href' => preview_card.url
          )
        ),
      })
    end
  end
end
