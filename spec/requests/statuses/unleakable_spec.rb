# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Followees-only status requests' do
  describe 'REST posting' do
    include_context 'with API authentication'

    let(:scopes) { 'write:statuses read:statuses read:bookmarks read:favourites' }

    it 'accepts and returns the visibility through the statuses API' do
      post '/api/v1/statuses', headers: headers, params: { status: 'Followees only', visibility: 'unleakable' }

      expect(response).to have_http_status(200)
      expect(response.parsed_body).to include(visibility: 'unleakable', reblogs_count: 0)
    end

    it 'does not return saved or liked posts after the reader loses access' do
      author = Fabricate(:account)
      author.follow!(user.account)
      status = Fabricate(:status, account: author, visibility: :unleakable)
      Fabricate(:bookmark, account: user.account, status: status)
      Fabricate(:favourite, account: user.account, status: status)

      %w(bookmarks favourites).each do |collection|
        get "/api/v1/#{collection}", headers: headers
        expect(response.parsed_body).to include(a_hash_including(id: status.id.to_s))
      end

      author.unfollow!(user.account)
      %w(bookmarks favourites).each do |collection|
        get "/api/v1/#{collection}", headers: headers
        expect(response.parsed_body).to be_empty
      end
    end
  end

  describe 'ActivityPub retrieval' do
    let(:author) { Fabricate(:account) }
    let(:keypair) { OpenSSL::PKey::RSA.generate(2048) }
    let(:remote) { Fabricate(:account, domain: 'remote.example', public_key: keypair.public_key.to_pem, uri: 'https://remote.example/alice') }
    let(:status) { Fabricate(:status, account: author, visibility: :unleakable, text: 'Restricted body') }

    it 'rejects unsigned, unrelated signed, and mentioned signed viewers for ActivityPub' do
      path = short_account_status_path(account_username: author.username, id: status.id, format: :json)
      remote.follow!(author)
      private_status = Fabricate(:status, account: author, visibility: :private)
      private_path = short_account_status_path(account_username: author.username, id: private_status.id, format: :json)

      get private_path, headers: signed_headers(private_path)
      expect(response).to have_http_status(200)

      get path
      expect(response).to have_http_status(404)

      get path, headers: signed_headers(path)
      expect(response).to have_http_status(404)

      Fabricate(:mention, status: status, account: remote)
      author.follow!(remote)
      get path, headers: signed_headers(path)
      expect(response).to have_http_status(404)
      expect(response.body).to_not include(status.text)
    end

    def signed_headers(path)
      headers = { 'Date' => Time.now.httpdate, 'Host' => 'www.example.com' }
      signature = HttpSignatureDraft.new(keypair, "#{remote.uri}#main-key").sign(headers, 'get', Addressable::URI.parse(path))
      headers.merge('Signature' => signature)
    end
  end
end
