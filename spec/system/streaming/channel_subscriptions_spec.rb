# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Channel Subscriptions', :inline_jobs, :streaming do
  let(:application) { Fabricate(:application, confidential: false) }
  let(:scopes) { nil }
  let(:access_token) { Fabricate(:accessible_access_token, resource_owner_id: user_account.user.id, application: application, scopes: scopes) }

  let(:user_account) { Fabricate(:account, username: 'alice', domain: nil) }
  let(:bob_account) { Fabricate(:account, username: 'bob') }

  after do
    streaming_client.close
  end

  context 'when the access token has insufficient scope to read statuses' do
    let(:scopes) { 'profile' }

    it 'cannot subscribe to the public:local channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('public:local')

      # Receive the error back from the subscription attempt:
      message = streaming_client.wait_for_message

      expect(message).to include(
        error: 'Access token does not have the required scopes',
        status: 401
      )
    end
  end

  context 'when the access token has read scope' do
    let(:scopes) { 'read' }

    it 'delivers and unsubscribes each of the shared-channel subscriptions independently', :aggregate_failures do
      streaming_client.authenticate(access_token.token)
      streaming_client.connect
      streaming_client.subscribe('public:local')
      streaming_client.subscribe('public:local:media')
      streaming_client.subscribe('hashtag', tag: 'nitiasa')

      PostStatusService.new.call(bob_account, text: 'Opted out #notag')
      media = Fabricate(:media_attachment, account: bob_account)
      status = PostStatusService.new.call(bob_account, text: 'With media', media_ids: [media.id.to_s])
      initial_messages = Array.new(3) { streaming_client.wait_for_message }

      expect(initial_messages.pluck(:stream)).to contain_exactly(['public:local'], ['public:local:media'], ['hashtag', 'nitiasa'])
      expect(initial_messages.pluck(:payload).pluck(:id)).to all(eq(status.id.to_s))

      streaming_client.send(JSON.generate(type: 'unsubscribe', stream: 'public:local'))
      remote = Fabricate(:account, domain: 'remote.example')
      tagged_status = Fabricate(:status, account: remote, tags: status.tags, media_attachments: [Fabricate(:media_attachment, account: remote)])
      FanOutOnWriteService.new.call(tagged_status)
      remaining_messages = Array.new(2) { streaming_client.wait_for_message }

      expect(remaining_messages.pluck(:stream)).to contain_exactly(['public:local:media'], ['hashtag', 'nitiasa'])
      expect(remaining_messages.pluck(:payload).pluck(:id)).to all(eq(tagged_status.id.to_s))

      without_media = PostStatusService.new.call(bob_account, text: 'Without media')
      expect(streaming_client.wait_for_message).to include(stream: ['hashtag', 'nitiasa'], payload: include(id: without_media.id.to_s))
    end

    it 'does not emit a community removal when an already delivered post opts out' do
      streaming_client.authenticate(access_token.token)
      streaming_client.connect
      streaming_client.subscribe('public:local')

      status = PostStatusService.new.call(bob_account, text: 'Initially in the community')
      expect(streaming_client.wait_for_message).to include(event: 'update', payload: include(id: status.id.to_s))

      UpdateStatusService.new.call(status, bob_account.id, text: 'Now outside #notag')
      next_status = PostStatusService.new.call(bob_account, text: 'Still in the community')

      expect(streaming_client.wait_for_message).to include(event: 'update', payload: include(id: next_status.id.to_s))
    end

    it 'can subscribing to the public:local channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('public:local')

      # We need to publish a status as there is no positive acknowledgement of
      # subscriptions:
      status = PostStatusService.new.call(bob_account, text: 'Hello @alice')

      # And then we want to receive that status:
      message = streaming_client.wait_for_message

      expect(message).to include(
        stream: be_an(Array).and(contain_exactly('public:local')),
        event: 'update',
        payload: include(
          id: status.id.to_s
        )
      )
    end

    it 'can subscribing to the user:notifications channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('user:notification')

      # We need to perform an action that triggers a notification as there is
      # no positive acknowledgement of subscriptions:
      first_status = PostStatusService.new.call(user_account, text: 'Test')
      ReblogService.new.call(bob_account, first_status)

      message = streaming_client.wait_for_message

      expect(message).to include(
        event: 'notification',
        stream: ['user:notification']
      )
    end
  end

  context 'when the access token has read:statuses scope' do
    let(:scopes) { 'read:statuses' }

    it 'can subscribing to the public:local channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('public:local')

      # We need to publish a status as there is no positive acknowledgement of
      # subscriptions:
      status = PostStatusService.new.call(bob_account, text: 'Hello @alice')

      # And then we want to receive that status:
      message = streaming_client.wait_for_message

      expect(message).to include(
        stream: be_an(Array).and(contain_exactly('public:local')),
        event: 'update',
        payload: include(
          id: status.id.to_s
        )
      )
    end

    it 'cannot subscribing to the user:notifications channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('user:notification')

      # We should receive an error back immediately:
      message = streaming_client.wait_for_message

      expect(message).to include(
        error: 'Access token does not have the required scopes',
        status: 401
      )
    end
  end

  context 'when the access token has read:notifications scope' do
    let(:scopes) { 'read:notifications' }

    it 'can subscribing to the user:notifications channel' do
      streaming_client.authenticate(access_token.token)

      streaming_client.connect
      streaming_client.subscribe('user:notification')

      # We need to perform an action that triggers a notification as there is
      # no positive acknowledgement of subscriptions:
      first_status = PostStatusService.new.call(user_account, text: 'Test')
      ReblogService.new.call(bob_account, first_status)

      message = streaming_client.wait_for_message

      expect(message).to include(
        event: 'notification',
        stream: ['user:notification']
      )
    end
  end
end
